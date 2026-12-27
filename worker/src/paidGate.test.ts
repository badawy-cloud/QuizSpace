import { afterEach, describe, expect, it, vi } from 'vitest';
import { PLAN_REQUIRED_TEXT, PLAN_UNVERIFIED_TEXT, requirePaidAssistant } from './paidGate';

const env = {
  SUPABASE_URL: 'https://x.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
} as any;
const headers = { 'Content-Type': 'application/json' };
const nowSeconds = Date.now();

function paidProfile() {
  return {
    is_premium: true,
    is_lifetime: false,
    is_founder: false,
    renewal_date: new Date(nowSeconds + 30 * 24 * 60 * 60 * 1000).toISOString(),
    plan_id: 'gold',
    plan_name: 'Gold',
  };
}

function stubRead(result: 'paid' | 'free' | 'unreadable') {
  const calls: string[] = [];
  vi.stubGlobal('fetch', vi.fn(async (url: string, init?: RequestInit) => {
    const target = String(url);
    calls.push(`${init?.method || 'GET'} ${target}`);
    if (target.includes('/rest/v1/users')) {
      if (result === 'unreadable') throw new Error('network down');
      const row = result === 'paid' ? paidProfile() : { ...paidProfile(), is_premium: false, plan_id: 'free', plan_name: 'Free' };
      return new Response(JSON.stringify([row]), { status: 200 });
    }
    if (target.includes('/functions/v1/mobile-firebase-session-v2')) {
      return new Response(JSON.stringify({}), { status: 401 });
    }
    if (target.includes('/rest/v1/ai_performance_logs')) {
      return new Response('{}', { status: 201 });
    }
    return new Response('{}', { status: 200 });
  }));
  return calls;
}

function chatRequest() {
  return new Request('https://worker.test/api/ai/chat', {
    method: 'POST',
    headers: { Authorization: 'Bearer a-real-token' },
  });
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('the paid boundary on the assistant endpoints', () => {
  it('lets a paid member through and never writes a refusal', async () => {
    const calls = stubRead('paid');
    expect(await requirePaidAssistant(chatRequest(), env, headers, 'user-1')).toBeNull();
    expect(calls.some(call => call.includes('ai_performance_logs'))).toBe(false);
  });

  it('refuses a Free account with plan_required, and says it is a paid feature', async () => {
    const calls = stubRead('free');
    const refusal = await requirePaidAssistant(chatRequest(), env, headers, 'user-1');
    expect(refusal).not.toBeNull();
    expect(refusal!.status).toBe(403);
    const body = await refusal!.json() as { code: string; error: string };
    expect(body.code).toBe('plan_required');
    expect(body.error).toBe(PLAN_REQUIRED_TEXT);
    expect(calls.some(call => call.includes('ai_plan_required_refused') || call.includes('ai_performance_logs'))).toBe(true);
  });

  it('refuses an unreadable plan with plan_unverified and a 503, so a paying customer is told to retry, not to pay', async () => {
    stubRead('unreadable');
    const refusal = await requirePaidAssistant(chatRequest(), env, headers, 'user-1');
    expect(refusal).not.toBeNull();
    expect(refusal!.status).toBe(503);
    const body = await refusal!.json() as { code: string; error: string };
    expect(body.code).toBe('plan_unverified');
    expect(body.error).toBe(PLAN_UNVERIFIED_TEXT);
    expect(body.error).not.toBe(PLAN_REQUIRED_TEXT);
  });

  it('leaves a free endpoint alone and does not even read the plan', async () => {
    const calls = stubRead('free');
    const freeRequest = new Request('https://worker.test/api/ai/generate', { method: 'POST' });
    expect(await requirePaidAssistant(freeRequest, env, headers, 'user-1')).toBeNull();
    expect(calls).toHaveLength(0);
  });

  it('refuses a Free account creating an extraction job, and never reaches the daily cap', async () => {
    const calls = stubRead('free');
    const create = new Request('https://worker.test/api/ai/extraction-jobs', {
      method: 'POST',
      headers: { Authorization: 'Bearer a-real-token' },
    });
    const refusal = await requirePaidAssistant(create, env, headers, 'user-1');
    expect(refusal).not.toBeNull();
    expect(refusal!.status).toBe(403);
    const body = await refusal!.json() as { code: string; error: string };
    expect(body.code).toBe('plan_required');
    expect(body.error).toBe(PLAN_REQUIRED_TEXT);
    // The refusal is decided here, before the route runs: no count read and no job row, so nothing
    // is spent and nothing is created. Only the refusal itself is logged, and that is a POST.
    expect(calls.some(call => call.startsWith('GET') && call.includes('ai_performance_logs'))).toBe(false);
    expect(calls.some(call => call.includes('/rest/v1/extraction_jobs'))).toBe(false);
  });

  it('keeps the rest of the extraction path open, so a lapsed member keeps and can cancel their work', async () => {
    for (const [method, path] of [
      ['GET', '/api/ai/extraction-jobs'],
      ['GET', '/api/ai/extraction-jobs/2dc32955-f65a-4ffb-8980-ea8c69e3888b'],
      ['POST', '/api/ai/extraction-jobs/2dc32955-f65a-4ffb-8980-ea8c69e3888b/cancel'],
      ['POST', '/api/ai/extraction-jobs/2dc32955-f65a-4ffb-8980-ea8c69e3888b/resume'],
    ] as const) {
      const calls = stubRead('free');
      const request = new Request(`https://worker.test${path}`, { method, headers: { Authorization: 'Bearer a-real-token' } });
      expect(await requirePaidAssistant(request, env, headers, 'user-1'), `${method} ${path} must stay open`).toBeNull();
      expect(calls, `${method} ${path} must not even read the plan`).toHaveLength(0);
      vi.unstubAllGlobals();
    }
  });

  it('lets a paid member create an extraction job, and refuses an unreadable plan with a retry not a paywall', async () => {
    stubRead('paid');
    const create = new Request('https://worker.test/api/ai/extraction-jobs', { method: 'POST', headers: { Authorization: 'Bearer a-real-token' } });
    expect(await requirePaidAssistant(create, env, headers, 'user-1')).toBeNull();

    vi.unstubAllGlobals();
    stubRead('unreadable');
    const refusal = await requirePaidAssistant(create, env, headers, 'user-1');
    expect(refusal).not.toBeNull();
    expect(refusal!.status).toBe(503);
    expect((await refusal!.json() as { code: string }).code).toBe('plan_unverified');
  });

  it('covers every assistant endpoint, not just chat', async () => {
    for (const path of ['/api/ai/chat/stream', '/api/ai/cosmo-file', '/api/ai/cosmo-file-status', '/api/ai/cosmo-ocr', '/api/ai/search', '/api/ai/groq', '/api/ai/explain', '/api/ai/generate-from-transcription', '/api/ai/lesson-generate', '/api/ai/lesson-generate/stream', '/api/ai/lesson-followup', '/api/ai/lesson-plan', '/api/ai/lesson-step-repair', '/api/ai/lesson-tts']) {
      stubRead('free');
      const request = new Request(`https://worker.test${path}`, { method: 'POST', headers: { Authorization: 'Bearer a-real-token' } });
      const refusal = await requirePaidAssistant(request, env, headers, 'user-1');
      expect(refusal, `${path} must be gated`).not.toBeNull();
      expect(refusal!.status, `${path} must refuse a Free account`).toBe(403);
      vi.unstubAllGlobals();
    }
  });
});
