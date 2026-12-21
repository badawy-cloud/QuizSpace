/**
 * A second, independent look at generated answers.
 *
 * A model that writes a question and its answer in one breath is marking its own homework: the wrong key
 * looks as confident as the right one. After a section's questions are generated, a separate call is given
 * the SOURCE TEXT and the claimed answers and asked one narrow thing per question: does the source support
 * this answer? Checking is a much easier task than composing, so even a small model catches most wrong keys.
 *
 * Everything here is pure (prompt building and verdict application) so it can be tested without a provider.
 * The call itself lives in aiPipeline.ts and is fail-soft: if the audit cannot run or its reply is unusable,
 * the questions are kept exactly as generated.
 */
import { normalizeAnswerText } from './schemas';

export type AuditVerdictKind = 'correct' | 'wrong' | 'unsupported';

export interface AuditVerdict {
  id: number;
  verdict: AuditVerdictKind;
  /** Zero-based index of the option the source supports, when the verdict is "wrong". */
  correctIndex?: number;
}

export interface AuditOutcome {
  questions: any[];
  confirmed: number;
  corrected: number;
  dropped: number;
  flagged: number;
}

/** Past this share of a section dropped, the audit is more likely wrong than the questions, so they are flagged instead. */
export const MAX_DROP_SHARE = 0.4;
/** Source text sent with the audit; the section it audits is already about 7,000 characters. */
export const MAX_AUDIT_SOURCE_CHARS = 9_000;

const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];

export function auditableQuestions(questions: any[]): Array<{ id: number; question: any }> {
  const rows: Array<{ id: number; question: any }> = [];
  questions.forEach((question, index) => {
    if (question?.type === 'essay') return;
    if (!Array.isArray(question?.options) || question.options.length < 2) return;
    if (!Number.isInteger(question.correctIndex) || question.correctIndex < 0) return;
    rows.push({ id: index + 1, question });
  });
  return rows;
}

export function buildAuditPrompt(sourceText: string, questions: any[]): string {
  const rows = auditableQuestions(questions);
  const listing = rows.map(({ id, question }) => {
    const options = question.options.map((option: string, index: number) => `${LETTERS[index] || index + 1}) ${option}`).join('\n');
    const claimed = `${LETTERS[question.correctIndex] || question.correctIndex + 1}) ${question.options[question.correctIndex]}`;
    return `#${id}\nالسؤال: ${question.text}\n${options}\nالإجابة المقترحة: ${claimed}`;
  }).join('\n\n');
  return `أنت مدقّق إجابات. لديك نص مصدر وقائمة أسئلة مع إجابة مقترحة لكل سؤال. مهمتك الوحيدة أن تحكم على كل إجابة اعتماداً على نص المصدر فقط، لا على معلوماتك العامة.

لكل سؤال أعد أحد ثلاثة أحكام:
- "correct": المصدر يؤيد الإجابة المقترحة صراحةً.
- "wrong": المصدر يؤيد خياراً آخر؛ اذكر رقمه في correctIndex (يبدأ من 0 للخيار الأول).
- "unsupported": المصدر لا يحتوي معلومة تحسم هذا السؤال.

لا تعدّل نص الأسئلة. أعد JSON فقط بهذا الشكل دون أي شرح:
{"verdicts":[{"id":1,"verdict":"correct"},{"id":2,"verdict":"wrong","correctIndex":2},{"id":3,"verdict":"unsupported"}]}

نص المصدر:
"""
${sourceText.slice(0, MAX_AUDIT_SOURCE_CHARS)}
"""

الأسئلة:
${listing}`;
}

/** Reads the model's reply into verdicts, ignoring anything malformed rather than failing the section. */
export function parseAuditVerdicts(parsed: unknown): AuditVerdict[] {
  const container: any = parsed && typeof parsed === 'object' ? parsed : null;
  const list = Array.isArray(parsed) ? parsed : Array.isArray(container?.verdicts) ? container.verdicts : [];
  const verdicts: AuditVerdict[] = [];
  for (const raw of list) {
    if (!raw || typeof raw !== 'object') continue;
    const id = Number((raw as any).id);
    const verdict = String((raw as any).verdict ?? '').toLowerCase();
    if (!Number.isInteger(id) || id < 1) continue;
    if (verdict !== 'correct' && verdict !== 'wrong' && verdict !== 'unsupported') continue;
    const index = (raw as any).correctIndex;
    verdicts.push({
      id,
      verdict,
      ...(verdict === 'wrong' && typeof index === 'number' && Number.isInteger(index) ? { correctIndex: index } : {}),
    });
  }
  return verdicts;
}

