import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../platform';
import {
  AI_ATTEMPT_OPERATION,
  buildAttemptRow,
  classifyProviderFailure,
  flushAiModelTelemetry,
  httpStatusFromMessage,
  recordAiAttempt,
  summariseAiModelHealth,
  type ModelInfo,
} from './aiModelTelemetry';

class FakeProviderError extends Error {
  status?: number;
  body?: string;
  constructor(message: string, status?: number, body?: string) {
    super(message);
    this.name = 'ProviderError';
    this.status = status;
    this.body = body;
  }
}

afterEach(() => vi.unstubAllGlobals());

describe('classifyProviderFailure', () => {
  it('reads a spent quota as a rate limit and keeps the status and the provider text', () => {
    const failure = classifyProviderFailure(new FakeProviderError('xkiro cohere/command-a-plus failed (429)', 429, 'Rate limit reached for requests'));
    expect(failure.category).toBe('rate_limit');
    expect(failure.httpStatus).toBe(429);
    expect(failure.summary).toBe('HTTP 429: Rate limit reached for requests');
  });

  it('reads a rejected key as auth, not as a timeout', () => {
    expect(classifyProviderFailure(new FakeProviderError('groq failed (401)', 401, 'Invalid API Key')).category).toBe('auth');
    expect(classifyProviderFailure(new FakeProviderError('zai failed (403)', 403)).category).toBe('auth');
  });

  it('reads an abort as a timeout', () => {
    const abort = new Error('This operation was aborted');
    abort.name = 'AbortError';
    expect(classifyProviderFailure(abort).category).toBe('timeout');
    expect(classifyProviderFailure(new Error('request timed out after 90000ms')).category).toBe('timeout');
  });

  it('separates an empty completion from an invalid one', () => {
    expect(classifyProviderFailure(new Error('inception mercury-3 returned an empty response (finish: length)')).category).toBe('empty_response');
    expect(classifyProviderFailure(new Error('Unexpected token < in JSON at position 0')).category).toBe('invalid_response');
  });

  it('falls back to the HTTP class when nothing else matches', () => {
    expect(classifyProviderFailure(new FakeProviderError('boom', 503)).category).toBe('http_5xx');
    expect(classifyProviderFailure(new FakeProviderError('bad image', 400)).category).toBe('http_4xx');
    expect(classifyProviderFailure(new Error('fetch failed')).category).toBe('network');
    expect(classifyProviderFailure(new Error('No AI provider is configured')).category).toBe('provider_error');
  });

  it('never invents a status it was not given', () => {
    const failure = classifyProviderFailure(new Error('plain failure'));
    expect(failure.httpStatus).toBeNull();
    expect(failure.summary).toBe('plain failure');
  });
});

describe('buildAttemptRow', () => {
  it('records a success with no cause attached', () => {
    const row = buildAttemptRow({ provider: 'groq', model: 'openai/gpt-oss-120b', status: 'success', latencyMs: 812.6 });
    expect(row).toMatchObject({
      operation: AI_ATTEMPT_OPERATION,
      provider: 'groq',
      model: 'openai/gpt-oss-120b',
      status: 'success',
      latency_ms: 813,
      error_category: null,
      error_message: null,
    });
  });

  it('records a failure with its category and precise message', () => {
    const row = buildAttemptRow({
      provider: 'zai',
      model: 'glm-4.6v-flash',
      status: 'error',
      latencyMs: 30,
      error: new FakeProviderError('zai glm-4.6v-flash failed (429)', 429, 'quota exceeded'),
    });
    expect(row.error_category).toBe('rate_limit');
    expect(row.error_message).toBe('HTTP 429: quota exceeded');
  });
});

