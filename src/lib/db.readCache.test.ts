import { beforeEach, describe, expect, it, vi } from 'vitest';

// Read-path performance guards: catalogue reads are shared for 30s, polled lists
// only dedupe while in flight, and coupons are never cached (always live).

const mocks = vi.hoisted(() => ({
  rpc: vi.fn(),
  from: vi.fn(),
}));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: {
    rpc: mocks.rpc,
    from: mocks.from,
  },
}));

type QueryCall = { table: string; select?: string; limit?: number; range?: [number, number]; lt?: [string, string] };

function installQueryBuilder(rowsByTable: Record<string, any[]>) {
  const calls: QueryCall[] = [];
  mocks.from.mockImplementation((table: string) => {
    const call: QueryCall = { table };
    calls.push(call);
    const builder: any = {
      select: (columns?: string) => { call.select = columns; return builder; },
      eq: () => builder,
      or: () => builder,
      order: () => builder,
      lt: (column: string, value: string) => { call.lt = [column, value]; return builder; },
      range: (from: number, to: number) => { call.range = [from, to]; return builder; },
      limit: (n: number) => { call.limit = n; return builder; },
      upsert: () => builder,
      single: async () => ({ data: (rowsByTable[table] ?? [])[0] ?? {}, error: null }),
      maybeSingle: async () => ({ data: (rowsByTable[table] ?? [])[0] ?? null, error: null }),
      then: (resolve: (value: { data: any[]; error: null }) => void) => {
        const rows = rowsByTable[table] ?? [];
        const data = call.range ? rows.slice(call.range[0], call.range[1] + 1) : rows;
        resolve({ data, error: null });
      },
    };
    return builder;
  });
  return calls;
}

async function loadDb() {
  vi.resetModules();
  return import('./db');
}

describe('db read dedupe and short catalogue cache', () => {
  beforeEach(() => {
    mocks.rpc.mockReset();
    mocks.from.mockReset();
  });

  it('shares one reward-store read across concurrent and repeat callers', async () => {
    const calls = installQueryBuilder({ reward_store_items: [{ id: 'frame-1' }] });
    const db = await loadDb();

    const [a, b] = await Promise.all([db.getRewardStoreItems(), db.getRewardStoreItems()]);
    const c = await db.getRewardStoreItems();

    expect(a).toEqual([{ id: 'frame-1' }]);
    expect(b).toEqual(a);
    expect(c).toEqual(a);
    expect(calls).toHaveLength(1);
    expect(calls[0].select).not.toContain('*');
    expect(calls[0].range).toEqual([0, 249]);
  });

  it('refetches the reward store after an admin visibility change', async () => {
    const calls = installQueryBuilder({ reward_store_items: [{ id: 'frame-1' }] });
    mocks.rpc.mockResolvedValue({ data: { success: true }, error: null });
    const db = await loadDb();

    await db.getRewardStoreItems();
    await db.adminSetRewardFrameVisibility('frame-1', false);
    await db.getRewardStoreItems();

    expect(calls.filter((call) => call.table === 'reward_store_items')).toHaveLength(2);
  });

  it('shares one subscription-plans read and refetches after an admin save', async () => {
    const calls = installQueryBuilder({
      subscription_plans: [{ id: 'gold', name: 'Gold', price: 100, duration_months: 1, features: [] }],
    });
    const db = await loadDb();

    await db.getSubscriptionPlans();
    await db.getSubscriptionPlans();
    expect(calls.filter((call) => call.table === 'subscription_plans')).toHaveLength(1);

    await db.saveAdminSubscriptionPlan({
      id: 'gold', name: 'Gold', price: 120, durationMonths: 1, features: [],
      badgeStyle: 'pro', badgeColor: '#000', priorityLevel: 1,
    } as any);
    await db.getSubscriptionPlans();

    // One cached read + the upsert + one fresh read.
    expect(calls.filter((call) => call.table === 'subscription_plans')).toHaveLength(3);
  });

  it('dedupes overlapping community polls but reads fresh on the next poll', async () => {
    const calls = installQueryBuilder({ community_posts: [{ id: 'post-1', text: 'hi' }] });
    const db = await loadDb();

    await Promise.all([db.getCommunityPosts(), db.getCommunityPosts()]);
    await db.getCommunityPosts();

    expect(calls).toHaveLength(2);
    expect(calls[0].select).not.toContain('*');
    expect(calls[0].limit).toBe(100);
  });

  it('dedupes direct messages per user, not across users', async () => {
    const calls = installQueryBuilder({ direct_messages: [{ id: 'msg-1' }] });
    const db = await loadDb();

    await Promise.all([
      db.getDirectMessages('user-1'),
      db.getDirectMessages('user-1'),
      db.getDirectMessages('user-2'),
    ]);

    expect(calls).toHaveLength(2);
    expect(calls[0].range).toEqual([0, 499]);
  });

  it('reads a catalogue whole, page by page, past the old cap', async () => {
    const items = Array.from({ length: 251 }, (_, i) => ({ id: `frame-${i}` }));
    const calls = installQueryBuilder({ reward_store_items: items });
    const db = await loadDb();

    const all = await db.getRewardStoreItems();

    expect(all).toHaveLength(251);
    expect(calls.map((call) => call.range)).toEqual([[0, 249], [250, 499]]);
  });

  it('pages the community feed by cursor, older than the last loaded post', async () => {
    const calls = installQueryBuilder({ community_posts: [{ id: 'post-1', text: 'hi', created_at: '2026-12-01T00:00:00Z' }] });
    const db = await loadDb();

    await db.getCommunityPosts('2026-12-01T00:00:00Z');

    expect(calls[0].lt).toEqual(['created_at', '2026-12-01T00:00:00Z']);
    expect(calls[0].limit).toBe(100);
  });

  it('maps direct messages to the camelCase the inbox reads', async () => {
    installQueryBuilder({
      direct_messages: [{
        id: 'msg-1', sender_id: 'user-2', sender_name: 'Two',
        receiver_id: 'user-1', receiver_name: 'One', text: 'سلام',
        is_read: false, created_at: '2026-12-01T00:00:00Z',
      }],
    });
    const db = await loadDb();

    const [message] = await db.getDirectMessages('user-1');

    expect(message.senderId).toBe('user-2');
    expect(message.receiverId).toBe('user-1');
    expect(message.isRead).toBe(false);
    expect(message.createdAt).toBe('2026-12-01T00:00:00Z');
  });

  it('never caches coupons: every read goes back to Supabase', async () => {
    const calls = installQueryBuilder({ coupon_codes: [{ id: 'c1', code: 'SAVE10' }] });
    const db = await loadDb();

    await db.getCoupons();
    await db.getCoupons();

    expect(calls.filter((call) => call.table === 'coupon_codes')).toHaveLength(2);
  });
});
