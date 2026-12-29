import { describe, expect, it } from 'vitest';
import { describeAiFailure } from './aiLogger';

describe('describeAiFailure', () => {
  it('says the licence is missing when Workers AI answers 5016', () => {
    const message = describeAiFailure(new Error("5016: Prior to using this model, you must submit the prompt 'agree'. By submitting 'agree' you agree to the llama-3.2-11b-vision-instruct Community License."));
    expect(message).toContain('Licence is missing');
    expect(message).toContain('5016');
  });

  it('leaves an ordinary provider refusal alone', () => {
    expect(describeAiFailure(new Error('xkiro cohere/command-a-plus failed (429)'))).toBe('xkiro cohere/command-a-plus failed (429)');
  });

  it('still redacts a token', () => {
    expect(describeAiFailure(new Error('bad request with Bearer sk-abc123'))).toContain('[redacted]');
  });
});

import { afterEach, vi } from 'vitest';
import { logAiPerformance } from './aiLogger';
afterEach(() => vi.unstubAllGlobals());
describe('logAiPerformance insert', () => {
  it('posts generate row, service credential both headers, raw/kept', async () => {
    const calls: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any) => { calls.push({ url, init }); return new Response('[]', { status: 201 }); }));
    await logAiPerformance({ SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'svc', SUPABASE_ANON_KEY: 'anon' } as any, 'Bearer firebase',
      { user_id: 'u1', operation: 'generate_questions', provider: 'cosmo-gateway', model: 'agent-pool', status: 'error', latency_ms: 5, candidates_in: 20, kept: 0, error_message: 'raw=20 dropped={}' });
    expect(calls).toHaveLength(1);
    expect(calls[0].init.headers.apikey).toBe('svc');
    expect(calls[0].init.headers.Authorization).toBe('Bearer svc');
    expect(JSON.parse(calls[0].init.body).candidates_in).toBe(20);
  });

  it('falls back to a minimal base-column row when telemetry columns are rejected', async () => {
    const calls: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any) => {
      calls.push({ url, init });
      return calls.length === 1
        ? new Response(JSON.stringify({ code: 'PGRST204', message: "Could not find the 'kept' column" }), { status: 400 })
        : new Response('[]', { status: 201 });
    }));
    const result = await logAiPerformance({ SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'svc', SUPABASE_ANON_KEY: 'anon' } as any, 'Bearer firebase',
      { user_id: 'u1', operation: 'generate_questions', provider: 'cosmo-gateway', model: 'agent-pool', status: 'success', latency_ms: 5, kept: 20, transcript_chars: 9000, error_message: 'request_id=r1 raw=20' });
    expect(result).toMatchObject({ ok: true, fallback: true });
    expect(calls).toHaveLength(2);
    const minimal = JSON.parse(calls[1].init.body);
    expect(minimal.kept).toBeUndefined();
    expect(minimal.transcript_chars).toBeUndefined();
    expect(minimal.error_message).toContain('log_insert_http=400');
    expect(minimal.error_message).toContain('kept=20');
  });
});

import { logGenerateTerminal, sweepOrphanGenerateStarts } from './aiLogger';
describe('generate terminal rows', () => {
  const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'svc', SUPABASE_ANON_KEY: 'anon' } as any;
  it('gate death writes a distinct terminal row tied to the request id', async () => {
    const calls: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any) => { calls.push({ url, init }); return new Response('[]', { status: 201 }); }));
    const result = await logGenerateTerminal(env, { requestId: 'req-gate', status: 'error', latencyMs: 12, detail: 'gate_or_route_http_401' });
    expect(result.ok).toBe(true);
    const body = JSON.parse(calls[0].init.body);
    expect(body.operation).toBe('generate_stream_terminal');
    expect(body.user_id).toBe('pending');
    expect(body.error_message).toContain('request_id=req-gate');
    expect(body.error_message).toContain('gate_or_route_http_401');
  });

  it('sweep writes a terminal row only for stale starts with no terminal row', async () => {
    const now = Date.parse('2026-12-29T18:00:00Z');
    const posts: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: any) => {
      if (init?.method === 'POST') { posts.push(JSON.parse(init.body)); return new Response('[]', { status: 201 }); }
      if (url.includes('generate_stream_start')) return Response.json([
        { error_message: 'request_id=orphan-1 origin=x', created_at: '2026-12-29T17:30:00Z' },
        { error_message: 'request_id=finished-1 origin=x', created_at: '2026-12-29T17:30:00Z' },
        { error_message: 'request_id=fresh-1 origin=x', created_at: '2026-12-29T17:55:00Z' },
        { error_message: 'request_id=fallback-1 terminal_fallback operation=generate_questions status=error', created_at: '2026-12-29T17:30:00Z' },
        { error_message: 'request_id=orphan-1 origin=x', created_at: '2026-12-29T17:31:00Z' },
      ]);
      return Response.json([{ error_message: 'request_id=finished-1 chain=gemini-first raw=5' }]);
    }));
    const result = await sweepOrphanGenerateStarts(env, now);
    expect(result).toEqual({ starts: 4, orphans: 1, written: 1 });
    expect(posts).toHaveLength(1);
    expect(posts[0].operation).toBe('generate_stream_terminal');
    expect(posts[0].error_message).toContain('request_id=orphan-1');
    expect(posts[0].error_message).toContain('stream_died_no_terminal_row');
  });
});
