import type { GeneratedQuestion } from '../types';

/** What a person needs to know about a generated question before saving it. */
export type QuestionReviewFlag = 'needs-review' | 'no-key' | 'key-from-table' | 'key-from-mark' | 'key-reviewed' | 'statement' | 'language' | 'unclear';

/**
 * The states one row can carry. Pure and order-stable so the editor, the run summary
 * and the tests all read the same answer.
 */
export function questionReviewFlags(question: GeneratedQuestion): QuestionReviewFlag[] {
  const flags: QuestionReviewFlag[] = [];
  if (question.reviewRequired) flags.push('needs-review');
  switch (question.answerSource) {
    case 'key-table':
      flags.push('key-from-table');
      break;
    case 'marked':
      flags.push('key-from-mark');
      break;
    case 'reviewed':
      flags.push('key-reviewed');
      break;
    case 'none':
      flags.push('no-key', 'needs-review');
      break;
    default:
      break;
  }
  if (question.questionShape === 'statement') flags.push('statement');
  if ((question.languageMismatch || '').trim()) flags.push('language');
  // A row whose own text looks wrong needs a person, whatever its key says.
  if ((question.textUnclear || '').trim()) flags.push('unclear', 'needs-review');
  return Array.from(new Set(flags));
}

/**
 * Whether the editor may call this answer confirmed.
 *
 * The badge used to say "إجابة مؤكدة" whenever an answer was present, so a model's reading of a
 * photographed paper — including one option list copied onto every question — was shown as confirmed.
 * A confirmed answer has to be evidence from the document: a mark inside the option, the file's font
 * weight, a printed key entry, a key table, or the answer phrase found in the source. A model's own
 * audit, a repair, or a scan reading is never enough, and a row flagged for review is never confirmed.
 */
const CONFIRMED_SOURCES = new Set(['marked', 'font', 'label', 'key', 'key-table', 'grounded', 'audited', 'audited-corrected']);

export function answerIsConfirmed(question: GeneratedQuestion): boolean {
  if (question.reviewRequired || question.ocrReview) return false;
  if ((question.textUnclear || '').trim()) return false;
  if ((question.languageMismatch || '').trim()) return false;
  if (!CONFIRMED_SOURCES.has(String(question.answerSource || ''))) return false;
  const options = Array.isArray(question.options) ? question.options : [];
  if (question.type === 'essay') return Boolean(String(question.correctAnswer || '').trim());
  const index = typeof question.correctIndex === 'number' ? question.correctIndex : -1;
  return index >= 0 && Boolean(String(options[index] || '').trim());
}

/**
 * Where a row's answer stands, in the three states the editor shows.
 *
 * "Confirmed" means the document itself said so - a mark, the file's font weight, a printed key, a key
 * table, or the answer phrase found in the source. "Model" means a model supplied it with no evidence
 * from the file. "Unconfirmed" means there is no answer to trust at all. The badge used to have two
 * states, so every row read "needs review" whether it was right or not, and a student learned to
 * ignore it.
 */
export type AnswerProvenance = 'confirmed' | 'model' | 'unconfirmed';

const MODEL_SOURCES = new Set(['reviewed', 'ai-accepted', 'unsupported']);

/** True when the audit moved the answer to a different option; the badge says so in its tooltip. */
export function answerCorrectedByAudit(question: GeneratedQuestion): boolean {
  return String(question.answerSource || '') === 'audited-corrected';
}

export function answerProvenance(question: GeneratedQuestion): AnswerProvenance {
  if ((question.textUnclear || '').trim()) return 'unconfirmed';
  if ((question.languageMismatch || '').trim()) return 'unconfirmed';
  if (question.reviewRequired || question.ocrReview) {
    // A row flagged for review can still say where its answer came from, but it is not confirmed.
    return CONFIRMED_SOURCES.has(String(question.answerSource || '')) ? 'model' : 'unconfirmed';
  }
  const source = String(question.answerSource || '');
  if (CONFIRMED_SOURCES.has(source) && answerIsConfirmed(question)) return 'confirmed';
  if (MODEL_SOURCES.has(source)) return 'model';
  const hasAnswer = question.type === 'essay'
    ? Boolean(String(question.correctAnswer || '').trim())
    : typeof question.correctIndex === 'number' && question.correctIndex >= 0
      && Boolean(String((question.options || [])[question.correctIndex] || '').trim());
  return hasAnswer ? 'model' : 'unconfirmed';
}

export interface ReviewSummary {
  total: number;
  needsReview: number;
  noKey: number;
  fromKeyTable: number;
  statements: number;
  languageMismatch: number;
  unclear: number;
  essays: number;
}

/** The one line the editor shows above the questions after a run. */
export function summariseReview(questions: GeneratedQuestion[]): ReviewSummary {
  const summary: ReviewSummary = { total: 0, needsReview: 0, noKey: 0, fromKeyTable: 0, statements: 0, languageMismatch: 0, unclear: 0, essays: 0 };
  for (const question of questions || []) {
    summary.total += 1;
    if (question?.type === 'essay') summary.essays += 1;
    const flags = questionReviewFlags(question);
    if (flags.includes('needs-review')) summary.needsReview += 1;
    if (flags.includes('no-key')) summary.noKey += 1;
    if (flags.includes('key-from-table')) summary.fromKeyTable += 1;
    if (flags.includes('statement')) summary.statements += 1;
    if (flags.includes('language')) summary.languageMismatch += 1;
    if (flags.includes('unclear')) summary.unclear += 1;
  }
  return summary;
}

/** Row wording. The editor picks the language; the lib keeps the pair together. */
export const REVIEW_FLAG_LABELS: Record<QuestionReviewFlag, { ar: string; en: string }> = {
  'needs-review': { ar: 'محتاج مراجعة', en: 'Needs review' },
  'no-key': { ar: 'مفيش إجابة محددة', en: 'No answer found' },
  'key-from-table': { ar: 'الإجابة من جدول المفاتيح', en: 'Answer from the key table' },
  'key-from-mark': { ar: 'الإجابة من علامة في الملف', en: 'Answer from a mark in the file' },
  'key-reviewed': { ar: 'الإجابة اتفق عليها قراءتين', en: 'Answer agreed by two reads' },
  statement: { ar: 'اتحوّل من جملة لسؤال', en: 'Turned from a statement into a question' },
  language: { ar: 'لغته مختلفة عن لغة الملف', en: "Language differs from the file's" },
  unclear: { ar: 'النص مش واضح، راجع السؤال ده', en: 'Text unclear, check this row' },
};
