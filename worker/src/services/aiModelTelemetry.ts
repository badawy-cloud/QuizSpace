import type { Env } from '../platform';

/**
 * Records which model actually answered, and why a model did not, for the admin AI monitoring card.
 *
 * The provider chain is the only place that knows the real serving model: a request can enter as "the AI" and leave
 * from Groq after xKiro spent its quota. Every attempt therefore writes one row to ai_performance_logs (the table the
 * admin page already reads), with the provider, the model, the latency, and - on a failure - the HTTP status and the
 * text the provider itself returned, so a person can tell a spent quota from a bad key from a timeout.
 *
 * The write is fire-and-forget and drained by the worker's fetch handler through waitUntil, so recording never adds
 * latency to a student's request and a slow database never fails one.
 */
export const AI_ATTEMPT_OPERATION = 'ai_model_attempt';
const MAX_MESSAGE_CHARS = 400;

export type AiFailureCategory =
  | 'rate_limit'
  | 'auth'
  | 'timeout'
  | 'empty_response'
  | 'invalid_response'
  | 'http_5xx'
  | 'http_4xx'
  | 'network'
  | 'provider_error';

export type AiFailure = {
  category: AiFailureCategory;
  httpStatus: number | null;
  message: string;
  summary: string;
};

export type AiAttemptInput = {
  provider: string;
  model: string;
  status: 'success' | 'error';
  latencyMs: number;
  error?: unknown;
  httpStatus?: number;
};

export type AiAttemptRow = {
  provider?: string | null;
  model?: string | null;
  status?: string | null;
  latency_ms?: number | null;
  error_category?: string | null;
  error_message?: string | null;
  created_at?: string | null;
};

function squash(value: string) {
  return value.replace(/\s+/g, ' ').trim();
}

/**
 * Turns whatever the chain threw into a cause a person can act on. The order matters: a 429 whose body says "quota"
 * is a spent quota, not a broken request, and a rejected key must never be reported as a timeout.
 */
export function classifyProviderFailure(error: unknown, explicitStatus?: number): AiFailure {
  const record = error && typeof error === 'object' ? (error as Record<string, any>) : null;
  const status = typeof explicitStatus === 'number'
    ? explicitStatus
    : typeof record?.status === 'number'
      ? record.status
      : null;
  const raw = error instanceof Error
    ? error.message
    : typeof error === 'string' && error.trim()
      ? error
      : 'Unknown provider error';
  const body = typeof record?.body === 'string' ? squash(record.body).slice(0, 240) : '';
  const lowered = `${raw} ${body}`.toLowerCase();
  const message = (body || squash(raw)).slice(0, 240) || raw;

  let category: AiFailureCategory = 'provider_error';
  if (status === 429 || /429|rate limit|rate_limit|quota|too many requests|resource exhausted/.test(lowered)) {
    category = 'rate_limit';
  } else if (status === 401 || status === 402 || status === 403 || /unauthori|invalid api key|invalid_api_key|forbidden|payment required/.test(lowered)) {
    category = 'auth';
  } else if ((error instanceof Error && error.name === 'AbortError') || /timeout|timed out|aborted|etimedout/.test(lowered)) {
    category = 'timeout';
  } else if (/empty response|returned an empty/.test(lowered)) {
    category = 'empty_response';
  } else if (/invalid json|unexpected token|invalid_response|unexpected end of json|no json/.test(lowered)) {
    category = 'invalid_response';
  } else if (status !== null && status >= 500) {
    category = 'http_5xx';
  } else if (status !== null && status >= 400) {
    category = 'http_4xx';
  } else if (/fetch failed|network|econn|enotfound|socket hang/.test(lowered)) {
    category = 'network';
  }

  const prefix = status !== null ? `HTTP ${status}: ` : '';
  return { category, httpStatus: status, message, summary: `${prefix}${message}`.slice(0, MAX_MESSAGE_CHARS) };
}

