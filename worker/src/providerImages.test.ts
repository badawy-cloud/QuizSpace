import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import { readImageJob, submitImageJob, SENSENOVA_IMAGE_MODEL } from './providerImages';
import { resetKeyHealth } from './providerKeys';

const baseEnv = {
  SUPABASE_URL: 'https://test-project.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
  XKIRO_API_KEY_1: 'xk-live-one-0123456789abcdef',
  XKIRO_API_KEY_2: 'xk-live-two-0123456789abcdef',
};

type Call = { url: string; method: string; key: string; body: any };

function stubFetch(responder: (call: Call) => Response) {
  const calls: Call[] = [];
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const headers = (init.headers || {}) as Record<string, string>;
    const call = {
      url: String(input),
      method: String(init.method || 'GET'),
      key: String(headers.Authorization || '').replace(/^Bearer\s+/, ''),
      body: init.body ? JSON.parse(String(init.body)) : null,
    };
    calls.push(call);
    return responder(call);
  }));
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
  return calls;
}

const json = (payload: unknown, status = 200) => new Response(JSON.stringify(payload), { status, headers: { 'Content-Type': 'application/json' } });

beforeEach(() => { resetKeyHealth(); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe('submitting an image job', () => {
  it('returns the job id at once and names the key that submitted it', async () => {
    const calls = stubFetch(() => json({ id: 'job-1', status: 'processing', model: SENSENOVA_IMAGE_MODEL }, 202));

    const job = await submitImageJob(baseEnv as unknown as Env, 'a red apple on a white table');

    expect(job).toMatchObject({ jobId: 'job-1', status: 'processing', provider: 'xkiro', model: SENSENOVA_IMAGE_MODEL, keyIndex: 1 });
    expect(calls).toHaveLength(1);
    expect(calls[0].method).toBe('POST');
    expect(calls[0].body).toMatchObject({ model: SENSENOVA_IMAGE_MODEL, n: 1 });
    expect(calls[0].body.prompt).toBe('a red apple on a white table');
  });

  it('parks a spent key and submits with the next one', async () => {
    const calls = stubFetch((call) => (call.key === baseEnv.XKIRO_API_KEY_1
      ? json({ error: { message: 'rate limited' } }, 429)
      : json({ id: 'job-2', status: 'processing' }, 202)));

    const job = await submitImageJob(baseEnv as unknown as Env, 'a lighthouse');

    expect(job.keyIndex).toBe(2);
    expect(calls.map(call => call.key)).toEqual([baseEnv.XKIRO_API_KEY_1, baseEnv.XKIRO_API_KEY_2]);
  });

  it('refuses an empty or oversized prompt without calling the provider', async () => {
    const calls = stubFetch(() => json({ id: 'never' }, 202));
    await expect(submitImageJob(baseEnv as unknown as Env, '   ')).rejects.toThrow(/prompt is required/i);
    await expect(submitImageJob(baseEnv as unknown as Env, 'x'.repeat(2_001))).rejects.toThrow(/longer than/i);
    expect(calls).toHaveLength(0);
  });

  it('says the pool is spent instead of inventing a job', async () => {
    stubFetch(() => json({ error: { message: 'quota exceeded' } }, 429));
    await expect(submitImageJob(baseEnv as unknown as Env, 'a lighthouse')).rejects.toThrow(/key pool exhausted after 2 keys/);
  });

  it('never puts a key in the error it throws', async () => {
    stubFetch(() => json({ error: { message: `bad key ${baseEnv.XKIRO_API_KEY_1}` } }, 401));
    let caught: unknown;
    try { await submitImageJob(baseEnv as unknown as Env, 'a lighthouse'); } catch (error) { caught = error; }
    expect(String((caught as Error).message)).not.toContain(baseEnv.XKIRO_API_KEY_1);
  });
});

describe('reading an image job', () => {
  it('polls with the key that submitted it, even when that key is parked', async () => {
    const calls = stubFetch(() => json({ id: 'job-3', status: 'processing' }));

    const status = await readImageJob(baseEnv as unknown as Env, 'job-3', 2);

    expect(status).toMatchObject({ status: 'processing', keyIndex: 2 });
    expect(calls[0].url).toContain('/v1/images/generations/job-3');
    expect(calls[0].key).toBe(baseEnv.XKIRO_API_KEY_2);
  });

  it('returns the CDN url when the job succeeded', async () => {
    stubFetch(() => json({ id: 'job-4', status: 'succeeded', data: [{ url: 'https://cdn.xkiro.com/images/one.png' }] }));
    const status = await readImageJob(baseEnv as unknown as Env, 'job-4', 1);
    expect(status).toMatchObject({ status: 'succeeded', url: 'https://cdn.xkiro.com/images/one.png' });
  });

  it('carries the provider reason when the job failed or was blocked', async () => {
    stubFetch(() => json({ id: 'job-5', status: 'blocked', error: { message: 'prompt refused on content grounds' } }));
    const status = await readImageJob(baseEnv as unknown as Env, 'job-5', 1);
    expect(status.status).toBe('blocked');
    expect(status.error).toContain('refused');
    expect(status.url).toBeUndefined();
  });

  it('refuses to guess an account when the submitting key is gone', async () => {
    const calls = stubFetch(() => json({ id: 'job-6', status: 'succeeded' }));
    await expect(readImageJob(baseEnv as unknown as Env, 'job-6', 7)).rejects.toThrow(/no longer configured/);
    expect(calls).toHaveLength(0);
  });
});
