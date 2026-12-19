import { describe, expect, it } from 'vitest';
import {
  claimQuizResultCelebration,
  isPassingQuizResult,
  quizResultCelebrationKey,
  releaseQuizResultCelebration,
} from './quizResultCelebration';

/** A minimal Storage, so these tests do not need a DOM. */
function memoryStorage(): Storage & { dump: () => Record<string, string> } {
  const data = new Map<string, string>();
  return {
    get length() {
      return data.size;
    },
    clear: () => data.clear(),
    getItem: (key: string) => (data.has(key) ? (data.get(key) as string) : null),
    key: (index: number) => Array.from(data.keys())[index] ?? null,
    removeItem: (key: string) => {
      data.delete(key);
    },
    setItem: (key: string, value: string) => {
      data.set(key, value);
    },
    dump: () => Object.fromEntries(data),
  } as Storage & { dump: () => Record<string, string> };
}

describe('the pass rule the result screen celebrates on', () => {
  it('passes at half the questions, the same line the grade and the banner use', () => {
    expect(isPassingQuizResult({ score: 5, basis: 10, scoreReady: true, pendingManualEssay: false })).toBe(true);
    expect(isPassingQuizResult({ score: 4, basis: 10, scoreReady: true, pendingManualEssay: false })).toBe(false);
    expect(isPassingQuizResult({ score: 10, basis: 10, scoreReady: true, pendingManualEssay: false })).toBe(true);
  });

  it('does not pass a result the server has not verified yet', () => {
    // The result screen renders before the score comes back; that is not a pass, it is nothing.
    expect(isPassingQuizResult({ score: 0, basis: 10, scoreReady: false, pendingManualEssay: false })).toBe(false);
    expect(isPassingQuizResult({ score: 9, basis: 10, scoreReady: false, pendingManualEssay: false })).toBe(false);
  });

  it('does not pass while a written answer is still waiting for the creator', () => {
    // The grade line says "pending creator review" here, so the screen must not celebrate it.
    expect(isPassingQuizResult({ score: 6, basis: 10, scoreReady: true, pendingManualEssay: true })).toBe(false);
  });

  it('does not pass a result with no questions to be right about', () => {
    expect(isPassingQuizResult({ score: 0, basis: 0, scoreReady: true, pendingManualEssay: false })).toBe(false);
    expect(isPassingQuizResult({ score: 0, basis: Number.NaN, scoreReady: true, pendingManualEssay: false })).toBe(false);
  });
});

describe('one celebration per result', () => {
  it('gives the first claim the burst and every later claim nothing', () => {
    const storage = memoryStorage();
    const key = quizResultCelebrationKey({ quizId: 'quiz-1', userId: 'user-1', score: 7, basis: 10 });

    expect(claimQuizResultCelebration(key, storage)).toBe(true);
    // This is a reload of the same result, or the same screen mounting again.
    expect(claimQuizResultCelebration(key, storage)).toBe(false);
    expect(claimQuizResultCelebration(key, storage)).toBe(false);
  });

  it('keys a result by quiz, account, score and question count, which is what survives a reload', () => {
    const base = { quizId: 'quiz-1', userId: 'user-1', score: 7, basis: 10 };
    const storage = memoryStorage();

    expect(claimQuizResultCelebration(quizResultCelebrationKey(base), storage)).toBe(true);
    // Same quiz, same account, same score: the same result.
    expect(claimQuizResultCelebration(quizResultCelebrationKey({ ...base }), storage)).toBe(false);
    // A different score is a different result, so it celebrates.
    expect(claimQuizResultCelebration(quizResultCelebrationKey({ ...base, score: 8 }), storage)).toBe(true);
    // So is another account on the same device.
    expect(claimQuizResultCelebration(quizResultCelebrationKey({ ...base, userId: 'user-2' }), storage)).toBe(true);
  });

  it('lets a retake at the same score celebrate again', () => {
    const storage = memoryStorage();
    const key = quizResultCelebrationKey({ quizId: 'quiz-1', userId: 'user-1', score: 7, basis: 10 });

    expect(claimQuizResultCelebration(key, storage)).toBe(true);
    expect(claimQuizResultCelebration(key, storage)).toBe(false);
    releaseQuizResultCelebration(key, storage);
    expect(claimQuizResultCelebration(key, storage)).toBe(true);
  });

  it('celebrates once rather than crashing when the tab has no storage', () => {
    expect(claimQuizResultCelebration('quiz_result_celebrated:quiz-1:anon:1/2', null)).toBe(true);
    expect(releaseQuizResultCelebration('quiz_result_celebrated:quiz-1:anon:1/2', null)).toBeUndefined();
  });
});
