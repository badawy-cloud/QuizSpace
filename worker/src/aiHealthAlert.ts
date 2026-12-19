import type { Env } from './platform';
import { AI_ATTEMPT_OPERATION } from './services/aiModelTelemetry';

export const AI_ALERT_WINDOW_MINUTES = 30;
export const AI_ALERT_MIN_REQUESTS = 10;
export const AI_ALERT_ERROR_RATE = 0.5;
export const AI_ALERT_COOLDOWN_HOURS = 3;
export const AI_ALERT_TITLE = '⚠️ أخطاء الذكاء الاصطناعي مرتفعة';

type LogRow = { operation?: string | null; status?: string | null; error_message?: string | null };

/** Errors caused by the user's own input (a non-PDF upload, say) are not a platform failure. */
function isUserInputError(row: LogRow) {
  return /No PDF header found|Invalid PDF structure/i.test(row.error_message || '');
}

export function evaluateAiHealth(rows: LogRow[]): { alert: boolean; total: number; errors: number; rate: number; topOperation?: string } {
  // Per-attempt rows are the chain explaining itself (a 429 that fell through to another provider is the system
  // working). They are reported on the admin AI card, not in the request-level failure alert.
  const relevant = rows
    .filter(row => row.operation !== AI_ATTEMPT_OPERATION)
    .filter(row => !(row.status === 'error' && isUserInputError(row)));
  const total = relevant.length;
  const failed = relevant.filter(row => row.status === 'error');
  const rate = total ? failed.length / total : 0;
  const counts = new Map<string, number>();
  for (const row of failed) counts.set(row.operation || 'unknown', (counts.get(row.operation || 'unknown') || 0) + 1);
  const topOperation = [...counts.entries()].sort((a, b) => b[1] - a[1])[0]?.[0];
  return { alert: total >= AI_ALERT_MIN_REQUESTS && rate >= AI_ALERT_ERROR_RATE, total, errors: failed.length, rate, topOperation };
}

async function rest(env: Env, path: string, init: RequestInit = {}) {
  const key = env.SUPABASE_SERVICE_ROLE_KEY as string;
  const response = await fetch(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', ...(init.headers || {}) },
  });
  if (!response.ok) throw new Error(`Supabase ${response.status}`);
  return response;
}

/** Runs on a cron. Tells every admin (in-app notification, which also sends the push) when AI calls are failing. */
export async function checkAiHealthAndAlert(env: Env, now = Date.now()): Promise<'skipped' | 'healthy' | 'cooldown' | 'alerted'> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_URL.includes('placeholder')) return 'skipped';
  const since = new Date(now - AI_ALERT_WINDOW_MINUTES * 60_000).toISOString();
  const rows = await (await rest(env, `ai_performance_logs?select=operation,status,error_message&created_at=gte.${encodeURIComponent(since)}&limit=1000`)).json() as LogRow[];
  const health = evaluateAiHealth(rows);
  if (!health.alert) return 'healthy';

  const cooldownSince = new Date(now - AI_ALERT_COOLDOWN_HOURS * 3_600_000).toISOString();
  const recent = await (await rest(env, `notifications?select=id&type=eq.admin_alert&title=eq.${encodeURIComponent(AI_ALERT_TITLE)}&created_at=gte.${encodeURIComponent(cooldownSince)}&limit=1`)).json() as unknown[];
  if (recent.length) return 'cooldown';

  const admins = await (await rest(env, 'users?select=uid&is_admin=eq.true')).json() as Array<{ uid: string }>;
  if (!admins.length) return 'skipped';
  const percent = Math.round(health.rate * 100);
  const body = `فشل ${health.errors} من ${health.total} طلب خلال آخر ${AI_ALERT_WINDOW_MINUTES} دقيقة (${percent}%).${health.topOperation ? ` أكثر عملية فشلًا: ${health.topOperation}.` : ''}`;
  await rest(env, 'notifications', {
    method: 'POST',
    headers: { Prefer: 'return=minimal' },
    body: JSON.stringify(admins.map(admin => ({ user_id: admin.uid, type: 'admin_alert', title: AI_ALERT_TITLE, body, sender_name: 'QuizSpace', link: '/#/admin', is_read: false }))),
  });
  return 'alerted';
}

/** Runs on the same cron. Turns off is_premium for lapsed, non-lifetime, non-founder subscriptions. */
export async function expireLapsedSubscriptions(env: Env): Promise<'skipped' | 'ok'> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_URL.includes('placeholder')) return 'skipped';
  await rest(env, 'rpc/expire_lapsed_subscriptions', { method: 'POST', body: '{}' });
  return 'ok';
}
