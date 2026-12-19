import type { Quiz } from '../types';

/**
 * The number of questions to show on a card or a summary line.
 *
 * Prefers the `question_count` the server can send on its own, so a card never
 * needs the whole `questions` array just to print a number. Falls back to the
 * loaded array whenever the count is not there, so nothing changes today.
 */
export function quizQuestionCount(
  quiz: (Pick<Quiz, 'questions'> & { questionCount?: number }) | null | undefined,
): number {
  if (!quiz) return 0;
  const counted = typeof quiz.questionCount === 'number' ? quiz.questionCount : NaN;
  if (Number.isFinite(counted) && counted >= 0) return counted;
  return Array.isArray(quiz.questions) ? quiz.questions.length : 0;
}
