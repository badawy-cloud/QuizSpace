import { afterEach, describe, expect, it, vi } from 'vitest';
import { AI_DAILY_CAPS, resetPlanCacheForTests } from '../aiDailyCaps';
import { handleExtractionRoutes } from '../extractionRoutes';
import type { RouteContext } from '../routes';

/**
 * A phone signs in through Firebase, and the mobile bridge turns that token into a user id. The
 * token itself is not a Supabase JWT, so any PostgREST call that forwards it answers 401. That is
 * what "Job lookup failed: 401" was: the create flow authenticated the caller, then handed the
 * caller's Firebase token to the database. These tests hold the worker to the rule that replaced
 * it: the caller's identity comes from the verified uid, the database work uses the worker's own
 * credential, and every query names that uid so one account can only reach its own rows.
 */

const SERVICE_KEY = 'service-role-key-for-tests';
const FIREBASE_TOKEN = 'eyJhbGciOiJSUzI1NiJ9.firebase-id-token.signature';

interface RecordedCall {
  url: string;
  method: string;
  authorization: string | null;
  body: string | null;
}

function jobRow(overrides: Record<string, unknown> = {}) {
  return {
    id: '11111111-1111-4111-8111-111111111111',
    user_id: 'user-uid-1',
    idempotency_key: 'idempotency-key-0001',
    file_storage_path: 'user-uid-1/22222222-2222-4222-8222-222222222222/notes.pdf',
    file_mime_type: 'application/pdf',
    source_file_name: 'notes.pdf',
    extraction_mode: 'literal',
    custom_instruction: null,
    requested_question_count: null,
    status: 'pending',
    progress_percentage: 0,
    processed_chunks: 0,
    total_chunks: null,
    progress_message: null,
    questions_json: null,
    quiz_title: null,
    quiz_description: null,
    provider: null,
    error_message: null,
      warnings: null,
    processing_started_at: null,
    processing_lease_expires_at: null,
    completed_at: null,
    created_at: '2026-12-10T11:00:00.000Z',
    updated_at: '2026-12-10T11:00:00.000Z',
    ...overrides,
  };
}

