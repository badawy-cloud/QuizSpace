import { supabase } from './supabaseClient';
import { createSingleFlight } from './singleFlight';

/**
 * Client for the unified account-security Edge Function: the same TOTP,
 * device sessions, number-matching approval, email-code fallback and
 * scheduled deletion the Flutter app uses. This browser keeps a stable
 * device id and, once trusted, the session token the server issued it.
 */

const DEVICE_KEY = 'qs_security_device_id';
const TOKEN_KEY = 'qs_security_session_token';

export interface SecurityChallenge {
  id: string;
  matchNumber: number;
  expiresAt: string;
}

export interface RegisterResult {
  twoFactorEnabled: boolean;
  trusted: boolean;
  needsVerification: boolean;
  challenge: SecurityChallenge | null;
  trustedRecent: boolean;
  emailAvailable: boolean;
  /** Another trusted device exists that could approve by number matching. */
  trustedDeviceAvailable: boolean;
  /** The one live verification channel: trusted-device approval or email code. */
  verificationChannel: 'approval' | 'email';
  deletion: { requested_at: string; delete_after: string } | null;
  notReady?: boolean;
  revoked?: boolean;
}

export interface DeviceSession {
  id: string;
  platform: string;
  device_name: string;
  ip_address: string | null;
  location: string | null;
  trusted: boolean;
  created_at: string;
  last_seen_at: string;
  current: boolean;
}

export interface PendingApproval {
  id: string;
  options: number[];
  requester_device_name: string;
  requester_platform: string;
  requester_ip: string | null;
  created_at: string;
  expires_at: string;
}

export class AccountSecurityError extends Error {
  code: string;
  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}

export function securityDeviceId(): string {
  let id = localStorage.getItem(DEVICE_KEY);
  if (!id) {
    id = `web-${crypto.randomUUID()}`;
    localStorage.setItem(DEVICE_KEY, id);
  }
  return id;
}

export function storedSessionToken(): string {
  return localStorage.getItem(TOKEN_KEY) || '';
}

function keepToken(token: unknown) {
  if (typeof token === 'string' && token) localStorage.setItem(TOKEN_KEY, token);
}

export function clearSecurityToken() {
  localStorage.removeItem(TOKEN_KEY);
}

function deviceName(): string {
  const ua = navigator.userAgent;
  const os = ua.includes('Win') ? 'Windows'
    : ua.includes('Mac') ? 'macOS'
    : ua.includes('Android') ? 'Android'
    : ua.includes('iPhone') || ua.includes('iPad') ? 'iOS'
    : ua.includes('Linux') ? 'Linux' : 'جهاز ويب';
  const browser = ua.includes('Edg/') ? 'Edge'
    : ua.includes('Chrome/') ? 'Chrome'
    : ua.includes('Safari/') ? 'Safari'
    : ua.includes('Firefox/') ? 'Firefox' : 'متصفح';
  return `${os} · ${browser}`;
}

