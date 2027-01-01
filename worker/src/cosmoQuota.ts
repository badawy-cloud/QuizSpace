/**
 * Daily usage caps for Cosmo. The numbers are constants here, not client input, and not env vars a user could reach:
 * every model call costs money (Cohere, Cloudflare, Supabase), and one account must not be able to burn the day.
 * The counts are read from ai_performance_logs, which already records every Cosmo request and every stored file, so
 * there is no new table and no new schema.
 */
import type { Env } from './platform';
import { fetchWithTimeout } from './services/fetchTimeout';

/** Requests per user per UTC day. */
export const COSMO_DAILY_REQUESTS = 120;
/** Files Cosmo may generate per user per UTC day. */
export const COSMO_DAILY_FILES = 30;
/**
 * Image previews stored beside a generated image per user per UTC day. A
 * preview is part of an image the member already paid image quota for, so it
 * does not spend the file cap - but it is still a stored object, and with no
 * counter at all the preview door stored unlimited 2 MB objects. The ceiling
 * sits above the highest image allowance (40/day) plus retries.
 */
export const COSMO_DAILY_PREVIEWS = 60;
/** Largest upload a user can send with one request (bytes). */
export const COSMO_MAX_UPLOAD_BYTES = 10 * 1024 * 1024;
/** base64 of the upload cap, which is how the client sends attachment bytes. */
export const COSMO_MAX_UPLOAD_B64 = Math.ceil(COSMO_MAX_UPLOAD_BYTES / 3) * 4;

export const COSMO_LIMIT_REQUESTS_TEXT = `وصلت للحد اليومي لطلبات كوزمو (${COSMO_DAILY_REQUESTS} طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC. لو محتاج حاجة ضرورية دلوقتي، اختصر طلبك في رسالة واحدة.`;
export const COSMO_LIMIT_FILES_TEXT = `وصلت للحد اليومي لإنشاء الملفات (${COSMO_DAILY_FILES} ملف في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC، وكل ملف جديد بياخد من الحد.`;
export const COSMO_QUOTA_UNAVAILABLE_TEXT = 'تعذر التحقق من حد استخدام كوزمو اليومي دلوقتي بسبب مشكلة مؤقتة عندنا، فمش هننفذ الطلب ومفيش حاجة اتخصمت منك. حاول تاني بعد دقيقة.';
export const COSMO_LIMIT_UPLOAD_TEXT = `الملف أكبر من الحد المسموح للرفع (${Math.round(COSMO_MAX_UPLOAD_BYTES / (1024 * 1024))} ميجابايت). اضغط الملف أو ارفع جزءًا منه وحاول تاني.`;

export interface CosmoUsage { requests: number; files: number; previews: number }

function startOfUtcDay(now = new Date()): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())).toISOString();
}

async function countToday(env: Env, userId: string, operation: string): Promise<number | null> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_URL.includes('placeholder')) return null;
  const key = env.SUPABASE_SERVICE_ROLE_KEY as string;
  // A failed turn delivered nothing, so it must not spend the member's cap: only rows that
  // did not end in error count. (status is null on some legacy rows, hence the or, not eq.success.)
  const url = `${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/ai_performance_logs?select=id&user_id=eq.${encodeURIComponent(userId)}&operation=eq.${operation}&or=(status.is.null,status.neq.error)&created_at=gte.${encodeURIComponent(startOfUtcDay())}`;
  const res = await fetchWithTimeout(url, { headers: { apikey: key, Authorization: `Bearer ${key}`, Prefer: 'count=exact', Range: '0-0' } }, 5_000);
  if (!res.ok) return null;
  const range = res.headers.get('content-range') || '';
  const total = Number(range.split('/')[1]);
  return Number.isFinite(total) ? total : null;
}

/** Today's usage for one user, or null when it cannot be counted. */
export async function cosmoUsageToday(env: Env, userId: string): Promise<CosmoUsage | null> {
  // cosmo_ocr is a Cosmo request: it costs a vision model call and it used to be counted under a
  // name the request cap never read, so OCR was free of the daily cap it should share.
  // Deferred file/voice turns log cosmo_deferred instead of cosmo_chat, and they cost a full
  // gateway explanation: leaving them out made every file turn free of the request cap. A
  // deferred turn never also logs cosmo_chat, so summing the operations counts it once.
  const [chat, ocr, deferred, files, previews] = await Promise.all([
    countToday(env, userId, 'cosmo_chat'),
    countToday(env, userId, 'cosmo_ocr'),
    countToday(env, userId, 'cosmo_deferred'),
    countToday(env, userId, 'cosmo_file'),
    countToday(env, userId, 'cosmo_preview'),
  ]);
  if (chat === null || ocr === null || deferred === null || files === null || previews === null) return null;
  return { requests: chat + ocr + deferred, files, previews };
}

/**
 * The owner tests his own product on this account, and a day of testing spent the same 120 requests a
 * member gets - it cost him a whole afternoon of runs. Only a user the database marks is_admin is
 * exempt; every member keeps the cap exactly as it was. The flag is read server-side with the service
 * key, so a client cannot claim it.
 */
