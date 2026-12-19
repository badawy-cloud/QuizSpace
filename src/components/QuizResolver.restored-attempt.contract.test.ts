import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/components/QuizResolver.tsx'), 'utf8');

/**
 * The real sequence this pins: a quiz opens with a stored session marked completed that holds no
 * answers (they were never written, or the stored session outlived them). The auto-save used to
 * submit that all-null answer set, the server refused it with "Answer count does not match quiz",
 * and the result screen sat on "جارٍ اعتماد الدرجة من الخادم" with no score and no way out.
 *
 * The check has to key off the answers themselves, not off a "restored" flag: the flag is cleared
 * on remount while the restored state survives, which is exactly how the first attempt at this fix
 * failed on a live quiz.
 */
describe('a completed attempt with no recorded answers is never submitted', () => {
  const guardAt = source.indexOf('if (!recordedAnswers.some(answer => answer !== null))');
  const submitAt = source.indexOf('await submitQuizAttempt(');

  it('guards before the submit call', () => {
    expect(guardAt).toBeGreaterThan(-1);
    expect(submitAt).toBeGreaterThan(guardAt);
  });

  it('does not depend on a restore flag that a remount can clear', () => {
    expect(source).not.toContain('restoredCompletedRef');
  });

  it('counts a typed essay answer as recorded', () => {
    const guard = source.slice(guardAt - 900, submitAt);
    expect(guard).toContain("question.type === 'essay'");
    expect(guard).toContain('essayText');
  });

  it('adopts the score the server already holds when there is one', () => {
    const guard = source.slice(guardAt, submitAt);
    expect(guard).toContain('getCompletionsByQuizId(quizId)');
    expect(guard).toContain('setAuthoritativeScore(storedBest.score)');
    expect(guard).toContain('revealPrivateAnswerReview(storedBest.id, storedBest.score)');
  });

  it('says so plainly when the server holds no result for this quiz', () => {
    const guard = source.slice(guardAt, submitAt);
    expect(guard).toContain('setAttemptHasNoAnswers(true)');
    expect(source).toContain('لا توجد إجابات محفوظة لهذه المحاولة');
  });

  it('clears the notice when the student retakes', () => {
    const retakeAt = source.indexOf('const handleRetake');
    expect(retakeAt).toBeGreaterThan(-1);
    expect(source.slice(retakeAt, retakeAt + 900)).toContain('setAttemptHasNoAnswers(false);');
  });
});
