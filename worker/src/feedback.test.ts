import { afterEach, describe, expect, it, vi } from 'vitest';
import { handleFeedbackRoutes } from './routes/feedbackRoute';
import { FEEDBACK_INBOX, renderFeedbackEmail, validateFeedback } from './feedback';

const env = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_ANON_KEY: 'anon-key',
  SUPABASE_SERVICE_ROLE_KEY: 'service-role-key-for-tests',
  RESEND_API_KEY: 'resend-key-for-tests',
  ALLOWED_ORIGIN: 'https://www.quiz-space.live',
} as never;

type Call = { url: string; body: any };

function stubFetch(status = 200) {
  const calls: Call[] = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    // The daily ceiling reads today's rows before it decides; it is a count, not a delivery, so it is
    // answered here and kept out of `calls` - every assertion below is about what was delivered.
    if (url.includes('feedback_reports?select=id')) return new Response('[]', { status: 200 });
    calls.push({ url, body: init?.body ? JSON.parse(String(init.body)) : null });
    return new Response('', { status });
  });
  return calls;
}

let counter = 0;
function send(body: unknown, options: { userId?: string; method?: string; ip?: string } = {}) {
  counter += 1;
  return handleFeedbackRoutes({
    request: new Request('https://worker.example/api/feedback', {
      method: options.method ?? 'POST',
      headers: { 'content-type': 'application/json', 'cf-connecting-ip': options.ip ?? `10.0.0.${counter}` },
      body: (options.method ?? 'POST') === 'POST' ? JSON.stringify(body) : undefined,
    }),
    env,
    headers: {},
    userId: options.userId ?? `00000000-0000-4000-8000-${String(counter).padStart(12, '0')}`,
    authHeader: '',
    startTime: Date.now(),
  });
}

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('feedback route', () => {
  it('ignores requests that are not the feedback endpoint', async () => {
    const response = await handleFeedbackRoutes({
      request: new Request('https://worker.example/api/ai/generate', { method: 'POST' }),
      env,
      headers: {},
      userId: 'user-1',
      authHeader: '',
      startTime: Date.now(),
    });
    expect(response).toBeNull();
  });

  it('refuses a guest: feedback is from members', async () => {
    const response = await send({ message: 'something broke' }, { userId: 'guest' });
    expect(response?.status).toBe(401);
  });

  it('refuses an empty message', async () => {
    const calls = stubFetch();
    const response = await send({ message: '  ' });
    expect(response?.status).toBe(400);
    expect(await response!.json()).toMatchObject({ code: 'empty' });
    expect(calls).toHaveLength(0);
  });

  it('refuses a malformed reply address', async () => {
    const calls = stubFetch();
    const response = await send({ message: 'the export button does nothing', email: 'not-an-email' });
    expect(response?.status).toBe(400);
    expect(await response!.json()).toMatchObject({ code: 'email' });
    expect(calls).toHaveLength(0);
  });

  it('answers a filled honeypot like a success and delivers nothing', async () => {
    const calls = stubFetch();
    const response = await send({ message: 'buy my course', company: 'spam corp' });
    expect(response?.status).toBe(200);
    expect(await response!.json()).toEqual({ ok: true });
    expect(calls).toHaveLength(0);
  });

  it('stores the row and mails the owner, with the reply address and the page', async () => {
    const calls = stubFetch();
    const response = await send(
      {
        kind: 'bug',
        message: 'لما أدوس تصدير الـ PDF مفيش حاجة بتحصل',
        email: 'member@example.com',
        url: 'https://www.quiz-space.live/#/create',
        title: 'Quiz Space',
        viewport: '390×844',
        userAgent: 'Mozilla/5.0',
        sentAt: '2026-12-26T08:00:00.000Z',
      },
      { userId: '11111111-1111-4111-8111-111111111111' },
    );

    expect(response?.status).toBe(200);
    expect(await response!.json()).toEqual({ ok: true, stored: true, mailed: true });

    const store = calls.find(call => call.url.includes('/rest/v1/feedback_reports'));
    expect(store?.body).toMatchObject({
      user_id: '11111111-1111-4111-8111-111111111111',
      kind: 'bug',
      message: 'لما أدوس تصدير الـ PDF مفيش حاجة بتحصل',
      email: 'member@example.com',
      page_url: 'https://www.quiz-space.live/#/create',
      sent_at: '2026-12-26T08:00:00.000Z',
    });

    const mail = calls.find(call => call.url.includes('api.resend.com'));
    expect(mail?.body.to).toEqual([FEEDBACK_INBOX]);
    expect(mail?.body.reply_to).toBe('member@example.com');
    expect(String(mail?.body.subject)).toContain('مشكلة');
  });

  it('still delivers by email when the table is missing', async () => {
    vi.stubGlobal('fetch', async (input: RequestInfo | URL) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
      return new Response('', { status: url.includes('api.resend.com') ? 200 : 404 });
    });
    const response = await send({ message: 'الخط في السبورة صغير أوي' });
    expect(response?.status).toBe(200);
    expect(await response!.json()).toEqual({ ok: true, stored: false, mailed: true });
  });

  it('reports a failure the member can retry when neither path lands', async () => {
    vi.stubGlobal('fetch', async () => new Response('', { status: 500 }));
    const response = await send({ message: 'الخط في السبورة صغير أوي' });
    expect(response?.status).toBe(502);
  });
});

