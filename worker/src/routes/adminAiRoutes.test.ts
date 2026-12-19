import { afterEach, describe, expect, it, vi } from 'vitest';
import type { RouteContext } from '../routes';
import { AI_MODEL_HEALTH_PATH, handleAdminAiRoutes, isAdminUser } from './adminAiRoutes';

const probeSpy = vi.hoisted(() => vi.fn(async () => {}));
vi.mock('../services/providerHealthClient', async importOriginal => {
  const actual = await importOriginal<typeof import('../services/providerHealthClient')>();
  return { ...actual, forceProbeNow: probeSpy };
});

const env = {
  SUPABASE_URL: 'https://x.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'service-key',
  XKIRO_API_KEY: 'k',
} as any;

function context(path: string, userId: string, body: unknown = {}): RouteContext {
  return {
    request: new Request(`https://worker.dev${path}`, { method: 'POST', body: JSON.stringify(body) }),
    env,
    headers: {},
    userId,
    authHeader: 'Bearer token',
    startTime: Date.now(),
  };
}

afterEach(() => {
  vi.unstubAllGlobals();
  probeSpy.mockClear();
});

describe('handleAdminAiRoutes', () => {
  it('leaves every other route alone', async () => {
    expect(await handleAdminAiRoutes(context('/api/ai/generate', 'user-1'))).toBeNull();
  });

  it('refuses a guest and a signed-in non-admin', async () => {
    const guest = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'guest'));
    expect(guest?.status).toBe(401);
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify([{ is_admin: false }]), { status: 200 })));
    const user = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'user-1'));
    expect(user?.status).toBe(403);
  });

  it('never probes the providers for a guest or a non-admin', async () => {
    const guest = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'guest', { probeNow: true }));
    expect(guest?.status).toBe(401);
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify([{ is_admin: false }]), { status: 200 })));
    const user = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'user-1', { probeNow: true }));
    expect(user?.status).toBe(403);
    expect(probeSpy).not.toHaveBeenCalled();
  });

  it('probes every provider only once the caller is confirmed admin', async () => {
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes('/rest/v1/users')) return new Response(JSON.stringify([{ is_admin: true }]), { status: 200 });
      return new Response(JSON.stringify([]), { status: 200 });
    }));
    const response = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'admin-1', { probeNow: true }));
    expect(response?.status).toBe(200);
    expect(probeSpy).toHaveBeenCalledTimes(1);
  });

  it('cannot confirm an admin without the service key', async () => {
    expect(await isAdminUser({ SUPABASE_URL: 'https://x.supabase.co' } as any, 'user-1')).toBe(false);
    expect(await isAdminUser({ SUPABASE_URL: 'https://placeholder.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as any, 'user-1')).toBe(false);
  });

  it('returns the model health snapshot for an admin', async () => {
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes('/rest/v1/users')) return new Response(JSON.stringify([{ is_admin: true }]), { status: 200 });
      return new Response(JSON.stringify([
        { provider: 'xkiro', model: 'cohere/command-a-plus', status: 'error', latency_ms: 80, error_category: 'rate_limit', error_message: 'HTTP 429: quota exceeded', created_at: '2026-12-08T10:00:00Z' },
        { provider: 'groq', model: 'openai/gpt-oss-120b', status: 'success', latency_ms: 700, error_category: null, error_message: null, created_at: '2026-12-08T10:00:04Z' },
      ]), { status: 200 });
    }));
    const response = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'admin-1'));
    expect(response?.status).toBe(200);
    const body = await response!.json() as any;
    expect(body.totals).toEqual({ attempts: 2, successes: 1, failures: 1 });
    expect(body.attempts[0]).toMatchObject({ provider: 'xkiro', status: 'error', errorCategory: 'rate_limit' });
    expect(body.failures[0]).toMatchObject({ category: 'rate_limit', httpStatus: 429, count: 1 });
    expect(Array.isArray(body.models)).toBe(true);
    expect(body.models.length).toBeGreaterThan(0);
    expect(body.windowHours).toBe(24);
  });

  it('still answers when the log read fails, with empty totals', async () => {
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      if (String(input).includes('/rest/v1/users')) return new Response(JSON.stringify([{ is_admin: true }]), { status: 200 });
      return new Response('nope', { status: 500 });
    }));
    const response = await handleAdminAiRoutes(context(AI_MODEL_HEALTH_PATH, 'admin-1'));
    const body = await response!.json() as any;
    expect(body.totals).toEqual({ attempts: 0, successes: 0, failures: 0 });
    expect(body.attempts).toEqual([]);
  });
});
