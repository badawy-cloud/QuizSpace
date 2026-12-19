// The result screen's pass rule, and the "one burst per result" bookkeeping behind the
// Paper Confetti celebration.
//
// QuizResolver already decides pass or fail for the grade line and the score banner: a result
// passes when the server-verified score has arrived, no written answer is still waiting for the
// creator, and the score reaches half the questions. The celebration reads that same rule here
// rather than inventing a threshold of its own, so confetti can never disagree with the grade
// printed next to it.

export interface QuizResultFacts {
  /** The score the server verified. The local draft score is not a result. */
  score: number;
  /** What the score is out of: the objective questions while a written answer is pending. */
  basis: number;
  /** False while the server is still verifying; a result nobody has confirmed is not a pass. */
  scoreReady: boolean;
  /** True while a written answer is still waiting for the creator to grade it. */
  pendingManualEssay: boolean;
}

/**
 * True when the result screen should call this attempt a pass.
 *
 * Mirrors the banner in QuizResolver: `reportScore >= reportBasis / 2` once the score is ready
 * and nothing is pending, and never on a pending or unverified result.
 */
export function isPassingQuizResult({ score, basis, scoreReady, pendingManualEssay }: QuizResultFacts): boolean {
  if (!scoreReady || pendingManualEssay) return false;
  if (!Number.isFinite(score) || !Number.isFinite(basis) || basis <= 0) return false;
  return score >= basis / 2;
}

export const CELEBRATION_STORAGE_PREFIX = 'quiz_result_celebrated:';

/**
 * Identity of one result, stable across a reload of it.
 *
 * The score and the question count are part of the key because that is what a reloaded result
 * still knows: the stored session restores the score, not the server's attempt id. Same quiz,
 * same account, same score, same number of questions means the same result, so a reload of it
 * does not celebrate a second time.
 */
export function quizResultCelebrationKey(parts: {
  quizId: string | number;
  userId?: string | null;
  score: number;
  basis: number;
}): string {
  return `${CELEBRATION_STORAGE_PREFIX}${parts.quizId}:${parts.userId || 'anonymous'}:${parts.score}/${parts.basis}`;
}

function sessionStorageOrNull(): Storage | null {
  try {
    return typeof window === 'undefined' ? null : window.sessionStorage;
  } catch {
    // Storage can be denied (private mode, blocked cookies); a celebration is not worth an error.
    return null;
  }
}

/**
 * True the first time this tab asks about a result, false afterwards.
 *
 * sessionStorage rather than localStorage: the guard is about not replaying the same celebration
 * inside one tab (a reload of the result, a remount of the screen), not about remembering it
 * forever. A new tab is a fresh visit and celebrates again.
 */
export function claimQuizResultCelebration(key: string, storage: Storage | null = sessionStorageOrNull()): boolean {
  if (!key) return false;
  if (!storage) return true;
  try {
    if (storage.getItem(key)) return false;
    storage.setItem(key, String(Date.now()));
    return true;
  } catch {
    return true;
  }
}

/** Lets the next attempt at the same score celebrate again, which is what a retake is. */
export function releaseQuizResultCelebration(key: string, storage: Storage | null = sessionStorageOrNull()): void {
  if (!key || !storage) return;
  try {
    storage.removeItem(key);
  } catch {
    // Nothing to release if the store is unavailable.
  }
}
