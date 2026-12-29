import { describe, expect, it, vi, afterEach } from 'vitest';
import type { Env } from './platform';
import { generateWithProviderChain, NIM_TEXT_MODEL, resetProviderHealth } from './providerChain';
import { applyOutcome, initialState, nextAlarmAt, providersToProbe, type ProviderHealthMap } from './providerHealth';
import { resetProviderHealthCache } from './services/providerHealthClient';

const baseEnv = {
  SUPABASE_URL: 'https://test-project.supabase.co',
  SUPABASE_ANON_KEY: 'test-anon-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
} as unknown as Env;

/** A stand-in for the health Durable Object that reports a fixed map and records what the chain reports back. */
function fakeHealth(providers: Record<string, any>) {
  const reported: Array<{ provider: string; ok: boolean }> = [];
  const stub = {
    fetch: vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
      const url = String(input);
      if (url.endsWith('/state')) return new Response(JSON.stringify({ providers }), { status: 200 });
      if (init.body) {
        const body = JSON.parse(String(init.body));
        reported.push({ provider: body.provider, ok: Boolean(body.ok) });
      }
      return new Response('ok', { status: 200 });
    }),
  };
  return { namespace: { idFromName: () => 'providers', get: () => stub } as any, reported };
}

const TEXT = [{ role: 'user', content: 'استخرج الأسئلة.' }];
const IMAGE = [{ role: 'user', content: [{ type: 'text', text: 'انسخ النص.' }, { type: 'image_url', image_url: { url: 'data:image/png;base64,AA' } }] }];

afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); resetProviderHealth(); resetProviderHealthCache(); });

describe('a capability that is down does not take the provider with it', () => {
  it('still writes through NIM when its vision half is parked', async () => {
    resetProviderHealth();
    resetProviderHealthCache();
    const health = fakeHealth({
      nim: { provider: 'nim', status: 'up', consecutiveFailures: 0 },
      'nim:vision': { provider: 'nim:vision', status: 'parked', consecutiveFailures: 4 },
    });
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes('api.nvidia.com')) return new Response(JSON.stringify({ choices: [{ message: { content: 'سؤال من NIM' } }] }), { status: 200 });
      throw new Error(`unexpected ${url}`);
    }));
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const env = { ...baseEnv, NVIDIA_NIM_API_KEY: 'nvapi-key', PROVIDER_HEALTH: health.namespace } as unknown as Env;

    const result = await generateWithProviderChain(env, TEXT);

    expect(result.provider).toBe('nim');
    expect(result.model).toBe(NIM_TEXT_MODEL);
    expect(health.reported.some(entry => entry.provider === 'nim:text' && entry.ok)).toBe(true);
  });

  it('skips the vision half itself while it is parked, without asking it again', async () => {
    resetProviderHealth();
    resetProviderHealthCache();
    const health = fakeHealth({
      nim: { provider: 'nim', status: 'up', consecutiveFailures: 0 },
      'nim:vision': { provider: 'nim:vision', status: 'parked', consecutiveFailures: 4 },
    });
    const calls: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      calls.push(url);
      if (url.includes('api.groq.com')) return new Response(JSON.stringify({ choices: [{ message: { content: 'نص من جرو' } }] }), { status: 200 });
      return new Response(JSON.stringify({ error: 'x' }), { status: 429 });
    }));
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const env = { ...baseEnv, NVIDIA_NIM_API_KEY: 'nvapi-key', GROQ_API_KEY: 'groq-key', PROVIDER_HEALTH: health.namespace } as unknown as Env;

    const result = await generateWithProviderChain(env, IMAGE);

    expect(result.provider).toBe('groq');
    expect(calls.some(url => url.includes('api.nvidia.com'))).toBe(false);
  });

  it('keeps a vision failure in the vision slice and never reports it as the provider', async () => {
    resetProviderHealth();
    resetProviderHealthCache();
    const health = fakeHealth({ nim: { provider: 'nim', status: 'up', consecutiveFailures: 0 } });
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes('api.nvidia.com')) return new Response(JSON.stringify({ error: { message: 'content safety screening is temporarily unavailable' } }), { status: 503 });
      if (url.includes('api.cerebras.ai')) return new Response(JSON.stringify({ error: 'x' }), { status: 429 });
      return new Response(JSON.stringify({ error: 'x' }), { status: 429 });
    }));
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const env = { ...baseEnv, NVIDIA_NIM_API_KEY: 'nvapi-key', CEREBRAS_API_KEY: 'cerebras-key', PROVIDER_HEALTH: health.namespace } as unknown as Env;

    await expect(generateWithProviderChain(env, IMAGE)).rejects.toThrow();

    const failed = health.reported.filter(entry => !entry.ok);
    expect(failed.map(entry => entry.provider)).toContain('nim:vision');
    expect(failed.map(entry => entry.provider)).not.toContain('nim');
  });
});

describe('capability slices in the shared health map', () => {
  it('are never probed', () => {
    const map: ProviderHealthMap = {
      ...initialState({} as Env, 1_000),
      'nim:vision': applyOutcome(undefined, { ok: false, error: { status: 503, message: 'screening down' } }, 1_000),
    };
    expect(providersToProbe(map, 10_000_000, true)).not.toContain('nim:vision');
  });

  it('never schedule an alarm of their own', () => {
    const map: ProviderHealthMap = {
      'nim:vision': applyOutcome(undefined, { ok: false, error: { status: 503, message: 'screening down' } }, 1_000),
    };
    expect(nextAlarmAt(map, 1_000)).toBeNull();
  });
});
