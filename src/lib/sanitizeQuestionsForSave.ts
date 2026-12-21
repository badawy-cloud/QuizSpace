import { normalizeArabicText } from './arabicText';
import type { Question } from '../types';

export function cleanQuizText(value: unknown): string {
  return normalizeArabicText(value);
}

/**
 * The rows the preview modal and the save both read.
 *
 * This lives outside the page so a test can walk a question the whole way: worker result, draft,
 * preview, saved row. Three times a field died in a mapping like this one - the line builder's size
 * and position, the provenance into the draft, the provenance into the preview - so the rule is:
 * spread the row, then override only the fields you mean to change. Never list the fields you
 * happen to remember; the ones you forget are the ones the reader needed.
 */
export function sanitizeQuestionsForSave(questions: Question[], stamp = Date.now()): Question[] {
  return questions.map((q, index) => ({
    ...q,
    id: q.id || `q-${index}-${stamp}`,
    type: q.type || 'mcq',
    text: cleanQuizText(q.text),
    options: q.type === 'tf'
      ? (/^[^\u0600-\u06ff]*[A-Za-z][^\u0600-\u06ff]*$/u.test(q.text) ? ['True', 'False'] : ['صح', 'خطأ'])
      : (q.options || []).map(option => cleanQuizText(option)),
    correctIndex: typeof q.correctIndex === 'number' ? q.correctIndex : -1,
    correctAnswer: cleanQuizText(q.correctAnswer),
    explanation: cleanQuizText(q.explanation),
    imageUrl: q.imageUrl || '',
  }));
}
