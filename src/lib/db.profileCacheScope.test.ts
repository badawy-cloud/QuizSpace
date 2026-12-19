import { beforeEach, describe, expect, it, vi } from 'vitest';

/**
 * One profile save must not evict every other profile's cache.
 *
 * saveUserProfile opens with clearProfileStatsCache(), which drops the cached read for every user
 * id, not just the one being saved. On the profile screen the app reads one profile and saves
 * another (or the same one twice) during the same boot, so a save landing between two reads turns
 * one cached read into a second full bundle: enhanced profile, membership, badge, quizzes,
 * completions and follows again. These tests pin the scope: the saved user is invalidated, nobody
 * else is.
 */

const mocks = vi.hoisted(() => ({ from: vi.fn(), rpc: vi.fn(), getSession: vi.fn() }));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: { from: mocks.from, rpc: mocks.rpc, auth: { getSession: mocks.getSession } },
}));

import { clearProfileStatsCache, getUserProfileStats, saveUserProfile } from './db';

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

const bundlesFor = (userId: string) =>
  mocks.rpc.mock.calls.filter(
    ([name, args]) => name === 'get_enhanced_public_profile' && (args as { p_user_id?: string })?.p_user_id === userId,
  ).length;

beforeEach(() => {
  mocks.from.mockReset();
  mocks.rpc.mockReset();
  mocks.getSession.mockReset();
  mocks.from.mockImplementation(() => builderFor());
  mocks.getSession.mockResolvedValue({ data: { session: null } });
  mocks.rpc.mockImplementation((name: string, args: { p_user_id?: string }) => {
    if (name === 'get_enhanced_public_profile') {
      return Promise.resolve({ data: { uid: args?.p_user_id, name: 'Player', xp: 10 }, error: null });
    }
    return Promise.resolve({ data: null, error: null });
  });
  clearProfileStatsCache();
});

describe('profile stats cache scope', () => {
  it('keeps another user cached when one profile is saved', async () => {
    await getUserProfileStats('user-b');
    expect(bundlesFor('user-b')).toBe(1);

    await saveUserProfile('user-a', 'A');

    await getUserProfileStats('user-b');
    expect(bundlesFor('user-b')).toBe(1);
  });

  it('still invalidates the profile that was saved', async () => {
    await getUserProfileStats('user-a');
    expect(bundlesFor('user-a')).toBe(1);

    await saveUserProfile('user-a', 'A');

    await getUserProfileStats('user-a');
    expect(bundlesFor('user-a')).toBe(2);
  });
});
