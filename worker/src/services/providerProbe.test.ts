import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../platform';
import { GROQ_TEXT_MODEL, SUBQ_VISION_MODEL, WORKERS_AI_TEXT_MODEL, ZAI_VISION_MODEL } from '../providerChain';
import { probeProvider, providerHasCredentials } from './providerProbe';

afterEach(() => vi.unstubAllGlobals());

const env = {
  XKIRO_API_KEY: 'xk',
  GROQ_API_KEY: 'gk',
  ZAI_API_KEY: 'zk',
  AI: { run: vi.fn(async () => ({ response: '' })) },
} as unknown as Env;

describe('probeProvider', () => {
  it('asks Groq with one token of output and the model the chain really uses', async () => {
    const calls: Array<{ url: string; body: any }> = [];
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
      calls.push({ url: String(input), body: JSON.parse(String(init.body || '{}')) });
      return new Response(JSON.stringify({ choices: [{ message: { content: '' } }] }), { status: 200 });
    }));
    const result = await probeProvider(env, 'groq');
    expect(result.ok).toBe(true);
    expect(calls[0].url).toContain('api.groq.com');
    expect(calls[0].body).toMatchObject({ model: GROQ_TEXT_MODEL, max_completion_tokens: 1 });
    expect(calls[0].body.messages[0].content).toBe('ping');
  });

  it('asks the named xKiro model with the reasoning level that model accepts', async () => {
    const calls: Array<{ body: any }> = [];
    vi.stubGlobal('fetch', vi.fn(async (_input: RequestInfo | URL, init: RequestInit = {}) => {
      calls.push({ body: JSON.parse(String(init.body || '{}')) });
      return new Response('{}', { status: 200 });
    }));
    await probeProvider(env, 'xkiro');
    // Savant 400s on reasoning_effort "none", so the probe asks for its lowest level instead of switching it off.
    expect(calls[0].body).toMatchObject({ model: SUBQ_VISION_MODEL, max_tokens: 1, reasoning_effort: 'low', include_reasoning: false });
  });

  it('asks Z.AI with the vision model the image chain reaches first', async () => {
    const calls: Array<{ url: string; body: any }> = [];
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
      calls.push({ url: String(input), body: JSON.parse(String(init.body || '{}')) });
      return new Response('{}', { status: 200 });
    }));
    const result = await probeProvider(env, 'zai');
    expect(result.ok).toBe(true);
    expect(calls[0].url).toContain('api.z.ai');
    expect(calls[0].body).toMatchObject({ model: ZAI_VISION_MODEL, max_tokens: 1 });
  });

  it('brings back the status, the provider text and retry-after when the provider refuses', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(
      JSON.stringify({ error: { message: "You've reached today's free-model token quota.", code: 'free_token_quota_exceeded' } }),
      { status: 429, headers: { 'retry-after': '120' } },
    )));
    const result = await probeProvider(env, 'xkiro');
    expect(result.ok).toBe(false);
    expect(result.status).toBe(429);
    expect(result.message).toContain('free-model token quota');
    expect(result.retryAfterMs).toBe(120_000);
  });

  it('reports a timeout as a timeout instead of throwing', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => {
      const error = new Error('This operation was aborted');
      error.name = 'AbortError';
      throw error;
    }));
    const result = await probeProvider(env, 'groq');
    expect(result.ok).toBe(false);
    expect(result.status).toBeNull();
    expect(result.message).toContain('timed out');
  });

  it('probes Workers AI through the binding with one token', async () => {
    const run = vi.fn(async () => ({ response: '' }));
    const result = await probeProvider({ AI: { run } } as unknown as Env, 'workers-ai-text');
    expect(result.ok).toBe(true);
    expect(run).toHaveBeenCalledWith(WORKERS_AI_TEXT_MODEL, expect.objectContaining({ max_tokens: 1 }));
  });

  it('says no key rather than pretending to probe', async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal('fetch', fetchMock);
    const result = await probeProvider({} as Env, 'groq');
    expect(result).toMatchObject({ ok: false, status: null, message: 'no key' });
    expect(fetchMock).not.toHaveBeenCalled();
    expect(providerHasCredentials({} as Env, 'groq')).toBe(false);
  });
});
