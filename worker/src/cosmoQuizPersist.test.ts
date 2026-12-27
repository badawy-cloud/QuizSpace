import { afterEach, describe, expect, it, vi } from 'vitest';
import { cosmoQuizIdForJob, isCosmoQuizJob, persistCosmoQuizForJob } from './cosmoQuizPersist';
import type { ExtractionJobRow } from './types';

const USER = '11111111-2222-4333-8444-555555555555';
const JOB_ID = '9f1c2d3e-4a5b-4c6d-8e9f-0a1b2c3d4e5f';

const env = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
} as never;

function job(overrides: Partial<ExtractionJobRow> = {}): ExtractionJobRow {
  return {
    id: JOB_ID,
    user_id: USER,
    idempotency_key: 'cosmo-quiz:conv-1:msg-1',
    file_storage_path: `${USER}/x/paper.pdf`,
    file_mime_type: 'application/pdf',
    extraction_mode: 'generate',
    custom_instruction: null,
    status: 'complete',
    progress_percentage: 100,
    processed_chunks: 1,
    total_chunks: 1,
    progress_message: null,
    questions_json: [{ text: 'q1', options: ['a', 'b'], correctIndex: 0, type: 'mcq' }],
    quiz_title: 'الإنتاج الحيواني',
    quiz_description: 'من ملف «paper.pdf»',
    provider: 'cerebras',
    error_message: null,
    processing_started_at: null,
    completed_at: '2026-12-27T09:00:00.000Z',
    created_at: '2026-12-27T08:55:00.000Z',
    updated_at: '2026-12-27T09:00:00.000Z',
    source_file_name: 'paper.pdf',
    requested_question_count: 20,
    warnings: null,
    ...overrides,
  } as ExtractionJobRow;
}

interface Recorded { method: string; url: string; body: string | null }

function stub(options: { insert?: 'ok' | 'duplicate' | 'refused' } = {}) {
  const calls: Recorded[] = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    const method = (init?.method || 'GET').toUpperCase();
    const body = typeof init?.body === 'string' ? init.body : null;
    calls.push({ method, url, body });
    if (url.includes('/rest/v1/users')) {
      return new Response(JSON.stringify([{ name: 'يوسف', badge_tier: 'gold', badge_color: 'amber', name_color: 'default', is_premium: true }]), { status: 200 });
    }
    if (url.endsWith('/rest/v1/quizzes') && method === 'POST') {
      if (options.insert === 'duplicate') return new Response('{"code":"23505"}', { status: 409 });
      if (options.insert === 'refused') return new Response('boom', { status: 500 });
      return new Response(JSON.stringify([{ id: cosmoQuizIdForJob(JOB_ID) }]), { status: 201 });
    }
    if (url.includes('/rest/v1/rpc/notify_followers_about_quiz')) return new Response('{}', { status: 200 });
    if (url.includes('/rest/v1/quizzes?id=eq.')) return new Response('[]', { status: 200 });
    return new Response('{}', { status: 200 });
  });
  return calls;
}

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('the guard', () => {
  it('recognises only a job the handoff created', () => {
    expect(isCosmoQuizJob({ idempotency_key: 'cosmo-quiz:conv-1:msg-1' })).toBe(true);
    expect(isCosmoQuizJob({ idempotency_key: 'flow:run:abc' })).toBe(false);
    expect(isCosmoQuizJob({ idempotency_key: 'create-flow:deadbeef' })).toBe(false);
    expect(isCosmoQuizJob({ idempotency_key: '' })).toBe(false);
  });

  it('leaves every other job alone without a single request', async () => {
    const calls = stub();
    expect(await persistCosmoQuizForJob(env, job({ idempotency_key: 'flow:run:abc' }))).toBe('skipped');
    expect(calls).toHaveLength(0);
  });

  it('does nothing for a handoff job that finished with no questions', async () => {
    const calls = stub();
    expect(await persistCosmoQuizForJob(env, job({ questions_json: [] }))).toBe('skipped');
    expect(calls).toHaveLength(0);
  });
});

describe('the insert', () => {
  it('writes the same row the browser writes, with the job as the owner of the quiz', async () => {
    const calls = stub();
    expect(await persistCosmoQuizForJob(env, job())).toBe('inserted');

    const insert = calls.find(call => call.method === 'POST' && call.url.endsWith('/rest/v1/quizzes'));
    expect(insert).toBeTruthy();
    const row = JSON.parse(insert!.body!);
    expect(row.id).toBe(cosmoQuizIdForJob(JOB_ID));
    expect(row.creator_id).toBe(USER);
    expect(row.creator_name).toBe('يوسف');
    expect(row.creator_badge_tier).toBe('gold');
    expect(row.creator_badge_color).toBe('amber');
    expect(row.title).toBe('الإنتاج الحيواني');
    expect(row.questions).toHaveLength(1);
    expect(row.category).toBe('Cosmo AI');
    expect(row.distribution_routing).toBe('public');
    expect(row.classroom_id).toBeNull();
    expect(row.essay_grading_mode).toBe('manual');
    expect(row.time_limit).toBe(0);
  });

  it('notifies followers through the same call the browser makes', async () => {
    const calls = stub();
    await persistCosmoQuizForJob(env, job());
    const notify = calls.find(call => call.url.includes('notify_followers_about_quiz'));
    expect(notify, 'the follower notification is not skipped').toBeTruthy();
    expect(JSON.parse(notify!.body!)).toEqual({ p_quiz_id: cosmoQuizIdForJob(JOB_ID), p_quiz_title: 'الإنتاج الحيواني' });
  });

  it('treats the second run as already done, and makes no second quiz', async () => {
    const calls = stub({ insert: 'duplicate' });
    expect(await persistCosmoQuizForJob(env, job())).toBe('exists');
    // A duplicate is a finished job, not a reason to notify anyone a second time.
    expect(calls.some(call => call.url.includes('notify_followers_about_quiz'))).toBe(false);
  });

  it('reports a refused insert without throwing, so the job keeps its questions', async () => {
    stub({ insert: 'refused' });
    await expect(persistCosmoQuizForJob(env, job())).resolves.toBe('failed');
  });
});
