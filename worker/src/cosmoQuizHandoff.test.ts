import { afterEach, describe, expect, it, vi } from 'vitest';
import { cosmoQuizIdempotencyKey, createCosmoQuizJob, cosmoQuizInstruction } from './cosmoQuizHandoff';
import { resetPlanCacheForTests } from './aiDailyCaps';

const USER = '11111111-2222-4333-8444-555555555555';
const GOLD_ROW = {
  is_premium: true,
  is_lifetime: false,
  is_founder: false,
  renewal_date: '2099-01-01T00:00:00.000Z',
  plan_id: 'gold',
  plan_name: 'Gold',
};

const attachment = { data: Buffer.from('paper bytes').toString('base64'), mimeType: 'application/pdf', name: 'paper.pdf' };

interface Recorded {
  method: string;
  url: string;
  body: string | null;
}

function makeEnv(overrides: Record<string, unknown> = {}) {
  const sent: Array<Record<string, unknown>> = [];
  const env = {
    SUPABASE_URL: 'https://project.supabase.co',
    SUPABASE_ANON_KEY: 'anon',
    SUPABASE_SERVICE_ROLE_KEY: 'service',
    EXTRACTION_JOBS: { send: async (message: Record<string, unknown>) => { sent.push(message); } },
    ...overrides,
  };
  return { env: env as never, sent };
}

