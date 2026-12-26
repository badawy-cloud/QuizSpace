import { afterEach, describe, expect, it, vi } from 'vitest';
import { FEEDBACK_DAILY_CAP, checkFeedbackDailyCap, utcDayStart } from './feedbackDailyCap';

const env = { SUPABASE_URL: 'https://example.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'service-key' } as any;
const USER = 'ec7d1f35-cbd2-42cd-bebd-6a0813554822';

const stubRows = (rows: unknown[]) => {
  const spy = vi.fn(async () => new Response(JSON.stringify(rows), { status: 200 }));
  vi.stubGlobal('fetch', spy);
  return spy;
};

afterEach(() => vi.unstubAllGlobals());

describe('the daily feedback ceiling', () => {
  it('allows a member under the cap and counts today only', async () => {
    const spy = stubRows([{ id: 'a' }, { id: 'b' }, { id: 'c' }]);
    const verdict = await checkFeedbackDailyCap(env, USER, new Date('2026-12-26T10:21:00Z'));
    expect(verdict).toEqual({ ok: true, used: 3 });
    const url = String((spy.mock.calls[0] as unknown[])[0]);
    expect(url).toContain('feedback_reports');
    expect(url).toContain(`user_id=eq.${USER}`);
    expect(url).toContain('created_at=gte.2026-12-26T00%3A00%3A00.000Z');
  });

  it('refuses the member who has reached the cap', async () => {
    stubRows(Array.from({ length: FEEDBACK_DAILY_CAP }, (_, index) => ({ id: String(index) })));
    const verdict = await checkFeedbackDailyCap(env, USER, new Date('2026-12-26T10:21:00Z'));
    expect(verdict).toEqual({ ok: false, used: FEEDBACK_DAILY_CAP });
  });

  it('allows the message when the counter cannot be read, and says so', async () => {
    const logged = vi.spyOn(console, 'error').mockImplementation(() => {});
    vi.stubGlobal('fetch', vi.fn(async () => new Response('nope', { status: 500 })));
    const verdict = await checkFeedbackDailyCap(env, USER, new Date('2026-12-26T10:21:00Z'));
    expect(verdict).toEqual({ ok: true, used: null });
    expect(logged).toHaveBeenCalled();
    logged.mockRestore();
  });

  it('does not read anything without a service key', async () => {
    const spy = vi.fn();
    vi.stubGlobal('fetch', spy);
    const verdict = await checkFeedbackDailyCap({ SUPABASE_URL: 'https://example.supabase.co' } as any, USER);
    expect(verdict).toEqual({ ok: true, used: null });
    expect(spy).not.toHaveBeenCalled();
  });

  it('takes the day boundary from UTC, not from the clock it was given', () => {
    expect(utcDayStart(new Date('2026-12-26T23:59:59Z'))).toBe('2026-12-26T00:00:00.000Z');
    expect(utcDayStart(new Date('2026-12-27T00:00:01Z'))).toBe('2026-12-27T00:00:00.000Z');
  });
});
