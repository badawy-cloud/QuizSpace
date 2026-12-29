import type { Env } from '../platform';
import { fetchWithTimeout } from './fetchTimeout';

export type AiErrorCategory = 'timeout' | 'rate_limit' | 'http_4xx' | 'http_5xx' | 'invalid_response' | 'empty_response' | 'provider_error';

export class AiProviderError extends Error {
  constructor(
    readonly category: AiErrorCategory,
    readonly provider?: string,
    readonly model?: string,
    readonly status?: number,
  ) {
    super(category);
    this.name = 'AiProviderError';
  }
}

export function aiErrorCategoryFromStatus(status: number): AiErrorCategory {
  if (status === 429) return 'rate_limit';
  if (status >= 500) return 'http_5xx';
  if (status >= 400) return 'http_4xx';
  return 'provider_error';
}

export function safeAiErrorCategory(error: unknown): AiErrorCategory {
  if (error instanceof AiProviderError) return error.category;
  if (error instanceof DOMException && error.name === 'AbortError') return 'timeout';
  const raw = error instanceof Error ? error.message.toLowerCase() : String(error || '').toLowerCase();
  if (raw.includes('timeout') || raw.includes('aborted')) return 'timeout';
  if (raw.includes('invalid json') || raw.includes('invalid_response') || raw.includes('shape')) return 'invalid_response';
  return 'provider_error';
}

export function safeAiErrorMessage(error: unknown): string {
  const raw = error instanceof Error ? error.message : String(error || 'Unknown AI worker error');
  return raw
    .replace(/Bearer[:\s]+(?:\\?["'])?[^\s"'\\]+(?:\\?["'])?/gi, 'Bearer [redacted]')
    .replace(/Bearer[:\s]+["']?[^\s"']+["']?/gi, 'Bearer [redacted]')
    .replace(/sk-[A-Za-z0-9_-]+/g, '[redacted]')
    .replace(/AIza[0-9A-Za-z-_]{16,64}/g, '[redacted]')
    .replace(/tvly-[A-Za-z0-9_-]+/g, '[redacted]')
    .replace(/sbp_[A-Za-z0-9_]+/g, '[redacted]')
    .replace(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, '[redacted]')
    .replace(/\s+/g, ' ')
    .slice(0, 480);
}

/**
 * Some refusals are not noise: they mean a model is switched off until somebody does one thing. Those get said in
 * words a person can act on, because a raw 5016 tells an admin nothing.
 */
