import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import { SUBQ_VISION_MODEL, XKIRO_VISION_MODEL, generateWithProviderChain, resetProviderHealth, streamProviderText } from './providerChain';
import { ProviderKeyPoolError, resetKeyHealth } from './providerKeys';
import { flushProviderHealth, resetProviderHealthCache } from './services/providerHealthClient';

const baseEnv = {
  SUPABASE_URL: 'https://test-project.supabase.co',
  SUPABASE_ANON_KEY: 'test-anon-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
};

type FetchCall = { url: string; init: RequestInit };

function stubFetch(responder: (url: string, init: RequestInit) => Response) {
  const calls: FetchCall[] = [];
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const url = String(input);
    calls.push({ url, init });
    return responder(url, init);
  }));
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
  return calls;
}

function jsonResponse(payload: unknown, status = 200, headers: Record<string, string> = {}) {
  return new Response(JSON.stringify(payload), { status, headers: { 'Content-Type': 'application/json', ...headers } });
}

function textResponse(content: string) {
  return jsonResponse({ choices: [{ message: { content } }] });
}

function sseResponse(chunks: string[]) {
  const body = chunks.map(chunk => `data: ${JSON.stringify({ choices: [{ delta: { content: chunk } }] })}\n\n`).join('') + 'data: [DONE]\n\n';
  return new Response(body, { status: 200, headers: { 'Content-Type': 'text/event-stream' } });
}

/** The key a call was made with, so a test can prove which pool slot answered without reading the value. */
function keyOf(call: FetchCall) {
  const headers = call.init.headers as Record<string, string> | undefined;
  return String(headers?.Authorization || '').replace(/^Bearer\s+/, '');
}

const TEXT_MESSAGES = [{ role: 'user', content: 'اكتب سؤالًا عن نهر النيل.' }];

/** Real keys are long; a short placeholder would be a value the scrubber rightly ignores. */
const KEY_ONE = 'xk-live-one-0123456789abcdef';
const KEY_TWO = 'xk-live-two-0123456789abcdef';

function twoKeyEnv(extra: Record<string, unknown> = {}): Env {
  return { ...baseEnv, XKIRO_API_KEY_1: KEY_ONE, XKIRO_API_KEY_2: KEY_TWO, ...extra } as unknown as Env;
}

/** A Durable Object stand-in that keeps every health report the chain sent. */
function healthNamespace() {
  const reports: Array<Record<string, unknown>> = [];
  return {
    reports,
    idFromName: (name: string) => name,
    get: () => ({
      async fetch(input: string | Request, init?: RequestInit) {
        const url = String(input);
        if (url.endsWith('/state')) return new Response(JSON.stringify({ providers: {} }), { status: 200 });
        if (url.endsWith('/report')) {
          reports.push(JSON.parse(String(init?.body || '{}')));
          return new Response('{}', { status: 200 });
        }
        return new Response('{}', { status: 404 });
      },
    }),
  };
}