/** The row this attempt becomes. Kept separate from the write so the shape is testable without a network. */
export function buildAttemptRow(input: AiAttemptInput): Record<string, unknown> {
  const failure = input.status === 'error' ? classifyProviderFailure(input.error, input.httpStatus) : null;
  return {
    user_id: 'provider-chain',
    operation: AI_ATTEMPT_OPERATION,
    provider: input.provider,
    model: input.model,
    status: input.status,
    latency_ms: Math.max(0, Math.round(input.latencyMs)),
    error_category: failure ? failure.category : null,
    error_message: failure ? failure.summary : null,
  };
}

async function postAttempts(env: Env, rows: Record<string, unknown>[]) {
  const url = typeof env.SUPABASE_URL === 'string' ? env.SUPABASE_URL.replace(/\/$/, '') : '';
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key || url.includes('placeholder')) return;
  const response = await fetch(`${url}/rest/v1/ai_performance_logs`, {
    method: 'POST',
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      'Content-Type': 'application/json',
      Prefer: 'return=minimal',
    },
    body: JSON.stringify(rows),
  });
  if (!response.ok) {
    const detail = await response.text().catch(() => '');
    console.error('AI attempt logging rejected', response.status, detail.slice(0, 200));
  }
}

const pending = new Set<Promise<unknown>>();
let buffered: Record<string, unknown>[] = [];
let bufferedEnv: Env | null = null;
let flushTimer: ReturnType<typeof setTimeout> | null = null;

/**
 * Batched: one Supabase insert for many attempts. Per-attempt inserts burned
 * the free-plan subrequest ceiling (50/invocation) mid-generation, killing
 * top-up and the terminal log row with it.
 */
function scheduleFlush() {
  if (flushTimer) return;
  flushTimer = setTimeout(() => { flushTimer = null; void flushAiModelTelemetry(); }, 1500);
}

export function recordAiAttempt(env: Env, input: AiAttemptInput): void {
  try { buffered.push(buildAttemptRow(input)); } catch { return; }
  bufferedEnv = env;
  if (buffered.length >= 25) void flushAiModelTelemetry();
  else scheduleFlush();
}

export async function flushAiModelTelemetry(): Promise<void> {
  if (flushTimer) { clearTimeout(flushTimer); flushTimer = null; }
  if (buffered.length && bufferedEnv) {
    const rows = buffered; buffered = [];
    const write = postAttempts(bufferedEnv, rows).catch(() => {});
    pending.add(write);
    void write.finally(() => { pending.delete(write); });
  }
  if (pending.size) await Promise.allSettled([...pending]);
}

export type ModelInfo = {
  provider: string;
  model: string;
  label: string;
  tier: 'paid' | 'free' | 'included';
  capabilities: Array<'vision' | 'text'>;
  configured: boolean;
};

export type ModelHealth = {
  key: string;
  provider: string;
  model: string;
  label: string;
  tier: ModelInfo['tier'];
  capabilities: Array<'vision' | 'text'>;
  configured: boolean;
  attempts: number;
  successes: number;
  failures: number;
  successRate: number | null;
  avgLatencyMs: number | null;
  lastSeenAt: string | null;
  lastError: { category: string; httpStatus: number | null; message: string; at: string } | null;
};

export type FailureCause = {
  provider: string;
  model: string;
  category: string;
  httpStatus: number | null;
  message: string;
  count: number;
  lastSeenAt: string;
};

const HTTP_STATUS_PREFIX = /^HTTP (\d{3}):\s*/;

export function httpStatusFromMessage(message: string | null | undefined): number | null {
  if (typeof message !== 'string') return null;
  const match = message.match(HTTP_STATUS_PREFIX);
  return match ? Number(match[1]) : null;
}

export function modelKey(provider: string, model: string) {
  return `${provider}/${model}`;
}

/**
 * Rolls the recorded attempts into per-model health plus the distinct failure causes. Every model in the catalog is
 * returned, including ones with no traffic yet, so the admin card shows the whole chain rather than only the winners.
 */
