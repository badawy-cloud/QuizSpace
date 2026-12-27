import { afterEach, describe, expect, it, vi } from 'vitest';
import { AI_DAILY_CAPS, checkAiDailyCap } from './aiDailyCaps';
import { rateLimitClass } from './security/rateLimiter';

const env = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_ANON_KEY: 'anon-key',
  SUPABASE_SERVICE_ROLE_KEY: 'service-role-key-for-tests',
} as never;

/** Answers exact-count reads per table; a null count means the counter cannot be read. */
function stubCounts(counts: Record<string, number | null>) {
  const urls: string[] = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    urls.push(url);
    const table = Object.keys(counts).find(name => url.includes(`/rest/v1/${name}?`));
    const total = table ? counts[table] : 0;
    if (total === null || total === undefined) return new Response('error', { status: 500 });
    return new Response('[]', {
      status: 200,
      headers: { 'Content-Type': 'application/json', 'Content-Range': `0-0/${total}` },
    });
  });
  return urls;
}

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('checkAiDailyCap', () => {
  it('counts extraction jobs from creation, added to generation log rows, without double counting', async () => {
    // At the boundary: the cap minus one log row, plus one extraction job, is exactly the cap.
    const urls = stubCounts({ ai_performance_logs: AI_DAILY_CAPS.generation - 1, extraction_jobs: 1 });

    const verdict = await checkAiDailyCap(env, 'user-1', 'generation', { failClosed: true });

    expect(verdict.ok).toBe(false);
    expect(verdict.status).toBe(429);
    expect(verdict.code).toBe('generation_daily_limit');
    const logUrl = decodeURIComponent(urls.find(url => url.includes('ai_performance_logs')) || '');
    // The extraction_job log operation is not counted: the job row itself is the count.
    expect(logUrl).toContain('operation=in.(generation,extraction_text,extraction_text_streaming,extraction_streaming)');
    expect(urls.some(url => url.includes('/rest/v1/extraction_jobs?'))).toBe(true);
  });

  it('allows a generation request under the combined cap', async () => {
    stubCounts({ ai_performance_logs: 10, extraction_jobs: 5 });
    const verdict = await checkAiDailyCap(env, 'user-1', 'generation', { failClosed: true });
    expect(verdict).toMatchObject({ ok: true, used: 15 });
  });

  it('fails closed with a retryable 503 for expensive routes when the counter cannot be read', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    stubCounts({ ai_performance_logs: null, extraction_jobs: 0 });

    const verdict = await checkAiDailyCap(env, 'user-1', 'generation', { failClosed: true });

    expect(verdict.ok).toBe(false);
    expect(verdict.status).toBe(503);
    expect(verdict.code).toBe('generation_cap_unavailable');
  });

  it('keeps failing open for the cheap routes when the counter cannot be read', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    stubCounts({ ai_performance_logs: null });

    const verdict = await checkAiDailyCap(env, 'user-1', 'answer_review');

    expect(verdict.ok).toBe(true);
    expect(verdict.used).toBeNull();
  });

  it('caps answer_review, image generation, quiz title, classify and search on their own operations', async () => {
    for (const kind of ['answer_review', 'image_generate', 'quiz_title', 'quiz_classify', 'web_search'] as const) {
      const urls = stubCounts({ ai_performance_logs: AI_DAILY_CAPS[kind] });
      const verdict = await checkAiDailyCap(env, 'user-1', kind);
      expect(verdict.ok, kind).toBe(false);
      expect(verdict.code, kind).toBe(`${kind}_daily_limit`);
      expect(decodeURIComponent(urls[0]), kind).toContain(`operation=eq.${kind}`);
      vi.unstubAllGlobals();
    }
  });
});

describe('rateLimitClass', () => {
  it('puts image generation in the expensive class', () => {
    expect(rateLimitClass('/api/ai/image/generate')).toBe('expensive');
    expect(rateLimitClass('/api/ai/image/job')).toBe('ai');
  });
});
