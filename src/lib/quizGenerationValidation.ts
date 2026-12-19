export function filterValidGeneratedQuestions<T extends { text?: unknown; type?: unknown; options?: unknown }>(questions: T[] | null | undefined): T[] {
  return (questions || []).filter((question) => {
    if (String(question?.text || '').trim().length === 0) return false;
    if (question?.type !== 'mcq') return true;
    // Never put an unusable MCQ card with blank options into the editor.
    return Array.isArray(question?.options)
      && question.options.filter((option) => String(option || '').trim().length > 0).length >= 2;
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

/** Compare question prompts the way a reader would: ignore diacritics, alef/ya/ta-marbuta variants and punctuation. */
export function normalizeQuestionText(text: unknown): string {
  return String(text ?? '')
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
export function dedupeGeneratedQuestions<T extends { text?: unknown }>(
  questions: T[] | null | undefined,
): GeneratedQuestionDedupe<T> {
  const seen = new Set<string>();
  const kept: T[] = [];
  let duplicateCount = 0;
  for (const question of questions || []) {
    const key = normalizeQuestionText(question?.text);
    if (!key) {
      kept.push(question);
      continue;
    }
    if (seen.has(key)) {
      duplicateCount += 1;
      continue;
    }
    seen.add(key);
    kept.push(question);
  }
  return { questions: kept, duplicateCount };
}
