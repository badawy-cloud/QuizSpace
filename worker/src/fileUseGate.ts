/**
 * The file-use boundary, in one place.
 *
 * The site promises a Free member 3 file uses a day. Until now the server
 * contradicted that promise in both directions: creating an extraction job
 * was paid-only (paidGate), while the old /generate-file path let a Free
 * account run file generations up to the flat generation cap. Every file
 * entry point now reserves one use here before any model work:
 * extraction-job creation, /generate-file (+stream), and the scanned-file
 * sub-steps (cosmo-ocr, generate-from-transcription) riding on the same run
 * key, so one member action counts once however many page calls it makes.
 *
 * Counting is the file_use_reservations ledger (migration 20270101020000):
 * reserve is atomic per member, idempotent on the run key, and a
 * server-observed failure refunds the use. Paid plans keep their existing
 * generation ceilings as their file-use limits, so no paying member's
 * allowance drops; the generation cap still applies on top as before.
 */
import { readMemberPlanTier, type AiPlanTier } from './aiDailyCaps';
import type { Env } from './platform';

/** File uses a day, by plan. Free is the site's promise; paid mirrors the generation ceilings. */
export const FILE_USE_LIMITS: Record<AiPlanTier, number> = {
  free: 3,
  silver: 50,
  gold: 600,
  diamond: 1200,
};

/**
 * The ceiling when the plan cannot be read: the same floor the daily caps
 * use, so a lookup failure never demotes a paying member to Free's 3.
 */
const UNREADABLE_PLAN_FILE_LIMIT = 100;

/**
 * Sub-step calls one reservation admits (OCR batches, per-page transcription
 * composes, figure reads). A 50-page scan read a page at a time stays well
 * under this; reusing one key to read file after file does not.
 */
export const FILE_USE_MAX_SUBSTEPS = 80;

export interface FileUseVerdict {
  ok: boolean;
  status?: number;
  code?: string;
  message?: string;
  used?: number | null;
  limit?: number;
  plan?: AiPlanTier | null;
  already?: boolean;
}

/** The refusal a member reads: their own limit, and what renews it. */
export function fileUseLimitMessage(plan: AiPlanTier | null, limit: number): string {
  if (plan === 'free') {
    return `خلصت استخدامات الملفات المجانية النهاردة (${limit} مرات في اليوم، استخراج أو توليد أسئلة من ملف). الحد بيتجدد بعد منتصف الليل بتوقيت UTC، أو رقّي باقتك عشان تزود الحد اليومي.`;
  }
  return `وصلت لحد استخدام الملفات في باقتك النهاردة (${limit} مرة في اليوم، استخراج أو توليد أسئلة من ملف). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.`;
}

export const FILE_USE_UNAVAILABLE_MESSAGE =
  'تعذر التحقق من حد استخدام الملفات دلوقتي بسبب مشكلة مؤقتة عندنا. مفيش حاجة اتخصمت منك، حاول تاني بعد دقيقة.';

export const FILE_USE_EXPIRED_MESSAGE =
  'جلسة معالجة الملف دي خلصت أو طولت عن المسموح. ارفع الملف من جديد عشان نكمّل، وكل رفع جديد بيتحسب استخدام ملف واحد.';

/** Same bypass list as the daily caps: test accounts named in the worker env. */
function isBypassed(env: Env, userId: string): boolean {
  return String(env.AI_CAP_BYPASS_USER_IDS || '')
    .split(',')
    .map(entry => entry.trim())
    .filter(Boolean)
    .includes(userId);
}

interface ReserveRow {
  ok?: boolean;
  code?: string;
  used?: number;
  limit?: number;
  already?: boolean;
}

async function callLedger(env: Env, fn: string, body: Record<string, unknown>): Promise<{ status: number; data: unknown } | null> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  try {
    const response = await fetch(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/${fn}`, {
      method: 'POST',
      headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    const data = await response.json().catch(() => null);
    return { status: response.status, data };
  } catch (error) {
    console.error('file-use ledger call threw', { fn, error });
    return null;
  }
}

/**
 * Reserves one file use, or claims one sub-step on an existing reservation
 * when maxSubsteps is set. Fails closed with a retryable 503 when the ledger
 * cannot be read — these are the expensive routes, and spending blind is how
 * the old bypass happened — except when the ledger function itself is not
 * deployed yet, where refusing everyone would break paid members for a
 * deploy-ordering window; that one case fails open, loudly.
 */
export async function reserveFileUse(
  env: Env,
  userId: string,
  useKey: string,
  source: string,
  options: { maxSubsteps?: number } = {},
): Promise<FileUseVerdict> {
  if (isBypassed(env, userId)) return { ok: true, used: null };
  const tier = await readMemberPlanTier(env, userId);
  const limit = tier ? FILE_USE_LIMITS[tier] : UNREADABLE_PLAN_FILE_LIMIT;
  const result = await callLedger(env, 'reserve_file_use', {
    p_user_id: userId,
    p_use_key: useKey,
    p_source: source,
    p_limit: limit,
    p_max_substeps: options.maxSubsteps ?? null,
  });
  if (!result) {
    console.error('file-use ledger unavailable, refusing the expensive request (fail-closed)', { user_id: userId, source });
    return { ok: false, status: 503, code: 'file_use_unavailable', message: FILE_USE_UNAVAILABLE_MESSAGE, used: null, limit, plan: tier };
  }
  if (result.status === 404) {
    // PGRST202: the function is not in the schema cache yet. The migration
    // and this worker ship minutes apart; paid members must not break in
    // between, and the generation cap still bounds the window.
    console.error('file-use ledger function missing, allowing until the migration lands (fail-open)', { user_id: userId, source });
    return { ok: true, used: null, limit, plan: tier };
  }
  if (result.status < 200 || result.status >= 300) {
    console.error('file-use ledger refused the call', { user_id: userId, source, status: result.status });
    return { ok: false, status: 503, code: 'file_use_unavailable', message: FILE_USE_UNAVAILABLE_MESSAGE, used: null, limit, plan: tier };
  }
  const row = (result.data || {}) as ReserveRow;
  if (row.ok) {
    return { ok: true, used: typeof row.used === 'number' ? row.used : null, limit, plan: tier, already: row.already === true };
  }
  if (row.code === 'file_use_expired' || row.code === 'file_use_substeps_exceeded') {
    return { ok: false, status: 429, code: row.code, message: FILE_USE_EXPIRED_MESSAGE, used: row.used ?? null, limit, plan: tier };
  }
  return {
    ok: false,
    status: 429,
    code: 'file_use_daily_limit',
    message: fileUseLimitMessage(tier, limit),
    used: typeof row.used === 'number' ? row.used : null,
    limit,
    plan: tier,
  };
}

/** Gives a use back after a server-observed failure. Best effort, never throws. */
export async function refundFileUse(env: Env, userId: string, useKey: string): Promise<void> {
  if (!useKey || isBypassed(env, userId)) return;
  const result = await callLedger(env, 'refund_file_use', { p_user_id: userId, p_use_key: useKey });
  if (!result || result.status < 200 || result.status >= 300) {
    console.error('file-use refund did not land', { user_id: userId, status: result?.status });
  }
}

/** A run key a client may present: bounded, printable, no surprises. */
export function validFileUseKey(value: string | null | undefined): string | null {
  const key = String(value || '').trim();
  return /^[A-Za-z0-9][A-Za-z0-9._-]{7,159}$/.test(key) ? key : null;
}
