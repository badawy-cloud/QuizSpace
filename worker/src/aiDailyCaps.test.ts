import { afterEach, describe, expect, it, vi } from 'vitest';
import { AI_DAILY_CAPS, checkAiDailyCap, dailyCapFor, planTierFromProfile, resetPlanCacheForTests } from './aiDailyCaps';
import { rateLimitClass } from './security/rateLimiter';

const env = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_ANON_KEY: 'anon-key',
  SUPABASE_SERVICE_ROLE_KEY: 'service-role-key-for-tests',
} as never;

/** A paid Gold row, so a test that does not care about the plan is judged at Gold's ceiling. */
const GOLD_ROW = { is_premium: true, is_lifetime: false, is_founder: false, renewal_date: '2099-01-01T00:00:00.000Z', plan_id: 'gold', plan_name: 'Gold' };

/**
 * Answers the exact-count reads per table, and the users row the plan is resolved from. A null count
 * means the counter cannot be read; a null plan means the plan row cannot be read.
 */
function stubCounts(
  counts: Record<string, number | null>,
  plan: Record<string, unknown> | null = GOLD_ROW,
) {
  const urls: string[] = [];
  vi.stubGlobal('fetch', async (input: RequestInfo | URL) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
    urls.push(url);
    if (url.includes('/rest/v1/users?')) {
      if (plan === null) return new Response('error', { status: 500 });
      return new Response(JSON.stringify([plan]), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }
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
  resetPlanCacheForTests();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('checkAiDailyCap', () => {
  it('counts extraction jobs from creation, added to generation log rows, without double counting', async () => {
    // At the boundary: the cap minus one log row, plus one extraction job, is exactly the cap.
    const urls = stubCounts({ ai_performance_logs: dailyCapFor('generation', 'gold') - 1, extraction_jobs: 1 });

    const verdict = await checkAiDailyCap(env, 'user-1', 'generation', { failClosed: true });

    expect(verdict.ok).toBe(false);
    expect(verdict.status).toBe(429);
    expect(verdict.code).toBe('generation_daily_limit');
    const logUrl = decodeURIComponent(urls.find(url => url.includes('ai_performance_logs')) || '');
    // The extraction_job log operation is not counted: the job row itself is the count.
    expect(logUrl).toContain('operation=in.(generation,generate_questions,extraction_text,extraction_text_streaming,extraction_streaming)');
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

  it('fails closed for every kind when the counter cannot be read, with no deduction', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    for (const kind of ['answer_review', 'web_search', 'explain', 'essay_grade', 'quiz_title', 'quiz_classify', 'image_generate'] as const) {
      resetPlanCacheForTests();
      stubCounts({ ai_performance_logs: null });
      // No failClosed flag passed: an unreadable counter is never unlimited.
      const verdict = await checkAiDailyCap(env, 'user-1', kind);
      expect(verdict.ok, kind).toBe(false);
      expect(verdict.status, kind).toBe(503);
      expect(verdict.code, kind).toBe(`${kind}_cap_unavailable`);
      expect(verdict.message, kind).toContain('مفيش حاجة اتخصمت');
      vi.unstubAllGlobals();
    }
  });

  it('judges images at the Free ceiling (5) when the plan cannot be read', async () => {
    expect(dailyCapFor('image_generate', null)).toBe(5);
    expect(dailyCapFor('image_generate', 'free')).toBe(5);
    expect(dailyCapFor('image_generate', 'diamond')).toBe(40);
    stubCounts({ ai_performance_logs: 5 }, null);
    const verdict = await checkAiDailyCap(env, 'user-image-unreadable', 'image_generate', { failClosed: true });
    expect(verdict.ok).toBe(false);
    expect(verdict.cap).toBe(5);
    expect(verdict.plan).toBeNull();
    expect(verdict.code).toBe('image_generate_daily_limit');
  });

  it('caps answer_review, image generation, quiz title, classify and search on their own operations', async () => {
    for (const kind of ['answer_review', 'image_generate', 'quiz_title', 'quiz_classify', 'web_search'] as const) {
      const urls = stubCounts({ ai_performance_logs: dailyCapFor(kind, 'gold') });
      const verdict = await checkAiDailyCap(env, 'user-1', kind);
      expect(verdict.ok, kind).toBe(false);
      expect(verdict.code, kind).toBe(`${kind}_daily_limit`);
      expect(decodeURIComponent(urls[0]), kind).toContain(`operation=eq.${kind}`);
      vi.unstubAllGlobals();
    }
  });
});

const PLAN_ROWS = {
  free: { is_premium: false, is_lifetime: false, is_founder: false, renewal_date: null, plan_id: null, plan_name: null },
  silver: { is_premium: true, is_lifetime: false, is_founder: false, renewal_date: '2099-01-01T00:00:00.000Z', plan_id: 'silver', plan_name: 'Silver' },
  gold: GOLD_ROW,
  diamond: { is_premium: true, is_lifetime: true, is_founder: false, renewal_date: null, plan_id: 'diamond', plan_name: 'Diamond' },
} as const;

describe('per-plan ceilings', () => {
  it('gives every plan its own generation ceiling, and refuses exactly at it', async () => {
    const expected = { free: 10, silver: 50, gold: 600, diamond: 1200 } as const;
    for (const [tier, cap] of Object.entries(expected) as Array<[keyof typeof expected, number]>) {
      resetPlanCacheForTests();
      stubCounts({ ai_performance_logs: cap - 1, extraction_jobs: 0 }, PLAN_ROWS[tier]);
      const under = await checkAiDailyCap(env, `user-${tier}`, 'generation', { failClosed: true });
      expect(under.ok, tier).toBe(true);
      expect(under.cap, tier).toBe(cap);
      expect(under.plan, tier).toBe(tier);

      resetPlanCacheForTests();
      stubCounts({ ai_performance_logs: cap, extraction_jobs: 0 }, PLAN_ROWS[tier]);
      const at = await checkAiDailyCap(env, `user-${tier}`, 'generation', { failClosed: true });
      expect(at.ok, tier).toBe(false);
      expect(at.code, tier).toBe('generation_daily_limit');
    }
  });

  it('never demotes a paying member when the plan row cannot be read', async () => {
    stubCounts({ ai_performance_logs: 99, extraction_jobs: 0 }, null);
    const generation = await checkAiDailyCap(env, 'user-unreadable', 'generation', { failClosed: true });
    // 100, the flat number he approved - not Free's 10.
    expect(generation.ok).toBe(true);
    expect(generation.cap).toBe(100);
    expect(generation.plan).toBeNull();

    resetPlanCacheForTests();
    stubCounts({ ai_performance_logs: 150, extraction_jobs: 0 }, null);
    const review = await checkAiDailyCap(env, 'user-unreadable', 'answer_review');
    // answer_review allowed 200 before plans existed, so an unreadable plan must not cut it to 100.
    expect(review.ok).toBe(true);
    expect(review.cap).toBe(200);
  });

  it('keeps the flat kinds flat on every plan, and never reads the plan for them', async () => {
    for (const kind of ['quiz_title', 'quiz_classify'] as const) {
      resetPlanCacheForTests();
      const urls = stubCounts({ ai_performance_logs: 0 }, PLAN_ROWS.diamond);
      const verdict = await checkAiDailyCap(env, 'user-flat', kind);
      expect(verdict.cap, kind).toBe(AI_DAILY_CAPS[kind]);
      expect(urls.some(url => url.includes('/rest/v1/users?')), kind).toBe(false);
    }
  });

  it('image generation has its own counter by plan (owner 2026-12-28)', async () => {
    stubCounts({ ai_performance_logs: 0 }, PLAN_ROWS.diamond);
    const verdict = await checkAiDailyCap(env, 'user-image-diamond', 'image_generate');
    expect(verdict.cap).toBe(40);
  });

  it('names the ceiling, the unit and what is left today in the refusal', async () => {
    stubCounts({ ai_performance_logs: 600, extraction_jobs: 0 }, PLAN_ROWS.gold);
    const verdict = await checkAiDailyCap(env, 'user-gold', 'generation', { failClosed: true });
    expect(verdict.ok).toBe(false);
    expect(verdict.message).toContain('600');
    expect(verdict.message).toContain('استخدمت 600');
    expect(verdict.message).toContain('وفاضلك 0');
    expect(verdict.message).toContain('طلب');
    expect(verdict.message).not.toContain('40');
  });

  it('reads the plan once per user inside the cache window', async () => {
    const urls = stubCounts({ ai_performance_logs: 0, extraction_jobs: 0 }, PLAN_ROWS.gold);
    await checkAiDailyCap(env, 'user-cached', 'generation', { failClosed: true });
    await checkAiDailyCap(env, 'user-cached', 'generation', { failClosed: true });
    await checkAiDailyCap(env, 'user-cached', 'explain');
    expect(urls.filter(url => url.includes('/rest/v1/users?')).length).toBe(1);
  });

  it('resolves the tier from the profile row, with a live trial counting as Gold', () => {
    const future = Date.parse('2026-12-27T00:00:00.000Z');
    expect(planTierFromProfile(PLAN_ROWS.free as never, future)).toBe('free');
    expect(planTierFromProfile(PLAN_ROWS.silver as never, future)).toBe('silver');
    expect(planTierFromProfile(PLAN_ROWS.gold as never, future)).toBe('gold');
    expect(planTierFromProfile(PLAN_ROWS.diamond as never, future)).toBe('diamond');
    expect(planTierFromProfile({ is_premium: true, is_lifetime: true, plan_id: 'trial-14', plan_name: 'Free Trial' } as never, future)).toBe('gold');
    // A lapsed subscription is Free, whatever the plan id still says.
    expect(planTierFromProfile({ is_premium: true, is_lifetime: false, renewal_date: '2020-01-01T00:00:00.000Z', plan_id: 'diamond' } as never, future)).toBe('free');
    // An effective paid membership with an unrecognised plan name is judged
    // at the lowest paid tier, never demoted to Free's ceiling.
    expect(planTierFromProfile({ is_premium: true, is_lifetime: true, plan_id: 'platinum', plan_name: 'Platinum' } as never, future)).toBe('silver');
  });
});

describe('rateLimitClass', () => {
  it('puts image generation in the expensive class', () => {
    expect(rateLimitClass('/api/ai/image/generate')).toBe('expensive');
    expect(rateLimitClass('/api/ai/image/job')).toBe('ai');
  });
});