describe('summariseAiModelHealth', () => {
  const catalog: ModelInfo[] = [
    { provider: 'xkiro', model: 'cohere/command-a-plus', label: 'xKiro', tier: 'paid', capabilities: ['vision'], configured: true },
    { provider: 'groq', model: 'openai/gpt-oss-120b', label: 'Groq', tier: 'free', capabilities: ['text'], configured: true },
    { provider: 'zai', model: 'glm-4.6v-flash', label: 'Z.AI', tier: 'free', capabilities: ['vision'], configured: false },
  ];

  const rows = [
    { provider: 'xkiro', model: 'cohere/command-a-plus', status: 'error', latency_ms: 120, error_category: 'rate_limit', error_message: 'HTTP 429: quota exceeded', created_at: '2026-12-08T10:00:00Z' },
    { provider: 'groq', model: 'openai/gpt-oss-120b', status: 'success', latency_ms: 900, created_at: '2026-12-08T10:00:05Z' },
    { provider: 'groq', model: 'openai/gpt-oss-120b', status: 'success', latency_ms: 1100, created_at: '2026-12-08T10:05:00Z' },
    { provider: 'xkiro', model: 'cohere/command-a-plus', status: 'error', latency_ms: 90, error_category: 'rate_limit', error_message: 'HTTP 429: quota exceeded', created_at: '2026-12-08T10:06:00Z' },
    { provider: 'xkiro', model: 'cohere/command-a-plus', status: 'success', latency_ms: 4000, created_at: '2026-12-08T10:07:00Z' },
  ];

  it('counts every attempt per model and keeps models with no traffic visible', () => {
    const summary = summariseAiModelHealth(rows, catalog);
    const xkiro = summary.models.find(model => model.key === 'xkiro/cohere/command-a-plus');
    const groq = summary.models.find(model => model.key === 'groq/openai/gpt-oss-120b');
    const zai = summary.models.find(model => model.key === 'zai/glm-4.6v-flash');
    expect(xkiro).toMatchObject({ attempts: 3, successes: 1, failures: 2, configured: true });
    expect(xkiro?.successRate).toBeCloseTo(1 / 3);
    expect(xkiro?.avgLatencyMs).toBe(4000);
    expect(groq).toMatchObject({ attempts: 2, successes: 2, failures: 0, successRate: 1, avgLatencyMs: 1000 });
    expect(zai).toMatchObject({ attempts: 0, configured: false, successRate: null, avgLatencyMs: null });
    expect(summary.totals).toEqual({ attempts: 5, successes: 3, failures: 2 });
  });

  it('groups identical causes with a count and the newest message', () => {
    const summary = summariseAiModelHealth(rows, catalog);
    expect(summary.failures).toHaveLength(1);
    expect(summary.failures[0]).toMatchObject({ provider: 'xkiro', category: 'rate_limit', httpStatus: 429, count: 2 });
    expect(summary.failures[0].lastSeenAt).toBe('2026-12-08T10:06:00Z');
  });

  it('keeps the newest error on the model card', () => {
    const summary = summariseAiModelHealth(rows, catalog);
    const xkiro = summary.models.find(model => model.key === 'xkiro/cohere/command-a-plus');
    expect(xkiro?.lastError).toMatchObject({ category: 'rate_limit', httpStatus: 429 });
  });

  it('shows a model that was never in the catalog instead of dropping its rows', () => {
    const summary = summariseAiModelHealth([{ provider: 'openrouter', model: 'x/y', status: 'success', latency_ms: 10, created_at: '2026-12-08T11:00:00Z' }], []);
    expect(summary.models).toHaveLength(1);
    expect(summary.models[0]).toMatchObject({ key: 'openrouter/x/y', attempts: 1 });
  });
});

describe('recordAiAttempt', () => {
  const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'service-key' } as unknown as Env;

  it('writes one row per attempt with the serving model', async () => {
    const calls: Array<{ url: string; body: any }> = [];
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
      calls.push({ url: String(input), body: JSON.parse(String(init.body || '{}')) });
      return new Response(null, { status: 201 });
    }));
    recordAiAttempt(env, { provider: 'groq', model: 'qwen/qwen3.8-27b', status: 'success', latencyMs: 640 });
    await flushAiModelTelemetry();
    expect(calls).toHaveLength(1);
    expect(calls[0].url).toContain('/rest/v1/ai_performance_logs');
    expect(calls[0].body).toMatchObject({ operation: AI_ATTEMPT_OPERATION, provider: 'groq', model: 'qwen/qwen3.8-27b', status: 'success' });
  });

  it('does not call out without a service key or with a placeholder project', async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal('fetch', fetchMock);
    recordAiAttempt({ SUPABASE_URL: 'https://placeholder.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' } as unknown as Env, { provider: 'groq', model: 'm', status: 'success', latencyMs: 1 });
    recordAiAttempt({ SUPABASE_URL: 'https://x.supabase.co' } as unknown as Env, { provider: 'groq', model: 'm', status: 'success', latencyMs: 1 });
    await flushAiModelTelemetry();
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe('httpStatusFromMessage', () => {
  it('reads the status the recorder wrote and ignores anything else', () => {
    expect(httpStatusFromMessage('HTTP 429: quota exceeded')).toBe(429);
    expect(httpStatusFromMessage('plain failure')).toBeNull();
    expect(httpStatusFromMessage(null)).toBeNull();
  });
});
