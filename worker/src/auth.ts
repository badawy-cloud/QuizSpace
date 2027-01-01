import type { Env } from './platform';
import { fetchWithTimeout } from './services/fetchTimeout';

type MobileBootstrap = {
  app_user_uid?: string;
  profile?: { user?: Record<string, unknown> };
};

export class SupabaseConfigurationError extends Error {
  constructor() {
    super('Supabase is not configured for this Worker.');
    this.name = 'SupabaseConfigurationError';
  }
}

export async function getMobileBootstrap(request: Request, env: Env): Promise<MobileBootstrap | null> {
  const authorization = request.headers.get('Authorization');
  if (!authorization?.startsWith('Bearer ') || env.SUPABASE_URL.includes('placeholder')) return null;
  // The session function refuses a member who has two-factor on unless the call
  // names this device and its session, so the handshake the app sent us travels
  // with the bootstrap. Without it the worker resolved a signed-in member as a
  // guest and answered his Cosmo question with "Sign in to create quizzes or chat
  // with Cosmo" (Youssef, 22 Dec 12:17). The app attaches these headers to every
  // worker call; see attachWorkerDeviceHeaders in mobile_flutter.
  const deviceId = (request.headers.get('x-qs-device-id') || '').trim().slice(0, 128);
  const deviceSessionToken = (request.headers.get('x-qs-device-token') || '').trim().slice(0, 256);
  try {
    const response = await fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/functions/v1/mobile-firebase-session-v2`, {
      method: 'POST',
      headers: {
        apikey: env.SUPABASE_ANON_KEY,
        Authorization: authorization,
        'Content-Type': 'application/json',
        Accept: 'application/json',
      },
      body: JSON.stringify({
        action: 'bootstrap',
        ...(deviceId ? { device_id: deviceId } : {}),
        ...(deviceSessionToken ? { device_session_token: deviceSessionToken } : {}),
      }),
    }, 10_000);
    if (!response.ok) return null;
    const payload = await response.json() as MobileBootstrap;
    return payload && typeof payload === 'object' ? payload : null;
  } catch {
    return null;
  }
}

/**
 * An email/password account whose address was never confirmed must not be
 * treated as signed in by the worker: the web shell signs such a session out
 * locally, but a raw token still reached Cosmo unmetered. OAuth identities
 * arrive confirmed by their provider and are unaffected.
 */
export function isUnconfirmedEmailIdentity(user: Record<string, unknown> | null | undefined): boolean {
  if (!user || user.email_confirmed_at) return false;
  const meta = user.app_metadata as Record<string, unknown> | undefined;
  const identities = Array.isArray(user.identities) ? user.identities as Array<Record<string, unknown>> : [];
  return meta?.provider === 'email' || identities.some((identity) => identity.provider === 'email');
}

export async function getUserId(request: Request, env: Env): Promise<string | null> {
  const authorization = request.headers.get('Authorization');
  if (!authorization?.startsWith('Bearer ')) return null;
  if (env.SUPABASE_URL.includes('placeholder')) throw new SupabaseConfigurationError();
  const response = await fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/auth/v1/user`, {
    headers: { apikey: env.SUPABASE_ANON_KEY, Authorization: authorization },
  }, 10_000);
  if (response.ok) {
    const user = await response.json() as { id?: unknown } & Record<string, unknown>;
    if (isUnconfirmedEmailIdentity(user)) return null;
    return typeof user?.id === 'string' ? user.id : null;
  }
  const mobile = await getMobileBootstrap(request, env);
  return typeof mobile?.app_user_uid === 'string' ? mobile.app_user_uid : null;
}

/**
 * Reads the caller's own membership row. `ok: false` means the read itself failed, which is a
 * different thing from "this account is not paid" and must not be reported as one.
 */
export async function readAccountProfile(
  request: Request,
  env: Env,
  userId: string | null,
): Promise<{ ok: boolean; profile: Record<string, unknown> | null }> {
  if (!userId || userId === 'guest' || userId === 'placeholder-user') return { ok: true, profile: null };
  const authorization = request.headers.get('Authorization') || '';
  try {
    const url = `${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/users?uid=eq.${encodeURIComponent(userId)}&select=is_premium,is_lifetime,is_founder,renewal_date,plan_id,plan_name&limit=1`;
    const response = await fetchWithTimeout(url, { headers: { apikey: env.SUPABASE_ANON_KEY, Authorization: authorization } }, 10_000);
    if (response.ok) {
      const rows = await response.json() as Array<Record<string, unknown>>;
      return { ok: true, profile: rows[0] ?? null };
    }
  } catch {
    // Firebase tokens are not Supabase Auth JWTs; use the verified mobile bridge.
  }
  const mobile = await getMobileBootstrap(request, env);
  const profile = mobile?.profile?.user;
  if (profile && typeof profile === 'object') return { ok: true, profile };
  return { ok: false, profile: null };
}

export async function getAccountProfile(request: Request, env: Env, userId: string | null): Promise<Record<string, unknown> | null> {
  return (await readAccountProfile(request, env, userId)).profile;
}

