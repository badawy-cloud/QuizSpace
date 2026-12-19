import { beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * One page load asked for the enhanced profile four times and the membership five times, with a
 * chain that takes five to nine seconds on a slow link. The shared read that was meant to prevent
 * that measured freshness from when the read started, so the entry went stale while the first read
 * was still running and the next caller started a second full chain. These tests pin the rule that
 * replaced it: a read that is still running is never stale, and freshness counts from when it
 * settled. They also pin that the membership read is shared, since four different places ask for it.
 */

const state: {
  events: string[];
  enhancedGate: { promise: Promise<unknown>; resolve: (v: unknown) => void };
} = { events: [], enhancedGate: { promise: Promise.resolve(), resolve: () => {} } };

const deferred = () => {
  let resolve!: (v: unknown) => void;
  const promise = new Promise<unknown>((r) => { resolve = r; });
  return { promise, resolve };
};

const thenable = (promise: Promise<unknown>) => ({
  then: (onOk: (v: unknown) => unknown, onErr?: (e: unknown) => unknown) => promise.then(onOk, onErr),
});

const builderFor = (payload: unknown) => {
  const result = { data: payload, error: null };
  const builder: Record<string, unknown> = {
    select: () => builder,
    eq: () => builder,
    or: () => builder,
    order: () => builder,
    limit: () => builder,
    range: () => builder,
    in: () => builder,
    neq: () => builder,
    maybeSingle: () => Promise.resolve(result),
    single: () => Promise.resolve(result),
    then: (onOk: (v: unknown) => unknown, onErr?: (e: unknown) => unknown) =>
      Promise.resolve(result).then(onOk, onErr),
  };
  return builder;
};

const mocks = vi.hoisted(() => ({ from: vi.fn(), rpc: vi.fn(), getSession: vi.fn() }));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: {
    from: mocks.from,
    rpc: mocks.rpc,
    auth: { getSession: mocks.getSession },
  },
}));

import { getUserProfileStats, readMembershipOnce, clearProfileStatsCache } from './db';

const countEvents = (needle: string) => state.events.filter((e) => e === needle).length;

describe('one profile read per user, however many callers', () => {
  beforeEach(() => {
    state.events = [];
    const gate = deferred();
    state.enhancedGate = { promise: gate.promise, resolve: gate.resolve };
    mocks.from.mockReset();
    mocks.rpc.mockReset();
    mocks.getSession.mockReset();
    clearProfileStatsCache();
    vi.restoreAllMocks();

    mocks.getSession.mockResolvedValue({ data: { session: { user: { id: 'user-1' } } }, error: null });
    mocks.from.mockImplementation((table: string) => {
      state.events.push(`from:${table}`);
      if (table === 'users') return builderFor({ uid: 'user-1', name: 'Youssef', is_premium: true, plan_name: 'Gold' });
      return builderFor([]);
    });
    mocks.rpc.mockImplementation((name: string) => {
      state.events.push(`rpc:${name}`);
      if (name === 'get_enhanced_public_profile') return thenable(gate.promise);
      if (name === 'get_my_membership_status') {
        return Promise.resolve({ data: [{ is_premium: true, plan_name: 'Gold', is_expired: false }], error: null });
      }
      return Promise.resolve({ data: null, error: null });
    });
  });

  it('two callers in the same tick share one chain', async () => {
    const a = getUserProfileStats('user-1');
    const b = getUserProfileStats('user-1');
    state.enhancedGate.resolve({ data: [{ uid: 'user-1', name: 'Youssef' }], error: null });
    await Promise.all([a, b]);

    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(1);
  });

  it('a caller arriving nine seconds later still joins the running read instead of starting a second chain', async () => {
    const startedAt = 1_000_000;
    const nowSpy = vi.spyOn(Date, 'now').mockReturnValue(startedAt);
    const first = getUserProfileStats('user-1');
    await Promise.resolve();

    // Nine seconds later the old rule considered the entry stale and started a whole new chain,
    // while the first one was still in flight.
    nowSpy.mockReturnValue(startedAt + 9_000);
    const second = getUserProfileStats('user-1');

    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(1);

    state.enhancedGate.resolve({ data: [{ uid: 'user-1', name: 'Youssef' }], error: null });
    const [a, b] = await Promise.all([first, second]);
    expect(a.userId).toBe('user-1');
    expect(b.userId).toBe('user-1');
    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(1);
  });

  it('reuses a settled read inside the window, and starts a new one after it', async () => {
    const startedAt = 2_000_000;
    const nowSpy = vi.spyOn(Date, 'now').mockReturnValue(startedAt);
    const first = getUserProfileStats('user-1');
    state.enhancedGate.resolve({ data: [{ uid: 'user-1', name: 'Youssef' }], error: null });
    await first;
    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(1);

    nowSpy.mockReturnValue(startedAt + 1_000);
    await getUserProfileStats('user-1');
    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(1);

    // A settled read goes stale after the window; the next caller gets fresh data.
    nowSpy.mockReturnValue(startedAt + 30_000);
    const freshGate = deferred();
    state.enhancedGate = { promise: freshGate.promise, resolve: freshGate.resolve };
    mocks.rpc.mockImplementation((name: string) => {
      state.events.push(`rpc:${name}`);
      if (name === 'get_enhanced_public_profile') return thenable(freshGate.promise);
      return Promise.resolve({ data: null, error: null });
    });
    const third = getUserProfileStats('user-1');
    freshGate.resolve({ data: [{ uid: 'user-1', name: 'Youssef' }], error: null });
    await third;
    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(2);
  });

  it('never shares a read between two different users', async () => {
    mocks.getSession.mockResolvedValue({ data: { session: { user: { id: 'user-1' } } }, error: null });
    const mine = getUserProfileStats('user-1');
    const theirs = getUserProfileStats('user-2');
    state.enhancedGate.resolve({ data: [{ uid: 'user-1', name: 'Youssef' }], error: null });
    await Promise.all([mine, theirs]);

    expect(countEvents('rpc:get_enhanced_public_profile')).toBe(2);
  });
});

describe('the membership read is shared across its callers', () => {
  beforeEach(() => {
    state.events = [];
    mocks.rpc.mockReset();
    mocks.from.mockReset();
    mocks.getSession.mockReset();
    clearProfileStatsCache();
    vi.restoreAllMocks();
    mocks.rpc.mockImplementation((name: string) => {
      state.events.push(`rpc:${name}`);
      return Promise.resolve({ data: [{ is_premium: true, plan_name: 'Gold' }], error: null });
    });
  });

  it('four places asking on one page load produce one call', async () => {
    const results = await Promise.all([
      readMembershipOnce('user-1'),
      readMembershipOnce('user-1'),
      readMembershipOnce('user-1'),
      readMembershipOnce('user-1'),
    ]);
    expect(countEvents('rpc:get_my_membership_status')).toBe(1);
    results.forEach((r) => expect(r.data[0].plan_name).toBe('Gold'));
  });

  it('does not share a failure, so the next caller retries', async () => {
    state.events = [];
    mocks.rpc.mockReset();
    mocks.rpc.mockImplementationOnce(() => Promise.reject(new Error('network down')));
    mocks.rpc.mockImplementation((name: string) => {
      state.events.push(`rpc:${name}`);
      return Promise.resolve({ data: [{ is_premium: true, plan_name: 'Gold' }], error: null });
    });

    const failed = await readMembershipOnce('user-1');
    expect(failed.error).toBeTruthy();

    const retried = await readMembershipOnce('user-1');
    expect(retried.data[0].plan_name).toBe('Gold');
    expect(countEvents('rpc:get_my_membership_status')).toBe(1);
  });
});