/** Test addresses named in COSMO_UNMETERED_EMAILS (comma separated, case-insensitive). */
export function isAllowlistedCosmoEmail(email: string, env: Env): boolean {
  const wanted = String((env as unknown as Record<string, unknown>).COSMO_UNMETERED_EMAILS || '')
    .split(',')
    .map(value => value.trim().toLowerCase())
    .filter(Boolean);
  const actual = String(email || '').trim().toLowerCase();
  return Boolean(actual) && wanted.includes(actual);
}

/** The email claim of the caller's JWT, lowercased, or '' when it cannot be read. */
export function emailFromAuthHeader(authHeader: string | undefined | null): string {
  const token = String(authHeader || '').replace(/^Bearer\s+/i, '').trim();
  const part = token.split('.')[1];
  if (!part) return '';
  try {
    const json = atob(part.replace(/-/g, '+').replace(/_/g, '/'));
    const payload = JSON.parse(json) as { email?: unknown };
    return typeof payload.email === 'string' ? payload.email.trim().toLowerCase() : '';
  } catch {
    return '';
  }
}

export async function isUnmeteredCosmoUser(env: Env, userId: string, email = ''): Promise<boolean> {
  if (!userId || userId === 'guest' || userId === 'placeholder-user') return false;
  // The allowlist is checked first and needs no database: a test login is named here by its address,
  // so testing the product never competes with a member's cap. Admin is too much power to hand a test
  // account for a quota, which is why this list exists instead of a flag.
  if (isAllowlistedCosmoEmail(email, env)) return true;
  const url = typeof env.SUPABASE_URL === 'string' ? env.SUPABASE_URL.replace(/\/$/, '') : '';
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

export type QuotaVerdict = { ok: true; usage: CosmoUsage | null } | { ok: false; status: number; code: string; message: string };

/**
 * Refuses a request that would go over a daily cap. When the count itself cannot be read the
 * request is refused with a retryable Arabic 503 and nothing is deducted (manager decision,
 * 2027-01-01): an unreachable counter must never become an unlimited allowance.
 */
export async function checkCosmoQuota(env: Env, userId: string, kind: 'request' | 'file' | 'preview', email = ''): Promise<QuotaVerdict> {
  // The admin account and the named test accounts are not metered: testing the product must not
  // compete with the members' cap.
  if (await isUnmeteredCosmoUser(env, userId, email)) return { ok: true, usage: null };
  let usage: CosmoUsage | null = null;
  try {
    usage = await cosmoUsageToday(env, userId);
  } catch (error) {
    console.error('cosmo quota count threw, failing closed', { user_id: userId, kind, error });
  }
  if (!usage) {
    // Loud on purpose: a sustained Supabase problem must show up as a burst of errors, not as silence.
    console.error('cosmo quota unavailable, refusing the request (fail-closed)', { user_id: userId, kind });
    return { ok: false, status: 503, code: 'cosmo_quota_unavailable', message: COSMO_QUOTA_UNAVAILABLE_TEXT };
  }
  if (kind === 'request' && usage.requests >= COSMO_DAILY_REQUESTS) {
    return { ok: false, status: 429, code: 'cosmo_daily_requests', message: COSMO_LIMIT_REQUESTS_TEXT };
  }
  if (kind === 'file' && usage.files >= COSMO_DAILY_FILES) {
    return { ok: false, status: 429, code: 'cosmo_daily_files', message: COSMO_LIMIT_FILES_TEXT };
  }
  if (kind === 'preview' && usage.previews >= COSMO_DAILY_PREVIEWS) {
    return { ok: false, status: 429, code: 'cosmo_daily_previews', message: COSMO_LIMIT_FILES_TEXT };
  }
  return { ok: true, usage };
}

/** Records one generated file against the user's daily cap. */
export async function logCosmoFileGenerated(env: Env, authHeader: string, userId: string): Promise<void> {
  return logCosmoStored(env, authHeader, userId, 'cosmo_file');
}

/** Records one stored image preview against its own daily ceiling. */
export async function logCosmoPreviewStored(env: Env, authHeader: string, userId: string): Promise<void> {
  return logCosmoStored(env, authHeader, userId, 'cosmo_preview');
}

async function logCosmoStored(env: Env, authHeader: string, userId: string, operation: 'cosmo_file' | 'cosmo_preview'): Promise<void> {
  if (!env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return;
  // Counted against the uid the worker resolved, with the worker's own credential: a phone's
  // Firebase token is not a PostgREST credential, so this row used to be lost on every phone and
  // its file counter never moved.
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  const bearer = serviceKey ? `Bearer ${serviceKey}` : authHeader;
  try {
    // apikey and Authorization must name the same credential: with the anon key in apikey the row
    // is written as anon and the insert is rejected by RLS, which silently froze the file counter.
    const apiKey = serviceKey || env.SUPABASE_ANON_KEY;
    const res = await fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/ai_performance_logs`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: apiKey, Authorization: bearer },
      body: JSON.stringify({ user_id: userId, operation, provider: 'cosmo', status: 'success', latency_ms: 0 }),
    }, 5_000);
    if (!res.ok) {
      console.error('cosmo file counter rejected', res.status, (await res.text()).slice(0, 200));
    }
  } catch (error) {
    console.warn('cosmo file counter write failed', error);
  }
}

/** Upload cap check. The client sends attachment bytes as base64 inside the JSON body. */
export function uploadTooLarge(base64Length: number): boolean {
  return base64Length > COSMO_MAX_UPLOAD_B64;
}
