import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import { generateWithProviderChain, resetProviderHealth } from './providerChain';
import { flushProviderHealth, resetProviderHealthCache } from './services/providerHealthClient';

type Report = { provider: string; ok: boolean; error?: { status?: number | null; message?: string } };

function healthNamespace(providers: Record<string, { status: string }>) {
  const reports: Report[] = [];
  return {
    reports,
    idFromName: (name: string) => name,
    get: () => ({
      async fetch(input: string | Request, init?: RequestInit) {
        const url = String(input);
        if (url.endsWith('/state')) return new Response(JSON.stringify({ providers }), { status: 200 });
        if (url.endsWith('/report')) {
          reports.push(JSON.parse(String(init?.body || '{}')));
          return new Response(JSON.stringify({ ok: true }), { status: 200 });
        }
        return new Response('{}', { status: 404 });
      },
    }),
  };
}

const image = [{ role: 'user', content: [{ type: 'text', text: 'read this' }, { type: 'image_url', image_url: { url: 'data:image/png;base64,AAAA' } }] }];

function envWith(health: ReturnType<typeof healthNamespace>): Env {
  return {
    SUPABASE_URL: 'https://test-project.supabase.co',
    SUPABASE_ANON_KEY: 'anon',
    ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
    XKIRO_API_KEY: 'xk',
    GROQ_API_KEY: 'gk',
    PROVIDER_HEALTH: health as any,
  } as unknown as Env;
}

function stubProviders(served: string[]) {
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
    const url = String(input);
    served.push(url);
    if (url.includes('api.xkiro.com') || url.includes('api.groq.com')) {
      return new Response(JSON.stringify({ choices: [{ message: { content: 'Cairo' } }] }), { status: 200 });
    }
    return new Response('{}', { status: 200 });
  }));
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
}

beforeEach(() => {
  resetProviderHealth();
  resetProviderHealthCache();
});

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('the chain honours shared provider health', () => {
  it('skips a parked provider without calling it and lets the next one answer', async () => {
    const health = healthNamespace({ xkiro: { status: 'parked' }, groq: { status: 'up' } });
    const served: string[] = [];
    stubProviders(served);

    const result = await generateWithProviderChain(envWith(health), image, {});
    expect(result.provider).toBe('groq');
    expect(served.some(url => url.includes('api.xkiro.com'))).toBe(false);
    expect(served.some(url => url.includes('api.groq.com'))).toBe(true);
  });

  it('keeps the normal order when nothing is parked', async () => {
    const health = healthNamespace({ xkiro: { status: 'up' }, groq: { status: 'up' } });
    const served: string[] = [];
    stubProviders(served);

    const result = await generateWithProviderChain(envWith(health), image, {});
    expect(result.provider).toBe('xkiro');
  });

  it('still tries a parked provider when every provider is parked, rather than failing the student', async () => {
    const health = healthNamespace({ xkiro: { status: 'parked' }, groq: { status: 'parked' } });
    const served: string[] = [];
    stubProviders(served);

    const result = await generateWithProviderChain(envWith(health), image, {});
    expect(result.provider).toBe('xkiro');
  });

  it('reports the served provider back so the probe knows it is alive', async () => {
    const health = healthNamespace({ xkiro: { status: 'up' }, groq: { status: 'up' } });
    stubProviders([]);

    await generateWithProviderChain(envWith(health), image, {});
    await flushProviderHealth();
    expect(health.reports).toContainEqual(expect.objectContaining({ provider: 'xkiro', ok: true }));
  });

  it('reports a refusal with its status and text so the provider can be parked', async () => {
    const health = healthNamespace({ xkiro: { status: 'up' }, groq: { status: 'up' } });
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes('api.xkiro.com')) return new Response('{"error":{"message":"quota exceeded"}}', { status: 429 });
      return new Response(JSON.stringify({ choices: [{ message: { content: 'Cairo' } }] }), { status: 200 });
    }));
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);

    const result = await generateWithProviderChain(envWith(health), image, {});
    expect(result.provider).toBe('groq');
    await flushProviderHealth();
    expect(health.reports).toContainEqual(expect.objectContaining({
      provider: 'xkiro',
      ok: false,
      error: expect.objectContaining({ status: 429 }),
    }));
  });

  it('works exactly as before when the binding is missing', async () => {
    const served: string[] = [];
    stubProviders(served);
    const env = { ...envWith(healthNamespace({})), PROVIDER_HEALTH: undefined } as unknown as Env;
    const result = await generateWithProviderChain(env, image, {});
    expect(result.provider).toBe('xkiro');
  });
});