describe('feedback payload', () => {
  it('drops a non-http page url and keeps a valid one', () => {
    const bad = validateFeedback({ message: 'hello there', url: 'javascript:alert(1)' });
    const good = validateFeedback({ message: 'hello there', url: 'https://www.quiz-space.live/#/whiteboard' });
    expect(bad.ok && bad.value.pageUrl).toBe('');
    expect(good.ok && good.value.pageUrl).toBe('https://www.quiz-space.live/#/whiteboard');
  });

  it('escapes what the member typed before it goes into the email', () => {
    const checked = validateFeedback({ message: '<script>alert(1)</script> & "quotes"' });
    expect(checked.ok).toBe(true);
    const { html } = renderFeedbackEmail(checked.ok ? checked.value : (null as never), 'user-1');
    expect(html).not.toContain('<script>');
    expect(html).toContain('&lt;script&gt;');
  });

  it('keeps the phone app\'s kinds instead of filing every one as a note', () => {
    const kindOf = (kind: string) => {
      const checked = validateFeedback({ message: 'hello there', kind });
      return checked.ok ? checked.value.kind : 'invalid';
    };
    expect(kindOf('problem')).toBe('bug');
    expect(kindOf('suggestion')).toBe('idea');
    expect(kindOf('note')).toBe('other');
    expect(kindOf('bug')).toBe('bug');
    expect(kindOf('anything-else')).toBe('other');
  });

  it('keeps the page the phone app sends, and still prefers the web\'s own fields', () => {
    const fromApp = validateFeedback({
      message: 'hello there',
      pageUrl: 'https://www.quiz-space.live/#/cosmo',
      pageTitle: 'Cosmo',
    });
    expect(fromApp.ok && fromApp.value.pageUrl).toBe('https://www.quiz-space.live/#/cosmo');
    expect(fromApp.ok && fromApp.value.pageTitle).toBe('Cosmo');
    const fromWeb = validateFeedback({
      message: 'hello there',
      url: 'https://www.quiz-space.live/#/store',
      title: 'Store',
      pageUrl: 'https://www.quiz-space.live/#/cosmo',
      pageTitle: 'Cosmo',
    });
    expect(fromWeb.ok && fromWeb.value.pageUrl).toBe('https://www.quiz-space.live/#/store');
    expect(fromWeb.ok && fromWeb.value.pageTitle).toBe('Store');
  });
});