export function summariseAiModelHealth(rows: AiAttemptRow[], catalog: ModelInfo[] = []): {
  models: ModelHealth[];
  failures: FailureCause[];
  totals: { attempts: number; successes: number; failures: number };
} {
  const byKey = new Map<string, ModelHealth>();
  for (const info of catalog) {
    byKey.set(modelKey(info.provider, info.model), {
      key: modelKey(info.provider, info.model),
      provider: info.provider,
      model: info.model,
      label: info.label,
      tier: info.tier,
      capabilities: info.capabilities,
      configured: info.configured,
      attempts: 0,
      successes: 0,
      failures: 0,
      successRate: null,
      avgLatencyMs: null,
      lastSeenAt: null,
      lastError: null,
    });
  }

  const latencies = new Map<string, { total: number; count: number }>();
  const causes = new Map<string, FailureCause>();
  let attempts = 0;
  let successes = 0;
  let failures = 0;

  for (const row of rows) {
    const provider = typeof row.provider === 'string' && row.provider ? row.provider : 'unknown';
    const model = typeof row.model === 'string' && row.model ? row.model : 'unknown';
    const key = modelKey(provider, model);
    let health = byKey.get(key);
    if (!health) {
      health = {
        key,
        provider,
        model,
        label: `${provider} · ${model}`,
        tier: 'paid',
        capabilities: [],
        configured: true,
        attempts: 0,
        successes: 0,
        failures: 0,
        successRate: null,
        avgLatencyMs: null,
        lastSeenAt: null,
        lastError: null,
      };
      byKey.set(key, health);
    }

    const isError = row.status === 'error';
    health.attempts += 1;
    attempts += 1;
    if (isError) {
      health.failures += 1;
      failures += 1;
    } else {
      health.successes += 1;
      successes += 1;
      const latency = typeof row.latency_ms === 'number' && Number.isFinite(row.latency_ms) ? row.latency_ms : null;
      if (latency !== null) {
        const bucket = latencies.get(key) || { total: 0, count: 0 };
        bucket.total += latency;
        bucket.count += 1;
        latencies.set(key, bucket);
      }
    }
    if (typeof row.created_at === 'string' && row.created_at) {
      if (!health.lastSeenAt || row.created_at > health.lastSeenAt) health.lastSeenAt = row.created_at;
    }

    if (isError) {
      const category = typeof row.error_category === 'string' && row.error_category ? row.error_category : 'provider_error';
      const message = typeof row.error_message === 'string' ? row.error_message : '';
      const httpStatus = httpStatusFromMessage(message);
      const at = typeof row.created_at === 'string' && row.created_at ? row.created_at : '';
      if (!health.lastError || (at && at >= health.lastError.at)) {
        health.lastError = { category, httpStatus, message, at };
      }
      const causeKey = `${key}|${category}|${httpStatus ?? 'none'}`;
      const cause = causes.get(causeKey);
      if (cause) {
        cause.count += 1;
        if (at >= cause.lastSeenAt) {
          cause.lastSeenAt = at;
          cause.message = message;
        }
      } else {
        causes.set(causeKey, { provider, model, category, httpStatus, message, count: 1, lastSeenAt: at });
      }
    }
  }

  for (const health of byKey.values()) {
    health.successRate = health.attempts ? health.successes / health.attempts : null;
    const bucket = latencies.get(health.key);
    health.avgLatencyMs = bucket && bucket.count ? Math.round(bucket.total / bucket.count) : null;
  }

  const models = [...byKey.values()].sort((a, b) => {
    if (b.attempts !== a.attempts) return b.attempts - a.attempts;
    return a.key.localeCompare(b.key);
  });
  const failureList = [...causes.values()].sort((a, b) => {
    if (b.count !== a.count) return b.count - a.count;
    return (b.lastSeenAt || '').localeCompare(a.lastSeenAt || '');
  });

  return { models, failures: failureList, totals: { attempts, successes, failures } };
}