export function isEffectivePaidMembership(profile: Record<string, unknown> | null, now = Date.now()): boolean {
  if (!profile || profile.is_premium !== true) return false;
  if (profile.is_lifetime === true || profile.is_founder === true) return true;
  // A missing renewal date used to mean "paid forever": any row with is_premium true and no date
  // granted the whole paid product without being lifetime or founder. Only those two flags are
  // permanent; everything else has to carry a date that is still in the future.
  if (typeof profile.renewal_date !== 'string' || !profile.renewal_date.trim()) return false;
  const expiry = Date.parse(String(profile.renewal_date));
  return Number.isFinite(expiry) && expiry > now;
}

/** Gold or Diamond only (Silver and unrecognised plans are excluded). Server-verified from the profile row. */
export function isGoldOrDiamondMembership(profile: Record<string, unknown> | null, now = Date.now()): boolean {
  if (!isEffectivePaidMembership(profile, now)) return false;
  const planId = String(profile?.plan_id || '').trim().toLowerCase();
  const planName = String(profile?.plan_name || '').trim().toLowerCase();
  return planId === 'gold' || planId === 'diamond' || /gold|diamond|الذهبي|الماسي/.test(planName);
}

export async function hasGoldOrDiamondAccess(request: Request, env: Env, userId: string | null): Promise<boolean> {
  return isGoldOrDiamondMembership(await getAccountProfile(request, env, userId));
}

export type AccountReasoningEffort = 'low' | 'medium' | 'high';

const EFFORT_RANK: Record<AccountReasoningEffort, number> = { low: 0, medium: 1, high: 2 };

/** Highest effort the server-verified membership unlocks. A live free trial counts like Gold. */
export function maxAccountReasoningEffort(
  profile: Record<string, unknown> | null,
  now = Date.now(),
): AccountReasoningEffort {
  if (!isEffectivePaidMembership(profile, now)) return 'low';
  const planId = String(profile?.plan_id || '').trim().toLowerCase();
  const planName = String(profile?.plan_name || '').trim().toLowerCase();
  if (planId === 'diamond' || /diamond|الماسي|الماسية/.test(planName)) return 'high';
  // A live free trial is capped like Gold (medium and low); high stays locked.
  if (planId.startsWith('trial') || /تجريب|trial/.test(planName)) return 'medium';
  if (planId === 'gold' || /gold|الذهبي|الذهبية/.test(planName)) return 'medium';
  // Silver and unrecognised plans cannot unlock medium or high reasoning.
  return 'low';
}

/**
 * Resolve the model budget from server-verified membership. The client may ask for a lower
 * (or equal) level than its plan allows; anything above the plan is clamped, never trusted.
 */
export function resolveAccountReasoningEffort(
  profile: Record<string, unknown> | null,
  now = Date.now(),
  requested?: unknown,
): AccountReasoningEffort {
  const allowed = maxAccountReasoningEffort(profile, now);
  const want = typeof requested === 'string' ? requested.trim().toLowerCase() : '';
  if (want in EFFORT_RANK && EFFORT_RANK[want as AccountReasoningEffort] <= EFFORT_RANK[allowed]) {
    return want as AccountReasoningEffort;
  }
  return allowed;
}

export async function getAccountReasoningEffort(request: Request, env: Env, userId: string | null, requested?: unknown): Promise<AccountReasoningEffort> {
  if (!userId || userId === 'guest' || userId === 'placeholder-user') return 'low';
  return resolveAccountReasoningEffort(await getAccountProfile(request, env, userId), Date.now(), requested);
}

export type PaidMembershipVerdict = 'paid' | 'not_paid' | 'unverified';

/**
 * The one membership decision in the worker. `unverified` is its own answer because a paying
 * customer whose plan row cannot be read must be told to try again, not to pay again.
 */
export async function getPaidMembershipVerdict(
  request: Request,
  env: Env,
  userId: string | null,
): Promise<PaidMembershipVerdict> {
  if (!userId || userId === 'guest' || userId === 'placeholder-user') return 'not_paid';
  const read = await readAccountProfile(request, env, userId);
  if (!read.ok) return 'unverified';
  return isEffectivePaidMembership(read.profile) ? 'paid' : 'not_paid';
}

/** Kept for the existing explain guard, and defined by the verdict above so the two cannot disagree. */
export async function hasPaidCosmoAccess(request: Request, env: Env, userId: string | null): Promise<boolean> {
  return (await getPaidMembershipVerdict(request, env, userId)) === 'paid';
}

export async function getCosmoAccountContext(request: Request, env: Env, userId: string | null): Promise<string> {
  if (!userId || userId === 'guest' || env.SUPABASE_URL.includes('placeholder')) {
    return 'حالة الحساب الموثقة: زائر أو لا توجد جلسة موثقة. لا تفترض وجود باقة أو صلاحيات.';
  }
  const profile = await getAccountProfile(request, env, userId);
  if (!profile) return 'حالة الحساب الموثقة: تعذر قراءة ملف العضوية الآن. لا تخمّن الباقة ولا حالة الحساب.';
  return `حالة الحساب الموثقة من الخادم: المستخدم الحالي فقط. العضوية المفعلة: ${isEffectivePaidMembership(profile) ? 'نعم' : 'لا'}؛ اسم الباقة: ${profile.plan_name || 'مجانية أو غير محددة'}؛ مستوى reasoning المسموح: ${resolveAccountReasoningEffort(profile)}. لا توجد لك أي صلاحية لتغيير هذه القيم.`;
}
