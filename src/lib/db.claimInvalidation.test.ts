import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

// Measured live on the arcade hub: after a successful daily chest claim the balance chips kept
// the old numbers for about nine seconds, then caught up without a reload. The profile read is
// single-flighted and held for 8 seconds, so the refresh the claim triggers is answered from the
// copy taken before the claim. Instrumenting window.fetch showed it directly: dispatching the
// update event inside the window made no profile request at all (only the balances read), and the
// same dispatch after the window fired the profile read immediately.
//
// These are source assertions: the invalidation has to happen in the claim, because that is where
// the balance changes, and no caller can be trusted to remember it.

const source = readFileSync(new URL('./db.ts', import.meta.url), 'utf8');

function claimBody(name: string): string {
  const start = source.indexOf(`export async function ${name}(`);
  expect(start).toBeGreaterThan(-1);
  const end = source.indexOf('\n}', start);
  return source.slice(start, end);
}

describe('a reward claim invalidates the cached profile read', () => {
  it('drops the cached read when the daily gift pays', () => {
    expect(claimBody('claimDailyGift')).toContain('invalidateProfileStats()');
  });

  it('drops it when a daily challenge pays', () => {
    expect(claimBody('claimDailyChallenge')).toContain('invalidateProfileStats()');
  });

  it('clears both the in-flight entry and the stored snapshot', () => {
    const start = source.indexOf('export function invalidateProfileStats');
    const body = source.slice(start, source.indexOf('\n}', start));
    expect(body).toContain('profileStatsFlights.delete(userId)');
    expect(body).toContain('localStorage.removeItem(PROFILE_CACHE_PREFIX + userId)');
    expect(body).toContain('profileStatsFlights.clear()');
  });
});