export function describeAiFailure(error: unknown): string {
  const raw = error instanceof Error ? error.message : String(error || '');
  if (/5016|submit the prompt ['\u2018]?agree|Community License/i.test(raw)) {
    return `Licence is missing: Cloudflare Workers AI refused this model until the licence for it is accepted on the account (error 5016). ${safeAiErrorMessage(raw).slice(0, 200)}`;
  }
  return safeAiErrorMessage(error);
}

export interface AiLogResult { ok: boolean; status?: number; details?: string; fallback?: boolean }

/** Columns guaranteed by the baseline schema. Telemetry columns
 * (transcript_*, candidates_in, kept, dropped_*, error_category) came in
 * later migrations; if one is not live, PostgREST rejects the WHOLE row
 * (PGRST204) and only start rows (base columns) ever appeared in admin.
 * On rejection we retry a minimal base-column row, folding the telemetry
 * and the insert error into error_message, and RETURN the outcome so
 * callers can surface it instead of console-only silence. */
const BASE_LOG_COLUMNS = ['user_id','operation','provider','model','chunk_count','total_pages','status','latency_ms','error_message'] as const;

export async function logAiPerformance(env: Env, authHeader: string, data: {
  user_id: string;
  operation: string;
  provider: string;
  model?: string;
  chunk_count?: number;
  total_pages?: number;
  status: 'success' | 'error';
  latency_ms: number;
  error_message?: string;
  error_category?: AiErrorCategory;
  transcript_chars?: number;
  transcript_sha256?: string;
  candidates_in?: number;
  kept?: number;
  dropped_grounding?: number;
  dropped_dedup?: number;
}): Promise<AiLogResult> {
  if (env.SUPABASE_URL.includes('placeholder')) return { ok: false, details: 'placeholder supabase url' };
  const bearer = env.SUPABASE_SERVICE_ROLE_KEY ? `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}` : authHeader;
  const post = (body: Record<string, unknown>) => fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/ai_performance_logs`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'apikey': env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_ANON_KEY, 'Authorization': bearer },
    body: JSON.stringify(body),
  }, 5_000);
  try {
    const response = await post(data as Record<string, unknown>);
    if (response.ok) return { ok: true, status: response.status };
    const details = (await response.text()).slice(0, 280);
    console.error('AI performance logging rejected; retrying minimal row', response.status, details);
    const minimal: Record<string, unknown> = {};
    for (const col of BASE_LOG_COLUMNS) if ((data as any)[col] !== undefined) minimal[col] = (data as any)[col];
    const extras = Object.entries(data).filter(([k, v]) => !(BASE_LOG_COLUMNS as readonly string[]).includes(k) && v !== undefined)
      .map(([k, v]) => `${k}=${v}`).join(' ');
    minimal.error_message = `${data.error_message || ''} [log_insert_http=${response.status} ${details.slice(0, 120)}${extras ? ` ${extras}` : ''}]`.trim().slice(0, 900);
    const retry = await post(minimal);
    if (retry.ok) return { ok: true, status: retry.status, fallback: true, details };
    const retryDetails = (await retry.text()).slice(0, 280);
    console.error('AI performance minimal logging rejected', retry.status, retryDetails);
    // Last resort: the exact row shape stream-start rows land with
    // (user_id pending, base columns only). A completion/error record must
    // exist even if the real user_id row is rejected (Bauto left only START).
    const lastResort = await post({
      user_id: 'pending', operation: data.operation, provider: data.provider,
      model: data.model || 'agent-pool', status: data.status, latency_ms: data.latency_ms,
      error_message: `${data.error_message || ''} [log_user_row_rejected http=${retry.status} ${retryDetails.slice(0, 100)}]`.trim().slice(0, 900),
    }).catch(() => null);
    if (lastResort?.ok) return { ok: true, status: lastResort.status, fallback: true, details: retryDetails };
    // Final fallback: the EXACT shape/operation of the stream-start row,
    // which demonstrably lands (admin showed START rows while every
    // terminal row was absent, 28-43s errors 2026-12-29). If a CHECK
    // constraint whitelists operations/statuses, generate_stream_terminal
    // or generate_questions+error can be rejected while
    // generate_stream_start+started passes; this row carries the terminal
    // outcome in error_message so the request is never left pending-only.
    if (data.operation.startsWith('generate')) {
      const startShape = await post({
        user_id: 'pending', operation: 'generate_stream_start', provider: 'cosmo-gateway',
        model: 'agent-pool', status: 'started', latency_ms: data.latency_ms,
        error_message: `${data.error_message || ''} [terminal_fallback operation=${data.operation} status=${data.status} log_rejected http=${retry.status}]`.trim().slice(0, 900),
      }).catch(() => null);
      if (startShape?.ok) return { ok: true, status: startShape.status, fallback: true, details: `start-shape fallback after ${retryDetails.slice(0, 120)}` };
    }
    return { ok: false, status: retry.status, fallback: true, details: retryDetails };
  } catch (e) {
    console.error('Logging failed', e);
    // A thrown insert (timeout/network) used to skip every fallback below
    // the HTTP-rejection path, so one slow log write left only the START
    // row. Retry once in the exact start-row shape that demonstrably lands.
    if (data.operation.startsWith('generate')) {
      const startShape = await post({
        user_id: 'pending', operation: 'generate_stream_start', provider: 'cosmo-gateway',
        model: 'agent-pool', status: 'started', latency_ms: data.latency_ms,
        error_message: `${data.error_message || ''} [terminal_fallback operation=${data.operation} status=${data.status} log_threw ${safeAiErrorMessage(e).slice(0, 100)}]`.trim().slice(0, 900),
      }).catch(() => null);
      if (startShape?.ok) return { ok: true, status: startShape.status, fallback: true, details: 'start-shape fallback after log throw' };
    }
    return { ok: false, details: safeAiErrorMessage(e).slice(0, 280) };
  }
}

/**
 * A model-backed request refused because the caller has no account. Written with the service key
 * because there is no session to write as, and written at all so a later look can tell whether real
 * visitors were hitting the gate or only abusers. The path and the IP are the whole record.
 */
export type AiRefusalKind = 'account_required' | 'plan_required' | 'plan_unverified';

/**
 * Records a refused AI request. The kind is the column that matters: a burst of plan_unverified is
 * an outage on our side, a burst of plan_required is people hitting the paywall, and they need to
 * look different in the logs.
 */
export async function logAiRefusal(
  env: Env,
  refusal: { kind: AiRefusalKind; path: string; userId?: string | null; ip?: string },
): Promise<void> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || env.SUPABASE_URL.includes('placeholder')) return;
  try {
    const response = await fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/ai_performance_logs`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: key, Authorization: `Bearer ${key}` },
      body: JSON.stringify({
        user_id: refusal.userId || 'guest',
        operation: `ai_${refusal.kind}_refused`,
        provider: 'none',
        model: refusal.path.slice(0, 100),
        status: 'refused',
        latency_ms: 0,
        error_message: (refusal.ip ? `ip=${refusal.ip}` : 'no-ip').slice(0, 200),
        error_category: refusal.kind,
      }),
    }, 5_000);
    if (!response.ok) {
      const details = (await response.text()).slice(0, 200);
      console.error('AI refusal logging rejected', response.status, details);
    }
  } catch (e) {
    console.error('AI refusal logging failed', e);
  }
}

export async function logGuestAiRefusal(env: Env, path: string, ip: string): Promise<void> {
  await logAiRefusal(env, { kind: 'account_required', path, ip });
}

/** Stream-start evidence row, written before origin/auth/quota gates so a
 * request that dies at any gate still leaves an admin-visible trace tied to
 * the client-visible request id. Operation is distinct so generate counts
 * and success rates are not inflated. */
