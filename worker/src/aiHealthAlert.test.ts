import { afterEach, describe, expect, it, vi } from 'vitest';
import { MEMBERSHIP_SWEEP_ALERT_TITLE, checkAiHealthAndAlert, evaluateAiHealth, expireLapsedSubscriptions } from './aiHealthAlert';

const rows = (ok: number, bad: number, message = 'boom') => [
  ...Array.from({ length: ok }, () => ({ operation: 'generation', status: 'success' })),
  ...Array.from({ length: bad }, () => ({ operation: 'lesson-generate', status: 'error', error_message: message })),
];

describe('evaluateAiHealth', () => {
  it('alerts at 50% errors with enough traffic and names the worst operation', () => {
    expect(evaluateAiHealth(rows(5, 5))).toMatchObject({ alert: true, errors: 5, topOperation: 'lesson-generate' });
  });
  it('stays quiet with little traffic or a low error rate', () => {
    expect(evaluateAiHealth(rows(1, 4)).alert).toBe(false);
    expect(evaluateAiHealth(rows(18, 2)).alert).toBe(false);
  });
  it('does not alert on per-attempt chain rows, which are the chain explaining itself', () => {
    const attempts = Array.from({ length: 20 }, () => ({ operation: 'ai_model_attempt', status: 'error', error_message: 'HTTP 429: quota exceeded' }));
    expect(evaluateAiHealth(attempts).alert).toBe(false);
    expect(evaluateAiHealth([...attempts, ...rows(4, 6)]).alert).toBe(true);
  });

  it('ignores errors caused by a bad uploaded file', () => {
    expect(evaluateAiHealth(rows(5, 10, 'Failed to parse PDF document: No PDF header found')).alert).toBe(false);
  });
});

describe('checkAiHealthAndAlert', () => {
  afterEach(() => vi.unstubAllGlobals());
  const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as any;
  const json = (v: unknown) => new Response(JSON.stringify(v), { status: 200 });

  it('does nothing without the service key', async () => {
    expect(await checkAiHealthAndAlert({ SUPABASE_URL: 'https://x.supabase.co' } as any)).toBe('skipped');
  });
  it('notifies admins once and respects the cooldown', async () => {
    const posts: any[] = [];
    let cooldown: unknown[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init?: any) => {
      if (init?.method === 'POST') { posts.push(JSON.parse(init.body)); return new Response(null, { status: 201 }); }
      if (url.includes('ai_performance_logs')) return json(rows(4, 8));
      if (url.includes('type=eq.admin_alert')) return json(cooldown);
      return json([{ uid: 'admin-1' }]);
    }));
    expect(await checkAiHealthAndAlert(env)).toBe('alerted');
    expect(posts[0]).toHaveLength(1);
    expect(posts[0][0]).toMatchObject({ user_id: 'admin-1', type: 'admin_alert', link: '/#/admin' });
    cooldown = [{ id: 'n1' }];
    expect(await checkAiHealthAndAlert(env)).toBe('cooldown');
    expect(posts).toHaveLength(1);
  });
});

describe('expireLapsedSubscriptions', () => {
  afterEach(() => vi.unstubAllGlobals());
  const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as any;
  const json = (v: unknown) => new Response(JSON.stringify(v), { status: 200 });

  it('records a heartbeat row when the sweep runs', async () => {
    const writes: Array<{ url: string; body: any }> = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init?: any) => {
      if (url.includes('rpc/expire_lapsed_subscriptions')) return json(4);
      if (init?.method === 'POST') { writes.push({ url, body: JSON.parse(init.body) }); return new Response(null, { status: 201 }); }
      return json([]);
    }));
    expect(await expireLapsedSubscriptions(env)).toBe('ok');
    expect(writes).toHaveLength(1);
    expect(writes[0].url).toContain('membership_sweep_runs');
    expect(writes[0].body).toMatchObject({ expired: 4, ok: true });
  });

  it('records the failure and tells the admins, once per cooldown', async () => {
    const notifications: any[] = [];
    let cooldown: unknown[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init?: any) => {
      if (url.includes('rpc/expire_lapsed_subscriptions')) return new Response('boom', { status: 500 });
      if (init?.method === 'POST') {
        const body = JSON.parse(init.body);
        if (url.includes('membership_sweep_runs')) return new Response(null, { status: 201 });
        notifications.push(...body);
        return new Response(null, { status: 201 });
      }
      if (url.includes('type=eq.admin_alert')) return json(cooldown);
      return json([{ uid: 'admin-1' }]);
    }));
    expect(await expireLapsedSubscriptions(env)).toBe('failed');
    expect(notifications[0]).toMatchObject({ user_id: 'admin-1', type: 'admin_alert', title: MEMBERSHIP_SWEEP_ALERT_TITLE });
    cooldown = [{ id: 'n1' }];
    expect(await expireLapsedSubscriptions(env)).toBe('failed');
    expect(notifications).toHaveLength(1);
  });

  it('does nothing without the service key', async () => {
    expect(await expireLapsedSubscriptions({ SUPABASE_URL: 'https://x.supabase.co' } as any)).toBe('skipped');
  });
});