function stubFetch(handler: (call: RecordedCall) => Response | null) {
  const calls: RecordedCall[] = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    const headers = new Headers(init?.headers || {});
    const call: RecordedCall = {
      url,
      method: (init?.method || 'GET').toUpperCase(),
      authorization: headers.get('Authorization'),
      body: typeof init?.body === 'string' ? init.body : null,
    };
    calls.push(call);
    const response = handler(call);
    if (response) return response;
    // The file-use ledger: a Free plan row, and a reservation that succeeds.
    if (url.includes('/rest/v1/users?')) {
      return new Response(JSON.stringify([{ is_premium: false, plan_id: 'free', plan_name: 'Free' }]), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (url.includes('/rest/v1/rpc/reserve_file_use')) {
      return new Response(JSON.stringify({ ok: true, code: 'reserved', used: 1, limit: 3, already: false }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (url.includes('/rest/v1/rpc/refund_file_use')) {
      return new Response('true', { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    // Content-Range answers the daily-cap exact-count reads as "nothing used today".
    return new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json', 'Content-Range': '0-0/0' } });
  });
  return calls;
}

function context(path: string, init: { method?: string; body?: unknown; userId?: string } = {}): RouteContext {
  const url = `https://worker.test${path}`;
  return {
    request: new Request(url, {
      method: init.method || 'GET',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${FIREBASE_TOKEN}` },
      body: init.body === undefined ? undefined : JSON.stringify(init.body),
    }),
    env: {
      SUPABASE_URL: 'https://project.supabase.co',
      SUPABASE_ANON_KEY: 'anon-key',
      SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
      EXTRACTION_JOBS: { send: async () => { throw new Error('queue unavailable in tests'); } },
    } as never,
    headers: {},
    userId: init.userId || 'user-uid-1',
    authHeader: `Bearer ${FIREBASE_TOKEN}`,
    startTime: Date.now(),
  } as RouteContext;
}

afterEach(() => {
  resetPlanCacheForTests();
  vi.unstubAllGlobals();
});

describe('extraction job database access', () => {
  it('creates a job with the worker credential, scoped to the verified uid, never with the caller token', async () => {
    const calls = stubFetch((call) => {
      if (call.url.includes('/rest/v1/extraction_jobs') && call.method === 'POST') {
        return new Response(JSON.stringify([jobRow()]), { status: 201, headers: { 'Content-Type': 'application/json' } });
      }
      return null;
    });

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs', {
      method: 'POST',
      body: {
        idempotencyKey: 'idempotency-key-0001',
        fileStoragePath: 'user-uid-1/22222222-2222-4222-8222-222222222222/notes.pdf',
        mimeType: 'application/pdf',
        sourceFileName: 'notes.pdf',
        extractionMode: 'literal',
      },
    }));

    expect(response?.status).toBe(202);
    const jobCalls = calls.filter(call => call.url.includes('/rest/v1/extraction_jobs'));
    expect(jobCalls.length).toBeGreaterThan(0);
    for (const call of jobCalls) {
      expect(call.authorization).toBe(`Bearer ${SERVICE_KEY}`);
      expect(call.url).not.toContain(FIREBASE_TOKEN);
      // An insert carries the uid in its body; every read and update names it in the query.
      if (call.method === 'POST') {
        expect(JSON.parse(String(call.body))).toMatchObject({ user_id: 'user-uid-1' });
      } else {
        expect(call.url).toContain('user_id=eq.user-uid-1');
      }
    }
    const insert = jobCalls.find(call => call.method === 'POST');
    expect(JSON.parse(String(insert?.body))).toMatchObject({ user_id: 'user-uid-1' });
  });

  it('reads a job only inside the caller\'s own rows', async () => {
    const calls = stubFetch(() => new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json' } }));

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs/11111111-1111-4111-8111-111111111111'));

    expect(response?.status).toBe(404);
    const read = calls.find(call => call.url.includes('/rest/v1/extraction_jobs'));
    expect(read?.authorization).toBe(`Bearer ${SERVICE_KEY}`);
    expect(read?.url).toContain('id=eq.11111111-1111-4111-8111-111111111111');
    expect(read?.url).toContain('user_id=eq.user-uid-1');
  });

  it('lists active jobs for the caller only', async () => {
    const calls = stubFetch(() => new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json' } }));

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs'));

    expect(response?.status).toBe(200);
    const read = calls.find(call => call.url.includes('/rest/v1/extraction_jobs'));
    expect(read?.authorization).toBe(`Bearer ${SERVICE_KEY}`);
    expect(read?.url).toContain('user_id=eq.user-uid-1');
  });

  it('refuses a control on a job outside the caller\'s rows', async () => {
    const calls = stubFetch(() => new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json' } }));

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs/11111111-1111-4111-8111-111111111111/cancel', { method: 'POST' }));

    expect(response?.status).toBe(404);
    for (const call of calls.filter(entry => entry.url.includes('/rest/v1/extraction_jobs'))) {
      expect(call.url).toContain('user_id=eq.user-uid-1');
      expect(call.authorization).toBe(`Bearer ${SERVICE_KEY}`);
    }
  });

  it('says storage is not configured instead of forwarding the caller token when no service credential exists', async () => {
    const calls = stubFetch(() => null);
    const ctx = context('/api/ai/extraction-jobs');
    (ctx.env as unknown as Record<string, unknown>).SUPABASE_SERVICE_ROLE_KEY = undefined;

    const response = await handleExtractionRoutes(ctx);

    expect(response?.status).toBe(503);
    expect(calls).toHaveLength(0);
  });

  it('answers 400, not a thrown 502, for a non-object JSON body', async () => {
    const calls = stubFetch(() => null);
    const ctx = context('/api/ai/extraction-jobs', { method: 'POST' });
    ctx.request = new Request('https://worker.test/api/ai/extraction-jobs', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: 'null',
    });

    const response = await handleExtractionRoutes(ctx);

    expect(response?.status).toBe(400);
    expect(calls).toHaveLength(0);
  });

  it('still refuses a guest before any database work', async () => {
    const calls = stubFetch(() => null);

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs', { userId: 'guest' }));

    expect(response?.status).toBe(401);
    expect(calls).toHaveLength(0);
  });

  it('refuses a new extraction job over the daily generation cap, before creating it', async () => {
    const calls = stubFetch((call) => {
      if (call.url.includes('/rest/v1/ai_performance_logs') || call.url.includes('created_at=gte')) {
        return new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json', 'Content-Range': `0-0/${AI_DAILY_CAPS.generation}` } });
      }
      return null;
    });

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs', {
      method: 'POST',
      body: {
        idempotencyKey: 'idempotency-key-over-cap',
        fileStoragePath: 'user-uid-1/22222222-2222-4222-8222-222222222222/notes.pdf',
        mimeType: 'application/pdf',
        extractionMode: 'literal',
      },
    }));

    expect(response?.status).toBe(429);
    expect(calls.some(call => call.url.includes('/rest/v1/extraction_jobs') && call.method === 'POST')).toBe(false);
  });

  it('still answers an idempotent re-create of an existing job when the cap is reached', async () => {
    stubFetch((call) => {
      if (call.url.includes('idempotency_key=eq.')) {
        return new Response(JSON.stringify([jobRow({ status: 'complete' })]), { status: 200, headers: { 'Content-Type': 'application/json' } });
      }
      if (call.url.includes('/rest/v1/ai_performance_logs') || call.url.includes('created_at=gte')) {
        return new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json', 'Content-Range': `0-0/${AI_DAILY_CAPS.generation}` } });
      }
      return null;
    });

    const response = await handleExtractionRoutes(context('/api/ai/extraction-jobs', {
      method: 'POST',
      body: {
        idempotencyKey: 'idempotency-key-0001',
        fileStoragePath: 'user-uid-1/22222222-2222-4222-8222-222222222222/notes.pdf',
        mimeType: 'application/pdf',
        extractionMode: 'literal',
      },
    }));

    expect(response?.status).toBe(202);
  });
});

describe('extraction retry/resume spend bounds', () => {
  const JOB_PATH = '/api/ai/extraction-jobs/11111111-1111-4111-8111-111111111111';

  function controlStub(options: { status: string; capUsed?: number; failedToday?: number }) {
    return stubFetch((call) => {
      if (call.url.includes('/rest/v1/ai_performance_logs')) {
        const total = call.url.includes('operation=eq.extraction_job')
          ? (options.failedToday ?? 0)
          : (options.capUsed ?? 0);
        return new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json', 'Content-Range': `0-0/${total}` } });
      }
      if (call.url.includes('/rest/v1/extraction_jobs?id=eq.') && call.method === 'GET') {
        return new Response(JSON.stringify([jobRow({ status: options.status })]), { status: 200, headers: { 'Content-Type': 'application/json' } });
      }
      if (call.url.includes('/rest/v1/extraction_jobs') && call.method === 'PATCH') {
        return new Response(JSON.stringify([jobRow({ status: 'pending' })]), { status: 200, headers: { 'Content-Type': 'application/json' } });
      }
      if (call.url.includes('/rest/v1/extraction_job_chunks') && call.method === 'PATCH') {
        return new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json' } });
      }
      return null;
    });
  }

  it('retry-failed over the daily generation cap is refused before any job write', async () => {
    const calls = controlStub({ status: 'error', capUsed: 100000 });
    const response = await handleExtractionRoutes(context(`${JOB_PATH}/retry-failed`, { method: 'POST' }));
    expect(response?.status).toBe(429);
    expect(calls.some(call => call.method === 'PATCH')).toBe(false);
  });

  it('retry-failed past the failed-run allowance is refused even under the cap', async () => {
    const calls = controlStub({ status: 'error', failedToday: 10 });
    const response = await handleExtractionRoutes(context(`${JOB_PATH}/retry-failed`, { method: 'POST' }));
    expect(response?.status).toBe(429);
    const body = await response?.json() as { code?: string };
    expect(body.code).toBe('extraction_retry_daily_limit');
    expect(calls.some(call => call.method === 'PATCH')).toBe(false);
  });

  it('retry-failed within bounds still requeues the job', async () => {
    controlStub({ status: 'error', failedToday: 2 });
    const response = await handleExtractionRoutes(context(`${JOB_PATH}/retry-failed`, { method: 'POST' }));
    expect(response?.status).toBe(200);
  });

  it('resume of a paused job answers to the cap but not the failed-run allowance', async () => {
    const calls = controlStub({ status: 'paused', failedToday: 99 });
    const response = await handleExtractionRoutes(context(`${JOB_PATH}/resume`, { method: 'POST' }));
    expect(response?.status).toBe(200);
    expect(calls.some(call => call.url.includes('operation=eq.extraction_job'))).toBe(false);
  });

  it('pause spends nothing and is never cap-refused', async () => {
    controlStub({ status: 'pending', capUsed: 100000 });
    const response = await handleExtractionRoutes(context(`${JOB_PATH}/pause`, { method: 'POST' }));
    expect(response?.status).toBe(200);
  });
});
