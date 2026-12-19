import { afterEach, describe, expect, it, vi } from 'vitest';
import { checkAiHealthAndAlert, evaluateAiHealth } from './aiHealthAlert';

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
