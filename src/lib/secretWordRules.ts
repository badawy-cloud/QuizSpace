import { SECRET_WORD_STAGE_COUNT } from './secretWordStages';

/**
 * The rules of «كلمة السر», kept as constants and plain functions.
 *
 * Nothing here is React, DOM or platform specific: the web game, a Flutter port
 * and the database all express the same rules, and a rule change is one number
 * or one function rather than a hunt through a component.
 */

/** How many stages the ladder has. */
export const STAGE_COUNT = SECRET_WORD_STAGE_COUNT;

/**
 * How many completed stages sit between two ads.
 *
 * There is no daily limit on play: a member plays straight through. After this
 * many stages are cleared, one ad plays and play carries on. Change this number
 * and both the countdown and the server's count follow it.
 */
export const AD_INTERVAL_STAGES = 3;

/** The most stars one stage can pay. */
export const MAX_STARS_PER_STAGE = 3;

/** Stage 1 is open, and a stage opens once the one before it is cleared. */
export function stageUnlocked(stage: number, highestCleared: number): boolean {
  if (!Number.isFinite(stage) || stage < 1 || stage > STAGE_COUNT) return false;
  return stage <= Math.max(0, highestCleared) + 1;
}

/** The stage a member opens next: the first one they have not cleared. */
export function nextStageAfter(highestCleared: number): number {
  return Math.min(Math.max(0, Math.floor(highestCleared)) + 1, STAGE_COUNT);
}

/**
 * Stars a cleared stage pays.
 *
 * Three for a clean solve, two with one hint or one wrong password, one with
 * more. A wrong password costs what a hint costs, so a guessed answer is never
 * worth more than an honest one. The database applies this same rule from the
 * counts the game sends, so the stars cannot be raised from the page.
 */
export function starsForAttempts(hintsUsed: number, wrongAttempts: number): number {
  const penalties = Math.max(0, Math.floor(hintsUsed) || 0) + Math.max(0, Math.floor(wrongAttempts) || 0);
  if (penalties <= 0) return MAX_STARS_PER_STAGE;
  if (penalties === 1) return 2;
  return 1;
}

/** Whether an ad is owed at this point in the ladder. */
export function adDue(stagesSinceAd: number): boolean {
  return Math.max(0, Math.floor(stagesSinceAd)) >= AD_INTERVAL_STAGES;
}

/** The highest stage cleared, from a list of cleared stage numbers. */
export function highestClearedOf(cleared: number[]): number {
  return cleared.reduce((highest, stage) => (stage > highest ? stage : highest), 0);
}

/** Whether every stage is cleared. */
export function ladderComplete(highestCleared: number): boolean {
  return highestCleared >= STAGE_COUNT;
}