/** Where an answer came from the document itself: the auditor may not overwrite these. */
const FILE_SOURCED = new Set(['marked', 'font', 'label', 'key', 'key-table', 'grounded']);

/**
 * Whether the auditor may change an answer at all.
 *
 * OFF. Across a whole day the audit made exactly one correction on a live paper and it was wrong - p4's
 * row 11 was answered correctly by the model and the audit moved it to a wrong option. What the audit has
 * earned is confirmation: it cleared ten false doubts on p5. Correction has to earn its way back on with a
 * quote from the source that is actually found in the page text, which is what `allowCorrection` gates.
 */
export const AUDIT_CORRECTION_ENABLED = false;

export function applyAuditVerdicts(
  questions: any[],
  verdicts: AuditVerdict[],
  options: { allowCorrection?: boolean; sourceText?: string } = {},
): AuditOutcome {
  const allowCorrection = options.allowCorrection === true && Boolean(AUDIT_CORRECTION_ENABLED);
  const quoteFound = (quote: unknown) => {
    const text = String(quote ?? '').replace(/\s+/g, ' ').trim();
    if (text.length < 8) return false;
    return String(options.sourceText ?? '').replace(/\s+/g, ' ').includes(text);
  };
  const byId = new Map(verdicts.map(verdict => [verdict.id, verdict]));
  const auditable = new Set(auditableQuestions(questions).map(row => row.id));
  let confirmed = 0;
  let corrected = 0;
  const toDrop = new Set<number>();
  const result = questions.map((question, index) => {
    const id = index + 1;
    const verdict = byId.get(id);
    if (!verdict || !auditable.has(id)) return question;
    if (verdict.verdict === 'correct') {
      confirmed += 1;
      // The audit confirmed it against the page's own text, so the row stops asking a person. The scan
      // path flags every row for review before anyone sees it; without this the badge could never go
      // green on a scan however right the answers were.
      return { ...question, reviewRequired: false, ocrReview: false, auditConfirmed: true, answerSource: question.answerSource || 'audited' };
    }
    if (verdict.verdict === 'wrong') {
      const target = verdict.correctIndex;
      // The file outranks the auditor, always. A row whose answer came from the paper - a mark, a key,
      // the file's own text - is never overwritten: p4's row 11 was marked LH by the paper and the audit
      // changed it to a wrong option. The auditor may fill what the file did not give, and it may
      // disagree with a sourced answer by asking for a person, but it may not change it.
      const fileSourced = FILE_SOURCED.has(String(question.answerSource || ''));
      // The auditor may not change an answer unless correction is enabled AND it quotes the source line
      // it relied on and that quote is in the page text. Refuse, do not fall back to correcting anyway.
      const quoted = quoteFound((verdict as any).quote);
      if (fileSourced || !allowCorrection || !quoted) {
        const note = typeof target === 'number' && target >= 0 && target < question.options.length
          ? `مراجعة المحرك تخالف الإجابة: ترى «${question.options[target]}». الإجابة لم تتغيّر.`
          : 'مراجعة المحرك تخالف الإجابة ولم تحدّد بديلاً.';
        return { ...question, reviewRequired: true, auditDisagreed: true, auditNote: note };
      }
      if (typeof target === 'number' && target >= 0 && target < question.options.length && target !== question.correctIndex) {
        corrected += 1;
        return { ...question, correctIndex: target, correctAnswer: question.options[target], answerSource: 'audited-corrected', reviewRequired: false, ocrReview: false, auditConfirmed: true };
      }
      toDrop.add(id);
      return question;
    }
    toDrop.add(id);
    return question;
  });

  const auditedCount = auditable.size || 1;
  // If the auditor disagrees with most of a section, trust is split: keep the questions but make a person look.
  if (toDrop.size > 0 && toDrop.size / auditedCount > MAX_DROP_SHARE) {
    const flagged = result.map((question, index) => (toDrop.has(index + 1) ? { ...question, reviewRequired: true } : question));
    return { questions: flagged, confirmed, corrected, dropped: 0, flagged: toDrop.size };
  }
  const kept = result.filter((_, index) => !toDrop.has(index + 1));
  return { questions: kept, confirmed, corrected, dropped: toDrop.size, flagged: 0 };
}

/** True when two questions' chosen answers still agree after an audit, used by tests and sanity checks. */
export function answerMatchesOption(question: any): boolean {
  return normalizeAnswerText(question?.correctAnswer) === normalizeAnswerText(question?.options?.[question?.correctIndex]);
}
