import type { Env } from '../platform';
import { providerHealth } from '../providerChain';
import { buildModelCatalog } from '../services/aiModelCatalog';
import { AI_ATTEMPT_OPERATION, summariseAiModelHealth, type AiAttemptRow } from '../services/aiModelTelemetry';
import { forceProbeNow, readProviderHealth } from '../services/providerHealthClient';
import { isAuthenticated, json, routePath, type RouteContext, type RouteResult } from '../routes';

export const AI_MODEL_HEALTH_PATH = '/api/ai/admin/model-health';
export const AI_MODEL_HEALTH_WINDOW_HOURS = 24;
const MAX_ROWS = 1000;

function supabaseBase(env: Env) {
  return typeof env.SUPABASE_URL === 'string' ? env.SUPABASE_URL.replace(/\/$/, '') : '';
}

/** The admin flag is read server-side with the service key, so the client cannot claim it. */
export async function isAdminUser(env: Env, userId: string): Promise<boolean> {
  const url = supabaseBase(env);
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key || url.includes('placeholder')) return false;
  try {
    const response = await fetch(`${url}/rest/v1/users?select=is_admin&uid=eq.${encodeURIComponent(userId)}&limit=1`, {
      headers: { apikey: key, Authorization: `Bearer ${key}` },
    });
    if (!response.ok) return false;
    const rows = await response.json().catch(() => []) as Array<{ is_admin?: boolean }>;
    return Array.isArray(rows) && rows.some(row => row.is_admin === true);
  } catch {
    return false;
  }
}

export async function fetchRecentAttempts(env: Env, sinceIso: string, limit = MAX_ROWS): Promise<AiAttemptRow[]> {
  const url = supabaseBase(env);
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key || url.includes('placeholder')) return [];
  const query = new URLSearchParams({
    select: 'provider,model,status,latency_ms,error_category,error_message,created_at',
    operation: `eq.${AI_ATTEMPT_OPERATION}`,
    created_at: `gte.${sinceIso}`,
    order: 'created_at.desc',
    limit: String(limit),
  });
  try {
    const response = await fetch(`${url}/rest/v1/ai_performance_logs?${query.toString()}`, {
      headers: { apikey: key, Authorization: `Bearer ${key}` },
    });
    if (!response.ok) {
      const detail = await response.text().catch(() => '');
      console.error('AI model health read rejected', response.status, detail.slice(0, 200));
      return [];
    }
    const rows = await response.json().catch(() => []);
    return Array.isArray(rows) ? rows as AiAttemptRow[] : [];
  } catch (error) {
    console.error('AI model health read failed', error);
    return [];
  }
}

/** GET-shaped snapshot served over POST so it travels the same authenticated AI route as everything else. */
export async function handleAdminAiRoutes(context: RouteContext, parsedBody?: unknown): Promise<RouteResult> {
  const { request, env, headers, userId } = context;
  if (routePath(request) !== AI_MODEL_HEALTH_PATH) return null;
  if (!isAuthenticated(userId)) return json({ error: 'Authentication required' }, 401, headers);
  if (!(await isAdminUser(env, userId))) return json({ error: 'Not authorized' }, 403, headers);

  // The dispatcher has already read the body once (a Request body reads once),
  // so it hands the parsed value over; only a direct caller leaves it unread.
  const body = (parsedBody !== undefined
    ? parsedBody
    : await request.json().catch(() => null)) as { probeNow?: boolean } | null;
  if (body?.probeNow === true) await forceProbeNow(env);

  const since = new Date(Date.now() - AI_MODEL_HEALTH_WINDOW_HOURS * 3_600_000).toISOString();
  const rows = await fetchRecentAttempts(env, since);
  const catalog = buildModelCatalog(env);
  const summary = summariseAiModelHealth(rows, catalog);
  const attempts = rows.slice(0, 40).map(row => ({
    provider: row.provider || 'unknown',
    model: row.model || 'unknown',
    status: row.status === 'error' ? 'error' : 'success',
    latencyMs: typeof row.latency_ms === 'number' ? row.latency_ms : null,
    createdAt: row.created_at || '',
    errorCategory: row.error_category || null,
    message: row.error_message || null,
  }));
  return json({
    generatedAt: new Date().toISOString(),
    windowHours: AI_MODEL_HEALTH_WINDOW_HOURS,
    coolingDown: providerHealth(),
    probes: await readProviderHealth(env, { fresh: true }),
    models: summary.models,
    failures: summary.failures,
    attempts,
    totals: summary.totals,
  }, 200, headers);
}