async function call(action: string, extra: Record<string, unknown> = {}): Promise<any> {
  const { data: { session } } = await supabase.auth.getSession();
  if (!session?.access_token) throw new AccountSecurityError('unauthorized', 'سجّل الدخول مرة أخرى.');
  const base = (import.meta.env.VITE_SUPABASE_URL || '').replace(/\/+$/, '');
  const response = await fetch(`${base}/functions/v1/account-security`, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${session.access_token}`,
      apikey: import.meta.env.VITE_SUPABASE_ANON_KEY || '',
      'x-qs-auth': 'supabase',
    },
    body: JSON.stringify({
      action,
      device_id: securityDeviceId(),
      session_token: storedSessionToken(),
      ...extra,
    }),
  });
  const body = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new AccountSecurityError(
      typeof body?.code === 'string' ? body.code : 'server_error',
      typeof body?.error === 'string' ? body.error : 'حصلت مشكلة. حاول مرة أخرى.',
    );
  }
  keepToken(body?.session_token);
  return body;
}

/**
 * Heartbeat + gate check. Never throws for the not-yet-deployed server:
 * until the migration/function land, the site behaves exactly as before.
 */
// The heartbeat is asked for from the boot path, the visibility poll and the security settings page.
// Fired together they were six identical round trips in one page load. One read is in flight at a
// time, and a result younger than the poll interval is reused, so the heartbeat keeps its cadence
// without ever stacking up.
const registerFlights = createSingleFlight<RegisterResult>({ ttlMs: 20_000, failureBackoffMs: 5_000 });

export async function registerDeviceSession(force = false): Promise<RegisterResult> {
  // After an approval or a correct code the cached heartbeat result still
  // says needs_verification for up to its TTL, which left the confirmation
  // screen standing after the trusted device had already picked the number.
  if (force) registerFlights.invalidate('register');
  return registerFlights.get('register', () => registerDeviceSessionUncached());
}

async function registerDeviceSessionUncached(): Promise<RegisterResult> {
  try {
    const body = await call('register_session', {
      platform: 'web',
      device_name: deviceName(),
      user_agent: navigator.userAgent.slice(0, 300),
      location: Intl.DateTimeFormat().resolvedOptions().timeZone || '',
    });
    return {
      twoFactorEnabled: body.two_factor_enabled === true,
      trusted: body.trusted === true,
      needsVerification: body.needs_verification === true,
      challenge: body.challenge
        ? {
            id: String(body.challenge.id),
            matchNumber: Number(body.challenge.match_number),
            expiresAt: String(body.challenge.expires_at),
          }
        : null,
      trustedRecent: body.trusted_recent === true,
      emailAvailable: body.email_available === true,
      trustedDeviceAvailable: body.trusted_device_available !== false,
      verificationChannel: body.verification_channel === 'email' ? 'email' : 'approval',
      deletion: body.deletion ?? null,
    };
  } catch (error) {
    if (error instanceof AccountSecurityError && error.code === 'account_deleted') throw error;
    if (error instanceof AccountSecurityError && error.code === 'session_revoked') {
      // This installation was revoked from another device: drop its token
      // and rotate the device id so the next deliberate sign-in is fresh.
      clearSecurityToken();
      localStorage.setItem(DEVICE_KEY, `web-${crypto.randomUUID()}`);
      return {
        twoFactorEnabled: false, trusted: false, needsVerification: false,
        challenge: null, trustedRecent: false, emailAvailable: false,
        trustedDeviceAvailable: false, verificationChannel: 'email',
        deletion: null, revoked: true,
      };
    }
    return {
      twoFactorEnabled: false,
      trusted: true,
      needsVerification: false,
      challenge: null,
      trustedRecent: false,
      emailAvailable: false,
      trustedDeviceAvailable: true,
      verificationChannel: 'approval',
      deletion: null,
      notReady: true,
    };
  }
}

export async function verifySecurityCode(method: 'totp' | 'email', code: string, challengeId?: string) {
  return call('verify_code', { method, code, ...(challengeId ? { challenge_id: challengeId } : {}) });
}

export async function requestEmailCode(): Promise<{ challengeId: string; expiresAt: string }> {
  const body = await call('request_email_code');
  return { challengeId: String(body.challenge_id), expiresAt: String(body.expires_at) };
}

/** Switch the one live channel back to trusted-device approval (expires any email code). */
export async function requestApproval(): Promise<{ challenge: SecurityChallenge; trustedRecent: boolean }> {
  const body = await call('request_approval');
  return {
    challenge: {
      id: String(body.challenge.id),
      matchNumber: Number(body.challenge.match_number),
      expiresAt: String(body.challenge.expires_at),
    },
    trustedRecent: body.trusted_recent === true,
  };
}

export async function pollApproval(challengeId: string): Promise<string> {
  const body = await call('poll_challenge', { challenge_id: challengeId });
  return String(body.status || 'pending');
}

export async function pendingApprovals(): Promise<{ approvals: PendingApproval[]; deletion: RegisterResult['deletion'] }> {
  const body = await call('pending_approvals');
  return { approvals: (body.approvals ?? []) as PendingApproval[], deletion: body.deletion ?? null };
}

export async function resolveApproval(challengeId: string, selectedNumber?: number, deny = false) {
  return call('resolve_approval', {
    challenge_id: challengeId,
    ...(deny ? { deny: true } : { selected_number: selectedNumber }),
  });
}

export async function listDeviceSessions(): Promise<{
  sessions: DeviceSession[];
  twoFactorEnabled: boolean;
  recoveryCodesLeft: number;
  deletion: RegisterResult['deletion'];
}> {
  const body = await call('sessions');
  return {
    sessions: (body.sessions ?? []) as DeviceSession[],
    twoFactorEnabled: body.two_factor_enabled === true,
    recoveryCodesLeft: Number(body.recovery_codes_left ?? 0),
    deletion: body.deletion ?? null,
  };
}

export async function revokeDeviceSession(sessionId: string) {
  return call('revoke_session', { session_id: sessionId });
}

export async function revokeOtherSessions() {
  return call('revoke_others');
}

export async function totpEnrollStart(): Promise<{ secret: string; otpauthUrl: string }> {
  const body = await call('totp_enroll_start');
  return { secret: String(body.secret), otpauthUrl: String(body.otpauth_url) };
}

export async function totpEnrollConfirm(code: string): Promise<string[]> {
  const body = await call('totp_enroll_confirm', { code });
  return (body.recovery_codes ?? []) as string[];
}

export async function totpDisable(code: string) {
  return call('totp_disable', { code });
}

export async function recoveryRegenerate(code: string): Promise<string[]> {
  const body = await call('recovery_regenerate', { code });
  return (body.recovery_codes ?? []) as string[];
}

export async function requestAccountDeletion(confirmEmail: string, code?: string): Promise<string> {
  const body = await call('deletion_request', { confirm_email: confirmEmail, ...(code ? { code } : {}) });
  return String(body.delete_after);
}

export async function cancelAccountDeletion() {
  return call('deletion_cancel');
}
