import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import {
  GROQ_TEXT_MODEL,
  CEREBRAS_VISION_MODEL,
  GROQ_VISION_MODEL, GROQ_VISION_MAX_TOKENS,
  ZAI_TEXT_MODEL,
  ZAI_VISION_MODEL,
  WORKERS_AI_TEXT_MODEL,
  generateWithProviderChain,
  providerHealth,
  resetProviderHealth,
  mercury3Retired,
  streamProviderText,
} from './providerChain';

const baseEnv = {
  SUPABASE_URL: 'https://test-project.supabase.co',
  SUPABASE_ANON_KEY: 'test-anon-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
} as unknown as Env;

type FetchCall = { url: string; init: RequestInit };

function stubProviderFetch(responder: (url: string) => Response) {
  const calls: FetchCall[] = [];
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const url = String(input);
    calls.push({ url, init });
    return responder(url);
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

function bodyOf(call: FetchCall) {
  return JSON.parse(String(call.init.body));
}

const TEXT_MESSAGES = [{ role: 'user', content: 'اكتب سؤالًا عن نهر النيل.' }];
const IMAGE_MESSAGES = [{
  role: 'user',
  content: [
    { type: 'text', text: 'انسخ النص في الصفحة.' },
    { type: 'image_url', image_url: { url: 'data:image/png;base64,iVBORw0KGgo=' } },
  ],
}];

beforeEach(() => { resetProviderHealth(); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe('free provider fallbacks behind the paid chain', () => {
  it('moves to Groq when the primary text provider answers 429', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'rate limited' }, 429, { 'retry-after': '30' });
      if (url.includes('api.groq.com')) return textResponse('سؤال من جرو');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', GROQ_API_KEY: 'groq-key' } as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('groq');
    expect(result.model).toBe(GROQ_TEXT_MODEL);
    expect(result.text).toBe('سؤال من جرو');
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.xkiro.com', 'api.groq.com']);
    expect(bodyOf(calls[1]).model).toBe(GROQ_TEXT_MODEL);
    expect(calls[1].init.headers).toMatchObject({ Authorization: 'Bearer groq-key' });
  });

  it('skips a provider that just answered 429 on the next request', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'rate limited' }, 429, { 'retry-after': '30' });
      if (url.includes('api.groq.com')) return textResponse('سؤال من جرو');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', GROQ_API_KEY: 'groq-key' } as Env;

    await generateWithProviderChain(env, TEXT_MESSAGES);
    expect(providerHealth().xkiro).toBeGreaterThan(Date.now());

    const second = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(second.provider).toBe('groq');
    // The cooled-down provider is not called again: one call to Groq, none to xKiro.
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.xkiro.com', 'api.groq.com', 'api.groq.com']);
  });

  it('reads an image through the free vision chain when the primary reader is spent', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'rate limited' }, 429);
      if (url.includes('api.z.ai')) return textResponse('النص المنسوخ من الصفحة');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', ZAI_API_KEY: 'zai-key' } as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES);

    expect(result.provider).toBe('zai');
    expect(result.model).toBe(ZAI_VISION_MODEL);
    const sent = bodyOf(calls[1]);
    expect(sent.model).toBe(ZAI_VISION_MODEL);
    expect(sent.messages[0].content).toContainEqual({
      type: 'image_url',
      image_url: { url: 'data:image/png;base64,iVBORw0KGgo=' },
    });
  });

  it('reads an image through Cerebras when xKiro is down, ahead of Groq', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'upstream down' }, 521);
      if (url.includes('api.cerebras.ai')) return textResponse('مدار نيون');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', CEREBRAS_API_KEY: 'cerebras-key', GROQ_API_KEY: 'groq-key' } as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES);

    expect(result.provider).toBe('cerebras');
    expect(result.model).toBe(CEREBRAS_VISION_MODEL);
    // A provider fault is not the key's: xKiro's fallback model is asked before the chain leaves the provider.
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.xkiro.com', 'api.xkiro.com', 'api.cerebras.ai']);
    expect(bodyOf(calls[2]).model).toBe(CEREBRAS_VISION_MODEL);
  });

  it('falls through Cerebras when the account has no credit, and parks it', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'upstream down' }, 521);
      if (url.includes('api.cerebras.ai')) return jsonResponse({ error: { message: 'Payment required' } }, 402);
      if (url.includes('api.groq.com')) return textResponse('النص المنسوخ');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', CEREBRAS_API_KEY: 'cerebras-key', GROQ_API_KEY: 'groq-key' } as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES);

    expect(result.provider).toBe('groq');
    expect(providerHealth().cerebras).toBeGreaterThan(Date.now());
  });

  it('asks Groq for a vision budget that fits its free-tier output limit', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'rate limited' }, 429);
      if (url.includes('api.groq.com')) return textResponse('النص المنسوخ');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', GROQ_API_KEY: 'groq-key' } as Env;

    await generateWithProviderChain(env, IMAGE_MESSAGES, { max_tokens: 8_000 });

    const groqCall = calls.find((call) => call.url.includes('api.groq.com'));
    expect(bodyOf(groqCall!).max_completion_tokens).toBe(GROQ_VISION_MAX_TOKENS);
  });

  it('uses Groq for images too, so a spent xKiro quota does not stop page reading', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'rate limited' }, 429);
      if (url.includes('api.groq.com')) return textResponse('النص المنسوخ');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', GROQ_API_KEY: 'groq-key' } as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES);

    expect(result.provider).toBe('groq');
    expect(result.model).toBe(GROQ_VISION_MODEL);
    expect(calls).toHaveLength(2);
  });

  it('asks Groq before Workers AI for an image, so a student photo is not read by the weakest model first', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.xkiro.com')) return jsonResponse({ error: 'rate limited' }, 429);
      if (url.includes('api.groq.com')) return textResponse('النص المنسوخ');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const run = vi.fn(async () => ({ response: 'نص من وركرز' }));
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', GROQ_API_KEY: 'groq-key', AI: { run } } as unknown as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES);

    expect(result.provider).toBe('groq');
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.xkiro.com', 'api.groq.com']);
    expect(run).not.toHaveBeenCalled();
  });

  it('cools a provider down for longer when it rejects its key, and still answers from the next one', async () => {
    stubProviderFetch((url) => {
      if (url.includes('api.groq.com')) return jsonResponse({ error: 'invalid api key' }, 401);
      if (url.includes('api.z.ai')) return textResponse('سؤال من GLM');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, GROQ_API_KEY: 'bad-key', ZAI_API_KEY: 'zai-key' } as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('zai');
    expect(result.model).toBe(ZAI_TEXT_MODEL);
    expect(providerHealth().groq - Date.now()).toBeGreaterThan(5 * 60_000);
  });

  it('answers from Workers AI when no keyed provider is configured at all', async () => {
    const run = vi.fn(async () => ({ response: 'سؤال من وركرز' }));
    const env = { ...baseEnv, AI: { run } } as unknown as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('workers-ai-text');
    expect(result.model).toBe(WORKERS_AI_TEXT_MODEL);
    expect(result.text).toBe('سؤال من وركرز');
    expect(run).toHaveBeenCalledTimes(1);
  });

  it('streams a lesson from a free provider when the paid ones are spent', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.groq.com')) {
        return new Response('data: {"choices":[{"delta":{"content":"خطوة"}}]}\n\ndata: [DONE]\n\n', { status: 200 });
      }
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, GROQ_API_KEY: 'groq-key' } as Env;
    const deltas: string[] = [];

    const served = await streamProviderText(env, TEXT_MESSAGES, { max_tokens: 2_000 }, (delta) => deltas.push(delta), 'groq');

    expect(deltas.join('')).toBe('خطوة');
    expect(served).toEqual({ provider: 'groq', model: GROQ_TEXT_MODEL });
    expect(bodyOf(calls[0]).stream).toBe(true);
  });

  it('reports every provider that failed when the whole chain is out', async () => {
    stubProviderFetch((url) => jsonResponse({ error: 'rate limited' }, 429));
    const env = { ...baseEnv, XKIRO_API_KEY: 'xkiro-key', INCEPTION_API_KEY: 'inception-key' } as Env;

    // Inception is asked first for text while mercury-3 is available, so it is named first in the failure;
    // from 28 December 2026 Groq leads the chain and is named first instead.
    await expect(generateWithProviderChain(env, TEXT_MESSAGES)).rejects.toThrow(mercury3Retired() ? /groq[\s\S]*xkiro/ : /inception[\s\S]*xkiro/);
  });
});