/** Answers every call the handoff makes; `overrides` win per URL fragment. */
function stubFetch(options: {
  upload?: 'ok' | 'refused';
  existingJob?: Record<string, unknown> | null;
  usedToday?: number;
  usersRow?: Record<string, unknown> | null;
} = {}) {
  const calls: Recorded[] = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    const method = (init?.method || 'GET').toUpperCase();
    const body = typeof init?.body === 'string' ? init.body : null;
    calls.push({ method, url, body });

    if (url.includes('/storage/v1/object/quiz-extraction-uploads/')) {
      if (options.upload === 'refused') return new Response('denied', { status: 400 });
      return new Response('{}', { status: 200 });
    }
    if (url.includes('/rest/v1/users')) {
      const row = options.usersRow === undefined ? GOLD_ROW : options.usersRow;
      return new Response(JSON.stringify(row ? [row] : []), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (url.includes('/rest/v1/ai_performance_logs') || url.includes('/rest/v1/extraction_jobs?select=id')) {
      const used = options.usedToday ?? 0;
      return new Response('[]', { status: 200, headers: { 'Content-Type': 'application/json', 'Content-Range': `0-0/${used}` } });
    }
    if (url.includes('/rest/v1/extraction_jobs?') && method === 'GET') {
      const rows = options.existingJob ? [options.existingJob] : [];
      return new Response(JSON.stringify(rows), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
    if (url.endsWith('/rest/v1/extraction_jobs') && method === 'POST') {
      return new Response(JSON.stringify([{ id: 'job-created-1', file_storage_path: 'uploaded' }]), {
        status: 201,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (method === 'DELETE') return new Response('{}', { status: 200 });
    return new Response('{}', { status: 200 });
  });
  return calls;
}

const baseInput = {
  conversationId: 'conv-1',
  clientMessageId: 'msg-1',
  attachment,
  args: { topic: 'الإنتاج الحيواني', amount: 20, difficulty: 'متوسط', mode: 'generate' as const },
};

afterEach(() => {
  resetPlanCacheForTests();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('cosmoQuizIdempotencyKey', () => {
  it('keys one message to one job, and refuses without both ids', () => {
    expect(cosmoQuizIdempotencyKey('conv-1', 'msg-1')).toBe('cosmo-quiz:conv-1:msg-1');
    expect(cosmoQuizIdempotencyKey('', 'msg-1')).toBeNull();
    expect(cosmoQuizIdempotencyKey('conv-1', '   ')).toBeNull();
  });

  it('keeps a long pair inside the column limit without letting two of them collide', () => {
    const longA = cosmoQuizIdempotencyKey('c'.repeat(120), 'm'.repeat(120));
    const longB = cosmoQuizIdempotencyKey('c'.repeat(120), 'm'.repeat(119) + 'n');
    expect(longA).not.toBeNull();
    expect(longA!.length).toBeLessThanOrEqual(128);
    expect(longA!.length).toBeGreaterThanOrEqual(16);
    expect(longA).not.toBe(longB);
  });
});

describe('createCosmoQuizJob', () => {
  it('refuses without a file, so a topic-only request keeps the old action', async () => {
    const { env, sent } = makeEnv();
    const calls = stubFetch();
    const job = await createCosmoQuizJob(
      { env, userId: USER, authHeader: 'Bearer token' },
      { ...baseInput, attachment: null },
    );
    expect(job).toBeNull();
    expect(calls).toHaveLength(0);
    expect(sent).toHaveLength(0);
  });

  it('refuses without the ids that key the job', async () => {
    const { env } = makeEnv();
    const calls = stubFetch();
    const job = await createCosmoQuizJob(
      { env, userId: USER, authHeader: 'Bearer token' },
      { ...baseInput, clientMessageId: '' },
    );
    expect(job).toBeNull();
    expect(calls).toHaveLength(0);
  });

  it('uploads the file first and creates the job under the keyed idempotency value', async () => {
    const { env, sent } = makeEnv();
    const calls = stubFetch();
    const job = await createCosmoQuizJob({ env, userId: USER, authHeader: 'Bearer token' }, baseInput);

    expect(job).toEqual({ jobId: 'job-created-1' });
    const upload = calls.find(call => call.url.includes('/storage/v1/object/quiz-extraction-uploads/'));
    expect(upload, 'the file is uploaded before any job exists').toBeTruthy();
    expect(upload!.method).toBe('POST');
    expect(decodeURIComponent(upload!.url)).toContain(`${USER}/`);

    const create = calls.find(call => call.method === 'POST' && call.url.endsWith('/rest/v1/extraction_jobs'));
    expect(create, 'the job is created').toBeTruthy();
    const body = JSON.parse(create!.body!);
    expect(body.idempotency_key).toBe('cosmo-quiz:conv-1:msg-1');
    expect(body.extraction_mode).toBe('generate');
    expect(body.requested_question_count).toBe(20);
    expect(body.file_storage_path).toContain(`${USER}/`);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toEqual({ jobId: 'job-created-1' });
  });

  it('returns nothing when the upload is refused, and never creates a job whose file is missing', async () => {
    const { env } = makeEnv();
    const calls = stubFetch({ upload: 'refused' });
    const job = await createCosmoQuizJob({ env, userId: USER, authHeader: 'Bearer token' }, baseInput);
    expect(job).toBeNull();
    expect(calls.some(call => call.method === 'POST' && call.url.endsWith('/rest/v1/extraction_jobs'))).toBe(false);
  });

  it('returns nothing when the daily cap refuses, before spending an upload', async () => {
    const { env } = makeEnv();
    const calls = stubFetch({ usedToday: 300 });
    const job = await createCosmoQuizJob({ env, userId: USER, authHeader: 'Bearer token' }, baseInput);
    expect(job).toBeNull();
    expect(calls.some(call => call.url.includes('/storage/v1/object/'))).toBe(false);
  });

  it('answers a retry with the job that already exists, and drops the duplicate upload', async () => {
    const { env, sent } = makeEnv();
    const calls = stubFetch({ existingJob: { id: 'job-existing', file_storage_path: `${USER}/original/paper.pdf` } });
    const job = await createCosmoQuizJob({ env, userId: USER, authHeader: 'Bearer token' }, baseInput);
    expect(job).toEqual({ jobId: 'job-existing' });
    expect(calls.some(call => call.method === 'POST' && call.url.endsWith('/rest/v1/extraction_jobs'))).toBe(false);
    const deletes = calls.filter(call => call.method === 'DELETE');
    expect(deletes).toHaveLength(1);
    expect(sent[0]).toEqual({ jobId: 'job-existing' });
  });

  it('carries the person\'s topic, level and count into the job instruction', () => {
    const instruction = cosmoQuizInstruction(baseInput);
    expect(instruction).toContain('الإنتاج الحيواني');
    expect(instruction).toContain('متوسط');
    expect(instruction).toContain('20');
  });
});
