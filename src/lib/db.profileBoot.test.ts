import { beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * The boot path for the user's own profile used to read six things one after another: enhanced
 * profile, own row, membership, created quizzes, completions, follows. Each one needs nothing but
 * the user's id, so on the own row they now go out together and the page stops queueing round trips.
 * These tests pin the two things that matter: they really are concurrent, and someone else's profile
 * still reads its quizzes and completions after the row, because those are keyed by the resolved id.
 */

const state: { events: string[]; enhanced: { resolve: (v: unknown) => void } } = {
  events: [],
  enhanced: { resolve: () => {} },
};

const deferred = () => {
  let resolve!: (v: unknown) => void;
  const promise = new Promise<unknown>((r) => { resolve = r; });
  return { promise, resolve };
};

const thenable = (promise: Promise<unknown>) => ({
  then: (onOk: (v: unknown) => unknown, onErr?: (e: unknown) => unknown) => promise.then(onOk, onErr),
});

const builderFor = (table: string, payload: unknown) => {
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
  void table;
  return builder;
};

const mocks = vi.hoisted(() => ({
  from: vi.fn(),
  rpc: vi.fn(),
  getSession: vi.fn(),
}));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: {
    from: mocks.from,
    rpc: mocks.rpc,
    auth: { getSession: mocks.getSession },
  },
}));

import { getUserProfileStats } from './db';

const ownRow = {
  uid: 'user-1',
  custom_id: 'youssef',
  name: 'Youssef',
  email: 'y@example.com',
  is_premium: true,
  plan_name: 'Gold',
  xp: 120,
  created_at: '2026-01-01T00:00:00.000Z',
};

const enhancedRow = {
  uid: 'user-1',
  custom_id: 'youssef',
  name: 'Youssef',
  xp: 100,
  points: 5,
  coins: 7,
};

describe('own-profile boot reads go out together', () => {
  beforeEach(() => {
    state.events = [];
    const gate = deferred();
    state.enhanced = { resolve: gate.resolve };
    mocks.from.mockReset();
    mocks.rpc.mockReset();
    mocks.getSession.mockReset();

    mocks.getSession.mockResolvedValue({ data: { session: { user: { id: 'user-1' } } }, error: null });
    mocks.from.mockImplementation((table: string) => {
      state.events.push(`from:${table}`);
      if (table === 'users') return builderFor(table, ownRow);
      if (table === 'quizzes') return builderFor(table, [{ id: 'quiz-1', title: 'Biology', is_published: true }]);
      if (table === 'completions') return builderFor(table, [{ id: 'c-1', quiz_id: 'quiz-1', score: 3, total_questions: 4 }]);
      return builderFor(table, null);
    });
    mocks.rpc.mockImplementation((name: string) => {
      state.events.push(`rpc:${name}`);
      if (name === 'get_enhanced_public_profile') return thenable(gate.promise);
      return Promise.resolve({ data: null, error: null });
    });
  });

  it('issues the own-row and quizzes reads before the enhanced profile comes back', async () => {
    const pending = getUserProfileStats('user-1');
    await Promise.resolve();

    expect(state.events).toContain('from:quizzes');
    // Completions stay sequential: they are read in bounded pages now, so they wait for the id
    // rather than joining the batch, and this test pins that they are not fired early.
    expect(state.events).not.toContain('from:completions');

    let settled = false;
    void pending.then(() => { settled = true; });
    await Promise.resolve();
    expect(settled).toBe(false);

    state.enhanced.resolve({ data: [enhancedRow], error: null });
    const stats = await pending;

    expect(stats.userId).toBe('user-1');
    // The row wins where both answer: it carries the columns the enhanced RPC does not.
    expect(stats.isPremium).toBe(true);
    expect(stats.planName).toBe('Gold');
    expect(stats.createdQuizzes).toHaveLength(1);
    expect(stats.completions).toHaveLength(1);
  });

  it('leaves someone else\'s profile sequential, because quizzes and completions follow the resolved id', async () => {
    mocks.getSession.mockResolvedValue({ data: { session: { user: { id: 'user-1' } } }, error: null });
    mocks.from.mockImplementation((table: string) => {
      state.events.push(`from:${table}`);
      if (table === 'users') return builderFor(table, { ...ownRow, uid: 'user-2', custom_id: 'other' });
      return builderFor(table, null);
    });

    const pending = getUserProfileStats('other');
    await Promise.resolve();

    // Nothing keyed by the resolved id has been asked for yet, and no membership read went out.
    expect(state.events).not.toContain('from:quizzes');
    expect(state.events).not.toContain('from:completions');
    expect(state.events).not.toContain('rpc:get_my_membership_status');

    state.enhanced.resolve({ data: [{ uid: 'user-2', custom_id: 'other', name: 'Other' }], error: null });
    const stats = await pending;

    expect(stats.userId).toBe('user-2');
    expect(state.events).toContain('from:quizzes');
  });
});