beforeEach(() => {
  resetProviderHealth();
  resetKeyHealth();
  resetProviderHealthCache();
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('xKiro answers from the key pool', () => {
  it('falls through to the next key when the first is rate limited, and says which key served it', async () => {
    const calls = stubFetch((_url, init) => {
      const key = keyOf({ url: '', init });
      if (key === KEY_ONE) return jsonResponse({ error: 'rate limited' }, 429, { 'retry-after': '20' });
      return textResponse('سؤال من المفتاح الثاني');
    });

    const result = await generateWithProviderChain(twoKeyEnv(), TEXT_MESSAGES);

    expect(result.provider).toBe('xkiro');
    expect(result.keyIndex).toBe(2);
    expect(result.text).toBe('سؤال من المفتاح الثاني');
    expect(calls.map(keyOf)).toEqual([KEY_ONE, KEY_TWO]);
  });

  it('does not go back to a parked key on the next request', async () => {
    const calls = stubFetch((_url, init) => {
      const key = keyOf({ url: '', init });
      if (key === KEY_ONE) return jsonResponse({ error: 'rate limited' }, 429);
      return textResponse('جواب');
    });
    const env = twoKeyEnv();

    await generateWithProviderChain(env, TEXT_MESSAGES);
    await generateWithProviderChain(env, TEXT_MESSAGES);

    // The first key was tried once and parked; the second request starts on the second key.
    expect(calls.map(keyOf)).toEqual([KEY_ONE, KEY_TWO, KEY_TWO]);
  });

  it('answers from the named model with no key index when the deployment has one key', async () => {
    stubFetch(() => textResponse('جواب واحد'));
    const env = { ...baseEnv, XKIRO_API_KEY: 'only-key' } as unknown as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result).toEqual({ text: 'جواب واحد', provider: 'xkiro', model: SUBQ_VISION_MODEL });
  });

  it('tells the truth when every key is spent and lets the next provider answer', async () => {
    const calls = stubFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'quota exceeded' }, 429);
      if (url.includes('api.groq.com')) return textResponse('سؤال من جرو');
      throw new Error(`Unexpected provider request: ${url}`);
    });

    const result = await generateWithProviderChain(twoKeyEnv({ GROQ_API_KEY: 'groq-key' }), TEXT_MESSAGES, { preferXkiro: true });

    expect(result.provider).toBe('groq');
    expect(calls.filter(call => call.url.includes('api.xkiro.com')).map(keyOf)).toEqual([KEY_ONE, KEY_TWO]);
  });

  it('fails with one honest pool error when every key is spent and nothing else is configured', async () => {
    stubFetch(() => jsonResponse({ error: 'rate limited' }, 429));

    await expect(generateWithProviderChain(twoKeyEnv(), TEXT_MESSAGES)).rejects.toThrow(/key pool exhausted after 2 keys/);
  });

  it('fails once per model instead of once per key', async () => {
    const calls = stubFetch(() => jsonResponse({ error: 'bad request' }, 400));

    await expect(generateWithProviderChain(twoKeyEnv(), TEXT_MESSAGES)).rejects.toThrow(/failed \(400\)/);
    // A request the model itself refuses is not replayed on every key, but the fallback model gets one look.
    expect(calls).toHaveLength(2);
    const models = calls.map(call => (call.init.body ? JSON.parse(String(call.init.body)).model : ''));
    expect(models).toEqual([SUBQ_VISION_MODEL, XKIRO_VISION_MODEL]);
  });

  it('never lets a key reach a response or a health report, even when the provider echoes it', async () => {
    const health = healthNamespace();
    stubFetch(() => jsonResponse({ error: `invalid key ${KEY_ONE}` }, 401));
    let caught: unknown;
    try {
      await generateWithProviderChain(twoKeyEnv({ PROVIDER_HEALTH: health }), TEXT_MESSAGES);
    } catch (error) {
      caught = error;
    }
    await flushProviderHealth();

    expect(caught).toBeInstanceOf(Error);
    expect((caught as Error).message).not.toContain(KEY_ONE);
    // The provider's body is what the admin card and the logs would show, so that is what must be scrubbed.
    const reported = JSON.stringify(health.reports);
    expect(reported).not.toContain(KEY_ONE);
    expect(reported).toContain('[redacted]');
  });

  it('opens the lesson stream on the next key when the first refuses before any text', async () => {
    const calls = stubFetch((_url, init) => {
      const key = keyOf({ url: '', init });
      if (key === KEY_ONE) return jsonResponse({ error: 'rate limited' }, 429);
      return sseResponse(['خطوة ', 'أولى']);
    });
    const deltas: string[] = [];

    const served = await streamProviderText(twoKeyEnv(), TEXT_MESSAGES, { max_tokens: 500 }, delta => deltas.push(delta), 'xkiro');

    expect(deltas.join('')).toBe('خطوة أولى');
    expect(served).toEqual({ provider: 'xkiro', model: SUBQ_VISION_MODEL, keyIndex: 2 });
    expect(calls.map(keyOf)).toEqual([KEY_ONE, KEY_TWO]);
  });

  it('reports the pool error type so a caller can tell it from one key refusing', async () => {
    stubFetch(() => jsonResponse({ error: 'unauthorized' }, 401));
    let caught: unknown;
    try {
      await generateWithProviderChain(twoKeyEnv(), TEXT_MESSAGES);
    } catch (error) {
      caught = error;
    }
    expect(String(caught)).toContain('key pool exhausted after 2 keys');
    expect(ProviderKeyPoolError).toBeTypeOf('function');
  });
});
