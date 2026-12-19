import { afterEach, describe, expect, it, vi } from 'vitest';
import { renderBars, renderEmail, sendNewQuizEmails, summarizeWeek } from './notificationEmails';

const env: any = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k', RESEND_API_KEY: 'r' };
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status });

function mockFetch(emailAlerts: boolean | null) {
  const sent: string[] = [];
  vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
    if (url.includes('api.resend.com')) { sent.push(JSON.parse(String(init?.body)).to[0]); return json({ id: '1' }); }
    if (url.includes('/quizzes?')) return json([{ id: 'q1', title: 'اختبار <b>', creator_id: 'u1' }]);
    if (url.includes('/users?')) return json([{ uid: 'u1', email: 'a@b.c' }]);
    if (url.includes('user_notification_preferences')) return json(emailAlerts === null ? [] : [{ user_id: 'u1', email_alerts: emailAlerts }]);
    if (url.includes('notification_email_log')) return json({}, 201);
    return json([]);
  }));
  return sent;
}

afterEach(() => vi.unstubAllGlobals());

describe('notification emails', () => {
  it('sends to the creator when email alerts are on or unset', async () => {
    const sent = mockFetch(null);
    expect(await sendNewQuizEmails(env)).toBe(1);
    expect(sent).toEqual(['a@b.c']);
  });
  it('does not send when the user opted out', async () => {
    const sent = mockFetch(false);
    expect(await sendNewQuizEmails(env)).toBe(0);
    expect(sent).toEqual([]);
  });
  it('escapes titles and keeps the orange button', () => {
    const html = renderEmail({ icon: 'x', title: '<t>', body: 'b', buttonText: 'go', buttonUrl: 'https://x' });
    expect(html).toContain('&lt;t&gt;');
    expect(html).toContain('background:#EE8361;color:#14100c');
    expect(html).toContain('dir="rtl"');
  });
});

describe('weekly report helpers', () => {
  const now = Date.parse('2026-12-04T12:00:00Z');
  it('summarises solved count, average and daily bars', () => {
    const s = summarizeWeek([
      { quiz_id: 'a', score: 8, total_questions: 10, created_at: '2026-12-04T10:00:00Z' },
      { quiz_id: 'b', score: 5, total_questions: 10, created_at: '2026-12-02T10:00:00Z' },
    ], now);
    expect(s.solved).toBe(2);
    expect(s.avg).toBe(65);
    expect(s.days).toHaveLength(7);
    expect(s.days[6].count).toBe(1);
    expect(s.lastQuizId).toBe('a');
  });
  it('handles an empty week and renders a table chart', () => {
    const s = summarizeWeek([], now);
    expect(s.avg).toBeNull();
    expect(renderBars(s.days)).toContain('<table');
  });
});

import { renderOfferEmail } from './offerEmails';
describe('offer email', () => {
  it('escapes content, includes unsubscribe and an orange offer button', () => {
    const { html, subject } = renderOfferEmail({ id: 'i', slug: 'black-friday', title_ar: 'عرض <خاص>', title_en: null, body_ar: 'خصم\nكبير <b>', image_url: null, coupon_id: 'c', status: 'published' }, 'https://w/unsubscribe?u=1&t=2', 50);
    expect(subject).toBe('عرض <خاص>');
    expect(html).toContain('&lt;خاص&gt;');
    expect(html).toContain('خصم 50%');
    expect(html).toContain('#/offer/black-friday');
    expect(html).toContain('unsubscribe?u=1&amp;t=2');
    expect(html).toContain('background:#EE8361;color:#14100c');
  });
});
