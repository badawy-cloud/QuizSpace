import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import {
  AD_INTERVAL_STAGES,
  adDue,
  highestClearedOf,
  ladderComplete,
  nextStageAfter,
  starsForAttempts,
  stageUnlocked,
  STAGE_COUNT,
} from './secretWordRules';

// The rules are constants and plain functions, so the web game and a Flutter
// port apply the same ones and a change is one number.

describe('the ladder', () => {
  it('opens stage one to everybody and locks the rest until the one before is cleared', () => {
    expect(stageUnlocked(1, 0)).toBe(true);
    expect(stageUnlocked(2, 0)).toBe(false);
    expect(stageUnlocked(2, 1)).toBe(true);
    expect(stageUnlocked(7, 6)).toBe(true);
    expect(stageUnlocked(9, 6)).toBe(false);
    // A cleared stage stays open for a replay.
    expect(stageUnlocked(3, 6)).toBe(true);
    expect(stageUnlocked(0, 6)).toBe(false);
    expect(stageUnlocked(STAGE_COUNT + 1, STAGE_COUNT)).toBe(false);
  });

  it('opens the stage after the highest cleared one, and stops at the last', () => {
    expect(nextStageAfter(0)).toBe(1);
    expect(nextStageAfter(4)).toBe(5);
    expect(nextStageAfter(STAGE_COUNT)).toBe(STAGE_COUNT);
    expect(highestClearedOf([1, 5, 3])).toBe(5);
    expect(ladderComplete(STAGE_COUNT)).toBe(true);
    expect(ladderComplete(STAGE_COUNT - 1)).toBe(false);
  });

  it('pays three stars clean, two with one hint or one wrong password, one with more', () => {
    expect(starsForAttempts(0, 0)).toBe(3);
    expect(starsForAttempts(1, 0)).toBe(2);
    expect(starsForAttempts(0, 1)).toBe(2);
    expect(starsForAttempts(2, 0)).toBe(1);
    expect(starsForAttempts(0, 2)).toBe(1);
    expect(starsForAttempts(1, 1)).toBe(1);
    expect(starsForAttempts(3, 4)).toBe(1);
    // Nonsense from a caller never pays more than a clean solve.
    expect(starsForAttempts(-2, -1)).toBe(3);
    expect(starsForAttempts(0.4, 0)).toBe(3);
  });

  it('has the database work the stars out from those counts, not from the page', () => {
    // The rule has to live where the reward is paid, or a guessed password is
    // worth as much as a clean solve.
    const sql = readFileSync(
      new URL('../../supabase/migrations/20261211150000_secret_word_stars_from_attempts.sql', import.meta.url),
      'utf8',
    );
    expect(sql).toContain('p_hints');
    expect(sql).toContain('p_wrong');
    expect(sql).toMatch(/v_penalties\s*:=\s*greatest\(0, coalesce\(p_hints, 0\)\)\s*\+\s*greatest\(0, coalesce\(p_wrong, 0\)\)/);
    expect(sql).toMatch(/when v_penalties <= 0 then 3/);
    expect(sql).toMatch(/when v_penalties = 1 then 2/);
    expect(sql).toMatch(/else 1/);
    // No window where a stage clear fails: the old three-argument form stays as a
    // wrapper that turns its star count into penalties and calls the new rule.
    expect(sql).not.toMatch(/drop function/i);
    expect(sql).toMatch(/create or replace function public\.secret_word_clear_stage\(\s*p_stage integer,\s*p_score integer,\s*p_stars integer\s*\)/);
    expect(sql).toMatch(/return public\.secret_word_clear_stage\(p_stage, p_score, v_penalties, 0\)/);
  });

  it('owes an ad every three cleared stages, never before', () => {
    expect(AD_INTERVAL_STAGES).toBe(3);
    expect(adDue(0)).toBe(false);
    expect(adDue(2)).toBe(false);
    expect(adDue(3)).toBe(true);
    expect(adDue(4)).toBe(true);
  });
});
