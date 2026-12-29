export function filterValidGeneratedQuestions<T extends { text?: unknown; type?: unknown; options?: unknown }>(questions: T[] | null | undefined): T[] {
  return (questions || []).filter((question) => {
    // Punctuation alone («.», «,.») is not a question: it is what remains
    // when a wrong-language reply was stripped instead of rejected.
    if (!/[\p{L}\p{N}]/u.test(String(question?.text || ''))) return false;
    if (question?.type !== 'mcq') return true;
    // Never put an unusable MCQ card into the editor: blank options, or the
    // same option twice (['القاهرة', 'القاهرة']) leaves two right answers.
    if (!Array.isArray(question?.options)) return false;
    const distinct = new Set(
      question.options
        // Options are compared as written: a decimal or a sign carries meaning.
        .map((option) => String(option ?? '').replace(/[\u064B-\u0652\u0670\u0640]/g, '').replace(/[\u0623\u0625\u0622]/g, '\u0627').replace(/\s+/g, ' ').replace(/[.\u060C,\u061B;]+$/u, '').trim().toLowerCase())
        .filter((option) => option.length > 0),
    );
    return distinct.size >= 2;
  });
}

export type AllowedGeneratedQuestionType = 'mcq' | 'tf' | 'essay';

/** Keep the UI contract authoritative even when a provider ignores part of the prompt. */
export function filterGeneratedQuestionsByType<T extends { type?: unknown }>(
  questions: T[] | null | undefined,
  allowedTypes: AllowedGeneratedQuestionType[],
): T[] {
  const allowed = new Set<AllowedGeneratedQuestionType>(allowedTypes.length ? allowedTypes : ['mcq']);
  return (questions || []).filter((question) => allowed.has(question?.type as AllowedGeneratedQuestionType));
}

/**
 * A leading question label, in whatever form the paper numbers with: `1.`, `١٢)`, `(3)`, `IV.`, `أ)`.
 *
 * p8 is why this exists. Its scan produced the same ten questions twice, once with the paper's Arabic-Indic
 * label in front of the stem and once without, and the collapse key below compared the labels too, so it saw
 * twenty-one questions where the paper has twelve. Stripping the label before the comparison is the part of
 * that fix that does not depend on which reader produced the row.
 */
const LEADING_QUESTION_LABEL = /^\s*(?:\(\s*(?:\d{1,3}|[\u0660-\u0669\u06F0-\u06F9]{1,3}|[ivxlcdm]{1,6}|[A-Za-z\u0621-\u064A])\s*\)|(?:\d{1,3}|[\u0660-\u0669\u06F0-\u06F9]{1,3}|[ivxlcdm]{1,6})\s*[).:\-\u2013\u2014](?![\d\u0660-\u0669\u06F0-\u06F9]))\s*/iu;

export function stripLeadingQuestionLabel(text: unknown): string {
  return String(text ?? '').replace(LEADING_QUESTION_LABEL, '');
}

/** Compare question prompts the way a reader would: ignore the label, diacritics, alef/ya/ta-marbuta variants and punctuation. */
export function normalizeQuestionText(text: unknown): string {
  return stripLeadingQuestionLabel(text)
    .replace(/[\u064B-\u0652\u0670\u0640]/g, '')
    .replace(/[\u0623\u0625\u0622]/g, '\u0627')
    .replace(/\u0649/g, '\u064A')
    .replace(/\u0629/g, '\u0647')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()
    .toLowerCase();
}

export interface GeneratedQuestionDedupe<T> {
  questions: T[];
  duplicateCount: number;
}

/**
 * A provider can repeat a prompt it already wrote. Keeping both puts the same
 * question twice in one quiz; dropping one silently makes the finished quiz
 * shorter than the run claimed. Collapse the repeats and report how many so
 * the caller can say so out loud.
 */
/**
 * The paper's own number for a row, when the extractor read one off the page.
 *
 * Two rows the paper numbered differently are two questions, however alike their stems: the
 * physiology bank asks "What is the name of the apparatus shown in the figure?" at Q1 (kymograph)
 * and again at Q22 (sphygmomanometer), and this collapse - the last one on the client, after the
 * worker's dedupe had already been taught the same rule - deleted Q22 and shifted every later row,
 * so the editor showed 64 of 65 and its Q33/Q59 were the paper's two-line Q34/Q60. Only rows with
 * no paper number, or the same one, may merge.
 */
function paperNumberOf(question: unknown): number {
  const value = Number((question as { paperNumber?: unknown } | null)?.paperNumber);
  return Number.isInteger(value) && value > 0 ? value : 0;
}

export function dedupeGeneratedQuestions<T extends { text?: unknown }>(
  questions: T[] | null | undefined,
): GeneratedQuestionDedupe<T> {
  const seen: Array<{ key: string; paperNumber: number; paperSection: string }> = [];
  const kept: T[] = [];
  let duplicateCount = 0;
  for (const question of questions || []) {
    const key = normalizeQuestionText(question?.text);
    if (!key) {
      kept.push(question);
      continue;
    }
    const paperNumber = paperNumberOf(question);
    const paperSection = String((question as { paperSection?: unknown } | null)?.paperSection || '');
    const isRepeat = seen.some(entry => entry.key === key
      && !(entry.paperSection && paperSection && entry.paperSection !== paperSection)
      && !(entry.paperNumber && paperNumber && entry.paperNumber !== paperNumber));
    if (isRepeat) {
      duplicateCount += 1;
      continue;
    }
    seen.push({ key, paperNumber, paperSection });
    kept.push(question);
  }
  return { questions: kept, duplicateCount };
}