export async function logGenerateStreamStart(env: Env, requestId: string, origin: string): Promise<void> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  console.log(JSON.stringify({ event: 'generate_stream_start', requestId, origin }));
  if (!key || env.SUPABASE_URL.includes('placeholder')) return;
  try {
    await fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/ai_performance_logs`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: key, Authorization: `Bearer ${key}` },
      body: JSON.stringify({
        user_id: 'pending',
        operation: 'generate_stream_start',
        provider: 'cosmo-gateway',
        model: 'agent-pool',
        status: 'started',
        latency_ms: 0,
        error_message: `request_id=${requestId} origin=${origin || 'none'}`.slice(0, 200),
      }),
    }, 5_000);
  } catch (e) { console.error('generate stream start log failed', e); }
}

/** Terminal evidence for a generate-file request that never reached the
 * stream's own completion row (gate refusal, invalid body, quota, thrown
 * handler, client disconnect, isolate death found by the sweep). Distinct
 * operation so it never double-counts the daily generation cap, which
 * counts generate_questions; admin kind is still "generate". */
export async function logGenerateTerminal(env: Env, input: {
  requestId: string;
  userId?: string;
  status: 'success' | 'error';
  latencyMs: number;
  detail: string;
}): Promise<AiLogResult> {
  return logAiPerformance(env, '', {
    user_id: input.userId || 'pending',
    operation: 'generate_stream_terminal',
    provider: 'cosmo-gateway',
    model: 'agent-pool',
    status: input.status,
    latency_ms: Math.max(0, Math.round(input.latencyMs)),
    error_message: `request_id=${input.requestId} terminal ${input.detail}`.slice(0, 500),
  });
}

const TERMINAL_OPERATIONS = ['generate_questions', 'generate_stream_terminal', 'extraction_streaming', 'extraction_text_streaming'];

/** A stream whose isolate is killed (CPU/subrequest limit, waitUntil expiry
 * after disconnect) runs no catch and writes no terminal row — the start row
 * was the only evidence and admin showed it pending forever. This sweep is
 * the backstop: starts older than the longest generation deadline (540s +
 * log write, so 12 min) with no terminal row carrying their request_id get
 * one written for them. Idempotent: the written row is itself a terminal
 * row, so the next sweep skips that request. */
export async function sweepOrphanGenerateStarts(env: Env, nowMs = Date.now()): Promise<{ starts: number; orphans: number; written: number }> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return { starts: 0, orphans: 0, written: 0 };
  const base = env.SUPABASE_URL.replace(/\/$/, '');
  const headers = { apikey: key, Authorization: `Bearer ${key}` };
  const since = new Date(nowMs - 3 * 60 * 60 * 1000).toISOString();
  const staleBefore = new Date(nowMs - 12 * 60 * 1000).toISOString();
  const read = async (query: string) => {
    const response = await fetchWithTimeout(`${base}/rest/v1/ai_performance_logs?${query}`, { headers }, 10_000);
    if (!response.ok) throw new Error(`orphan sweep read ${response.status}`);
    const rows = await response.json().catch(() => []);
    return Array.isArray(rows) ? rows as Array<{ error_message?: string | null; created_at?: string | null }> : [];
  };
  const starts = await read(new URLSearchParams({
    select: 'error_message,created_at', operation: 'eq.generate_stream_start',
    created_at: `gte.${since}`, order: 'created_at.desc', limit: '1000', // asc+200 hid today's orphans behind the oldest starts
  }).toString());
  const staleStarts = starts.filter(row => row.created_at && row.created_at < staleBefore);
  if (!staleStarts.length) return { starts: 0, orphans: 0, written: 0 };
  const terminals = await read(new URLSearchParams({
    select: 'error_message', operation: `in.(${TERMINAL_OPERATIONS.join(',')})`,
    created_at: `gte.${since}`, order: 'created_at.desc', limit: '1000',
  }).toString());
  const finished = new Set<string>();
  for (const row of terminals) {
    const match = /request_id=([^\s]+)/.exec(row.error_message || '');
    if (match) finished.add(match[1]);
  }
  // Terminal fallbacks land in the start-row shape (operation
  // generate_stream_start, status started) when every other insert was
  // rejected; without this the sweep re-closed those requests at 12 min
  // as if nothing had ever been written.
  for (const row of starts) {
    if (!(row.error_message || '').includes('terminal_fallback')) continue;
    const match = /request_id=([^\s]+)/.exec(row.error_message || '');
    if (match) finished.add(match[1]);
  }
  let orphans = 0;
  let written = 0;
  for (const row of staleStarts) {
    const match = /request_id=([^\s]+)/.exec(row.error_message || '');
    if (!match || finished.has(match[1])) continue;
    finished.add(match[1]); // duplicate start rows for one request close once
    orphans += 1;
    const ageMs = row.created_at ? nowMs - Date.parse(row.created_at) : 0;
    const result = await logGenerateTerminal(env, {
      requestId: match[1], status: 'error', latencyMs: ageMs,
      detail: 'sweep stream_died_no_terminal_row',
    });
    if (result.ok) written += 1;
  }
  return { starts: staleStarts.length, orphans, written };
}
