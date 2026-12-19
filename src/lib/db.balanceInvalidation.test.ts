import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

// Measured live: after a chest claim the arcade chips kept the pre-claim numbers for about nine
// seconds. The profile read is single-flighted and held for 8 s, so the refresh the claim triggers
// is answered from the copy taken before the write. The chest and the daily challenge were fixed
// first; these are the other writes that move the same balances, and every one of them has to drop
// the cached read for the same reason: the write is what makes the cache wrong.
//
// Source assertions, the same shape as db.claimInvalidation.test.ts: the invalidation has to sit in
// the write, because that is where the balance changes and no caller can be trusted to remember it.

const dbSource = readFileSync(new URL('./db.ts', import.meta.url), 'utf8');
const gamesSource = readFileSync(new URL('./miniGamesServer.ts', import.meta.url), 'utf8');

function bodyOf(source: string, name: string): string {
  const start = source.indexOf(`export async function ${name}(`);
  expect(start).toBeGreaterThan(-1);
  const end = source.indexOf('\n}', start);
  return source.slice(start, end);
}

const writes: Array<[string, string, string]> = [
  ['the store purchase', 'db.ts', 'purchaseRewardItem'],
  ['the lucky wheel', 'db.ts', 'claimLuckyWheel'],
  ['the mystery box', 'db.ts', 'claimMysteryBox'],
  ['a weekly task payout', 'db.ts', 'claimWeeklyTask'],
  ['arcade stars', 'db.ts', 'awardGameStars'],
  ['secret-word stars', 'db.ts', 'awardSecretWordStars'],
  ['the star to coin exchange', 'db.ts', 'exchangeStarsForCoins'],
  ['the brain challenge', 'db.ts', 'submitBrainChallenge'],
  ['a daily engagement reward', 'db.ts', 'claimDailyEngagementReward'],
  ['a class challenge payout', 'db.ts', 'claimLearningClassChallenge'],
  ['a season reward', 'db.ts', 'claimLearningSeasonReward'],
  ['a coupon redemption', 'db.ts', 'redeemCouponForUser'],
  ['a paid daily quiz refresh', 'db.ts', 'claimUserDailyQuizRefresh'],
  ['a quiz attempt', 'db.ts', 'submitQuizAttempt'],
  ['an arcade game payout', 'miniGamesServer.ts', 'claimGamePlay'],
];

describe('every write that moves a balance drops the cached profile read', () => {
  it.each(writes)('%s', (_label, file, name) => {
    const source = file === 'db.ts' ? dbSource : gamesSource;
    expect(bodyOf(source, name)).toContain('invalidateProfileStats(');
  });

  it('keeps the two claims that were fixed first', () => {
    expect(bodyOf(dbSource, 'claimDailyGift')).toContain('invalidateProfileStats(');
    expect(bodyOf(dbSource, 'claimDailyChallenge')).toContain('invalidateProfileStats(');
  });
});
