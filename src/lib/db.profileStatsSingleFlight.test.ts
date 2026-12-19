import { beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * Five callers, one bundle.
 *
 * A cold load fires several auth events for the same account. Each one read the profile stats and
 * each one saved the profile row first, and that save cleared the cached read for the user. So the
 * next event started the whole bundle again: enhanced profile, membership, badge, quizzes,
 * completions, follows. On the live site that was fourteen bundles in two and a half minutes.
 *
 * Two rules keep it to one: a read that is still running is never evicted by a cache clear, and a
 * read that failed is still a read that happened, so the callers arriving after it share its result
 * for the same window instead of paying for the bundle again.
 */

const mocks = vi.hoisted(() => ({ from: vi.fn(), rpc: vi.fn(), getSession: vi.fn() }));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: { from: mocks.from, rpc: mocks.rpc, auth: { getSession: mocks.getSession } },
}));

import { clearProfileStatsCache, getUserProfileStats, readMembershipOnce } from './db';

const builderFor = () => {
  const result = { data: null, error: null };
  const builder: Record<string, unknown> = {
    select: () => builder,
    eq: () => builder,
    or: () => builder,
    order: () => builder,
    limit: () => builder,
    range: () => builder,
    in: () => builder,
    neq: () => builder,
    insert: () => Promise.resolve(result),
    update: () => builder,
    upsert: () => builder,
    maybeSingle: () => Promise.resolve(result),
    single: () => Promise.resolve(result),
    then: (onOk: (v: unknown) => unknown, onErr?: (e: unknown) => unknown) =>
      Promise.resolve(result).then(onOk, onErr),
  };
  return builder;
};

let releaseRead: (value: unknown) => void = () => {};
const gate = () => new Promise<unknown>((resolve) => { releaseRead = resolve; });

const bundles = () =>
  mocks.rpc.mock.calls.filter(([name]) => name === 'get_enhanced_public_profile').length;

beforeEach(() => {
  mocks.from.mockReset();
  mocks.rpc.mockReset();
  mocks.getSession.mockReset();
  mocks.from.mockImplementation(() => builderFor());
  mocks.getSession.mockResolvedValue({ data: { session: null } });
  clearProfileStatsCache();
});

describe('one profile stats read per page load', () => {
  it('serves five callers from one bundle when a save clears the cache between them', async () => {
    const pending = gate();
    mocks.rpc.mockImplementation((name: string) => {
      if (name === 'get_enhanced_public_profile') return pending;
      return Promise.resolve({ data: null, error: null });
    });

    const callers: Promise<unknown>[] = [];
    for (let i = 0; i < 5; i += 1) {
      callers.push(getUserProfileStats('user-1').catch(() => null));
      // Each auth event saved the profile row, and that save cleared this user's cached read
      // while the read it had already asked for was still running.
      clearProfileStatsCache('user-1');
    }

    releaseRead({ data: { uid: 'user-1', name: 'Player', xp: 1 }, error: null });
    await Promise.all(callers);

    expect(bundles()).toBe(1);
  });

  it('shares one read when the row comes back empty', async () => {
    mocks.rpc.mockImplementation((name: string) => {
      if (name === 'get_enhanced_public_profile') return Promise.resolve({ data: null, error: { message: 'down' } });
      return Promise.resolve({ data: null, error: null });
    });

    const first = await getUserProfileStats('user-2');
    const second = await getUserProfileStats('user-2');

    expect(first).toBeDefined();
    expect(second).toBeDefined();
    expect(bundles()).toBe(1);
  });
});

describe('a profile save does not re-pay for the membership read either', () => {
  it('keeps a membership read that is still running across a cache clear', async () => {
    const pending = gate();
    mocks.rpc.mockImplementation((name: string) => {
      if (name === 'get_my_membership_status') return pending;
      return Promise.resolve({ data: null, error: null });
    });

    const first = readMembershipOnce('user-3');
    // The save that used to drop this read while it was still running.
    clearProfileStatsCache('user-3');
    const second = readMembershipOnce('user-3');

    releaseRead({ data: { plan: 'free' }, error: null });
    await Promise.all([first, second]);

    const membershipCalls = mocks.rpc.mock.calls.filter(([name]) => name === 'get_my_membership_status').length;
    expect(membershipCalls).toBe(1);
  });
});
