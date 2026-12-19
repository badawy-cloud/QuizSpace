import { describe, expect, it } from 'vitest';

import { cosmicMatchPairScore } from './miniGamesEngine';

/**
 * What a الذاكرة الفضائية round is worth.
 *
 * The server pays 25% of the score in coins and 40% in XP, and it clamps the score at 1600
 * (public.mini_game_plays_prepare). The scoring weights decide whether that clamp ever binds: with
 * the old ones a perfect round scored about 2,955 and a slow full clear about 2,715, so both hit
 * the ceiling and paid the same 400 coins and 640 XP. These tests pin the round the best play is
 * worth and the fact that weaker rounds now pay less.
 */

const CAP = 1600;

// Mirrors public.mini_game_plays_prepare: clamp the score, then 25% coins and 40% XP.
function serverPayout(score: number) {
  const capped = Math.max(0, Math.min(score, CAP));
  return {
    capped,
    coins: Math.max(10, Math.floor(capped * 0.25)),
    xp: Math.max(15, Math.floor(capped * 0.4)),
  };
}

function roundScore(pairs: number, timeLeftAtMatch: number[]): number {
  let score = 0;
  for (let i = 0; i < pairs; i += 1) score += cosmicMatchPairScore(i + 1, timeLeftAtMatch[i]);
  return score;
}

describe('cosmic match round score', () => {
  it('keeps a perfect round at the ceiling and paying the full 400 coins and 640 XP', () => {
    // Six pairs, six moves, the best combo, 17 seconds gone: the clock read 28 to 29 seconds at
    // each match, 171 seconds left in total. This is the round that was played on the QA account.
    const score = roundScore(6, [28, 29, 28, 29, 28, 29]);

    expect(score).toBe(1698);
    expect(serverPayout(score)).toEqual({ capped: 1600, coins: 400, xp: 640 });
  });

  it('pays a slow full clear less than a perfect one', () => {
    const perfect = serverPayout(roundScore(6, [28, 29, 28, 29, 28, 29]));
    // One pair every seven seconds: 38, 31, 24, 17, 10 and 3 seconds left.
    const slow = serverPayout(roundScore(6, [38, 31, 24, 17, 10, 3]));

    expect(slow.capped).toBeLessThan(perfect.capped);
    expect(slow).toEqual({ capped: 1410, coins: 352, xp: 564 });
  });

  it('pays a five-pair round less than a full clear', () => {
    const slowFullClear = serverPayout(roundScore(6, [38, 31, 24, 17, 10, 3]));
    const fivePairs = serverPayout(roundScore(5, [39, 33, 27, 21, 15]));

    expect(fivePairs.coins).toBeLessThan(slowFullClear.coins);
    expect(fivePairs).toEqual({ capped: 1290, coins: 322, xp: 516 });
  });

  it('still pays the same to a round that beats the ceiling', () => {
    // A faster perfect round only adds time bonus; the server still pays the ceiling.
    const faster = serverPayout(roundScore(6, [31, 31, 31, 31, 31, 31]));

    expect(faster).toEqual({ capped: 1600, coins: 400, xp: 640 });
  });
});
