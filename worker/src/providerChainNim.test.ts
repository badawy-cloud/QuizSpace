import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import {
  GEMINI_VISION_MODEL,
  MERCURY3_RETIRES_AT,
  NIM_TEXT_FALLBACK_MODEL,
  NIM_TEXT_MODEL,
  NIM_VISION_MODEL,
  generateWithProviderChain,
  mercury3Retired,
  resetProviderHealth,
} from './providerChain';
import { buildModelCatalog } from './services/aiModelCatalog';
import { PROBE_PROVIDERS } from './services/providerProbe';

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

const TEXT_MESSAGES = [{ role: 'user', content: 'استخرج الأسئلة من هذه الصفحة.' }];
const IMAGE_MESSAGES = [{
  role: 'user',
  content: [
    { type: 'text', text: 'انسخ النص في الصفحة.' },
    { type: 'image_url', image_url: { url: 'data:image/png;base64,iVBORw0KGgo=' } },
  ],
}];

beforeEach(() => { resetProviderHealth(); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe('NVIDIA NIM in the provider chain', () => {
  it('answers a text call when Groq and xKiro are both spent', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.nvidia.com')) return textResponse('سؤال من NIM');
      return jsonResponse({ error: 'rate limited' }, 429, { 'retry-after': '30' });
    });
    const env = { ...baseEnv, GROQ_API_KEY: 'groq-key', XKIRO_API_KEY: 'xkiro-key', NVIDIA_NIM_API_KEY: 'nvapi-key' } as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('nim');
    expect(result.model).toBe(NIM_TEXT_MODEL);
    expect(result.text).toBe('سؤال من NIM');
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.groq.com', 'api.xkiro.com', 'integrate.api.nvidia.com']);
    expect(bodyOf(calls[2]).model).toBe(NIM_TEXT_MODEL);
    expect(calls[2].init.headers).toMatchObject({ Authorization: 'Bearer nvapi-key' });
    // A copy job's temperature reaches the provider unchanged: the chain does not raise it.
    expect(bodyOf(calls[2]).temperature).toBeUndefined();
  });

  it('reads an image after Gemini and the free readers, NIM vision last', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('generativelanguage.googleapis.com')) return jsonResponse({ error: 'quota' }, 429);
      if (url.includes('api.nvidia.com')) return textResponse('النص المنسوخ من الصفحة');
      if (url.includes('api.cerebras.ai') || url.includes('api.groq.com')) return jsonResponse({ error: 'rate limited' }, 429);
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = {
      ...baseEnv,
      GEMINI_API_KEY: 'gemini-key',
      NVIDIA_NIM_API_KEY: 'nvapi-key',
      CEREBRAS_API_KEY: 'cerebras-key',
      GROQ_API_KEY: 'groq-key',
    } as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES);

    expect(result.provider).toBe('nim');
    expect(result.model).toBe(NIM_VISION_MODEL);
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['generativelanguage.googleapis.com', 'api.cerebras.ai', 'api.groq.com', 'integrate.api.nvidia.com']);
    expect(bodyOf(calls[3]).messages[0].content).toContainEqual({
      type: 'image_url',
      image_url: { url: 'data:image/png;base64,iVBORw0KGgo=' },
    });
  });

  it('parks a spent NIM key and answers the same request from the next one', async () => {
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.nvidia.com')) {
        const authorization = String((calls[calls.length - 1]?.init.headers as Record<string, string>)?.Authorization || '');
        return authorization === 'Bearer nvapi-key-1'
          ? jsonResponse({ error: 'rate limited' }, 429, { 'retry-after': '20' })
          : textResponse('سؤال من المفتاح الثاني');
      }
      return jsonResponse({ error: 'rate limited' }, 429);
    });
    const env = {
      ...baseEnv,
      NVIDIA_NIM_API_KEY_1: 'nvapi-key-1',
      NVIDIA_NIM_API_KEY_2: 'nvapi-key-2',
    } as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('nim');
    expect(result.text).toBe('سؤال من المفتاح الثاني');
    expect(calls).toHaveLength(2);
    expect(calls[1].init.headers).toMatchObject({ Authorization: 'Bearer nvapi-key-2' });
    expect(result.keyIndex).toBe(2);
  });

  it('is probed by the shared health check, so the admin card can show whether it is up', () => {
    expect(PROBE_PROVIDERS).toContain('nim');
  });

  it('shows up on the admin model card with the key that makes it reachable', () => {
    const withoutKey = buildModelCatalog(baseEnv).filter((entry) => entry.provider === 'nim');
    expect(withoutKey.map((entry) => entry.model).sort()).toEqual([NIM_TEXT_FALLBACK_MODEL, NIM_TEXT_MODEL, NIM_VISION_MODEL].sort());
    expect(withoutKey.every((entry) => entry.configured === false)).toBe(true);

    const withKey = buildModelCatalog({ ...baseEnv, NVIDIA_NIM_API_KEY: 'nvapi-key' } as Env).filter((entry) => entry.provider === 'nim');
    expect(withKey.every((entry) => entry.configured === true)).toBe(true);
    expect(withKey.some((entry) => entry.model === GEMINI_VISION_MODEL)).toBe(false);
  });
});

describe('mercury-3 retires on 28 December 2026', () => {
  it('knows the date it was given', () => {
    expect(MERCURY3_RETIRES_AT).toBe(Date.parse('2026-12-28T00:00:00Z'));
    expect(mercury3Retired(MERCURY3_RETIRES_AT - 1)).toBe(false);
    expect(mercury3Retired(MERCURY3_RETIRES_AT)).toBe(true);
  });

  it('lets Groq write in its place, and stops asking a retired model', async () => {
    const now = vi.spyOn(Date, 'now').mockReturnValue(MERCURY3_RETIRES_AT + 60_000);
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.groq.com')) return textResponse('سؤال من جرو');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, INCEPTION_API_KEY: 'inception-key', XKIRO_API_KEY: 'xkiro-key', GROQ_API_KEY: 'groq-key' } as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('groq');
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.groq.com']);
    now.mockRestore();
  });

  it('keeps Inception first while it is still available', async () => {
    const now = vi.spyOn(Date, 'now').mockReturnValue(MERCURY3_RETIRES_AT - 60_000);
    const calls = stubProviderFetch((url) => {
      if (url.includes('api.inceptionlabs.ai')) return textResponse('سؤال من ميركوري');
      throw new Error(`Unexpected provider request: ${url}`);
    });
    const env = { ...baseEnv, INCEPTION_API_KEY: 'inception-key', GROQ_API_KEY: 'groq-key' } as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES);

    expect(result.provider).toBe('inception');
    expect(calls.map((call) => new URL(call.url).hostname)).toEqual(['api.inceptionlabs.ai']);
    now.mockRestore();
  });
});
