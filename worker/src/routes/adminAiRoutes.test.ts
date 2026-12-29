import { afterEach, describe, expect, it, vi } from 'vitest';
import type { RouteContext } from '../routes';
import { AI_GATEWAY_MONITORING_PATH, AI_MODEL_HEALTH_PATH, handleAdminAiRoutes, isAdminUser } from './adminAiRoutes';
import { logAiPerformance, logGenerateStreamStart } from '../services/aiLogger';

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

describe('generate completion row visibility (insert -> admin read)', () => {
  it('start (pending/started) and completion (real uid/success) both appear in same table', async () => {
    const table: any[] = [];
    const urls: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: any = {}) => {
      const url = String(input); urls.push(url);
      if (url.includes('/rest/v1/users')) return new Response(JSON.stringify([{ is_admin: true }]), { status: 200 });
      if (url.includes('/health')) return new Response(JSON.stringify({ ok: true, version: '2.3.0-agent-pool', pool_concurrency: 16 }), { status: 200 });
      if (url.includes('/rest/v1/ai_performance_logs')) {
        if ((init.method || 'GET') === 'POST') {
          const row = { ...JSON.parse(init.body), created_at: new Date().toISOString() };
          table.unshift(row);
          return new Response('[]', { status: 201 });
        }
        // Honour the operation filter the admin query sends.
        const op = new URL(url).searchParams.get('operation') || '';
        const rows = op.startsWith('neq.') ? table.filter(r => r.operation !== op.slice(4)) : table;
        return new Response(JSON.stringify(rows), { status: 200 });
      }
      return new Response('[]', { status: 200 });
    }));
    await logGenerateStreamStart(env, 'req-123', 'https://www.quiz-space.live');
    const inserted = await logAiPerformance(env, 'Bearer firebase', {
      user_id: 'real-uid-123', operation: 'generate_questions', provider: 'cosmo-gateway', model: 'agent-pool',
      status: 'success', latency_ms: 11000, kept: 5, error_message: 'request_id=req-123 raw=5 dropped={}',
    });
    expect(inserted.ok).toBe(true);
    const response = await handleAdminAiRoutes(context(AI_GATEWAY_MONITORING_PATH, 'admin-1', { days: 1 }));
    expect(response?.status).toBe(200);
    const body = await response!.json() as any;
    const completion = body.requests.find((r: any) => r.operation === 'generate_questions');
    const start = body.requests.find((r: any) => r.operation === 'generate_stream_start');
    expect(completion).toMatchObject({ kind: 'generate', status: 'success', source: 'agent-pool' });
    expect(completion.error).toContain('request_id=req-123');
    expect(start).toMatchObject({ kind: 'generate', status: 'started', uid: 'pending' });
    // Start evidence does not inflate success/failure counts.
    expect(body.summary).toMatchObject({ total: 1, success: 1, failure: 0 });
    expect(urls.some(u => decodeURIComponent(u).includes('operation=neq.ai_model_attempt'))).toBe(true);
  });
});
