// Unified account security: one door for web (Supabase Auth token) and app
// (Firebase ID token), resolving both to the same Quiz Space uid. Owns TOTP
// enrollment/verification, device sessions, number-matching login approval,
// email-code fallback, scheduled account deletion and the app's Drive-backup
// snapshot/restore. All state lives in service-role-only qs_* tables
// (migration 20261220120000); codes and tokens are stored hashed, the TOTP
// secret AES-GCM encrypted, and nothing secret is logged or returned twice.
import { createClient, type SupabaseClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { decodeProtectedHeader, importX509, jwtVerify, type JWTPayload } from "https://esm.sh/jose@5.10.0";
import {
  base32Encode,
  CHALLENGE_TTL_MS,
  DELETION_GRACE_MS,
  EMAIL_CODE_TTL_MS,
  generateRecoveryCodes,
  matchOptions,
  MAX_CHALLENGE_ATTEMPTS,
  normalizeRecoveryCode,
  randomBytes,
  randomInt,
  randomToken,
  sha256Hex,
  timingSafeEqual,
  verifyTotp,
} from "../_shared/securityCore.ts";
import {
  buildApprovalFcmMessage,
  readFcmServiceAccount,
  selectTrustedApprovalTokens,
  sendFcmMessages,
  validatePushTokenRegistration,
  type DeviceTokenRow,
} from "../_shared/fcmPush.ts";

type Ctx = { client: SupabaseClient; url: string; firebaseProjectId: string };
type Identity = {
  uid: string;
  email: string;
  provider: "supabase" | "firebase";
  authSessionId: string | null;
  /// Which sign-in this token belongs to: the Supabase session id, or the
  /// Firebase auth_time. A challenge is tied to this, not to an app open.
  signInKey: string | null;
};
type Row = Record<string, unknown>;

const EMAIL_FROM = "Quiz Space <noreply@quiz-space.live>";

function response(body: Row, status = 200): Response {
  return new Response(status === 204 ? null : JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-qs-auth, x-cron-secret",
      "Access-Control-Allow-Methods": "POST, OPTIONS",
    },
  });
}

function fail(code: string, status: number, message: string): Response {
  return response({ error: message, code }, status);
}

function str(value: unknown, max: number): string {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

function createContext(): Ctx {
  const url = Deno.env.get("SUPABASE_URL")?.trim();
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim();
  if (!url || !serviceRoleKey) throw new Error("server_configuration_missing");
  return {
    client: createClient(url, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } }),
    url: url.replace(/\/+$/, ""),
    firebaseProjectId: (Deno.env.get("FIREBASE_PROJECT_ID")?.trim() || "quiz--space").slice(0, 128),
  };
}

// ---- identity: Supabase JWT (web) or Firebase JWT (app) -> same uid ----

let certCache: { expiresAt: number; certificates: Record<string, string> } | null = null;

async function verifyFirebase(token: string, projectId: string): Promise<JWTPayload & { email?: string }> {
  const header = decodeProtectedHeader(token);
  if (header.alg !== "RS256" || typeof header.kid !== "string") throw new Error("unauthorized");
  if (!certCache || certCache.expiresAt < Date.now() + 30_000) {
    const fetched = await fetch(
      "https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com",
      { headers: { Accept: "application/json" }, signal: AbortSignal.timeout(8_000) },
    );
    if (!fetched.ok) throw new Error("unauthorized");
    const maxAge = Number(fetched.headers.get("cache-control")?.match(/max-age=(\d+)/i)?.[1] ?? "300");
    certCache = {
      certificates: await fetched.json() as Record<string, string>,
      expiresAt: Date.now() + Math.max(60, Math.min(maxAge, 3_600)) * 1_000,
    };
  }
  const certificate = certCache.certificates[header.kid];
  if (!certificate) throw new Error("unauthorized");
  const verified = await jwtVerify(token, await importX509(certificate, "RS256"), {
    algorithms: ["RS256"],
    issuer: `https://securetoken.google.com/${projectId}`,
    audience: projectId,
    clockTolerance: 10,
  });
  return verified.payload as JWTPayload & { email?: string; email_verified?: boolean; name?: string; picture?: string };
}

async function resolveIdentity(ctx: Ctx, request: Request): Promise<Identity> {
  const header = request.headers.get("Authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7).trim() : "";
  if (token.length < 40 || token.length > 16_384) throw new Error("unauthorized");
  const hinted = request.headers.get("x-qs-auth");

  const trySupabase = async (): Promise<Identity | null> => {
    const { data, error } = await ctx.client.auth.getUser(token);
    if (error || !data.user) return null;
    let authSessionId: string | null = null;
    try {
      const payload = JSON.parse(atob(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))) as Row;
      if (typeof payload.session_id === "string") authSessionId = payload.session_id;
    } catch { /* claim is a convenience, not a requirement */ }
    return {
      uid: data.user.id,
      email: (data.user.email ?? "").toLowerCase(),
      provider: "supabase",
      authSessionId,
      signInKey: authSessionId,
    };
  };

  const tryFirebase = async (): Promise<Identity | null> => {
    try {
      const claims = await verifyFirebase(token, ctx.firebaseProjectId) as Row;
      const email = str(claims.email, 320).toLowerCase();
      const firebaseUid = str(claims.user_id ?? claims.sub, 256);
      if (!firebaseUid || !email || claims.email_verified !== true) return null;
      const { data, error } = await ctx.client.rpc("resolve_mobile_firebase_identity", {
        p_firebase_project_id: ctx.firebaseProjectId,
        p_firebase_uid: firebaseUid,
        p_verified_email: email,
        p_name: str(claims.name, 160),
        p_photo_url: str(claims.picture, 2048),
      });
      if (error) return null;
      const row = (Array.isArray(data) ? data[0] : data) as Row | null;
      const uid = str(row?.app_user_uid, 256);
      const authTime = Number(claims.auth_time);
      return uid
        ? {
          uid,
          email,
          provider: "firebase",
          authSessionId: null,
          signInKey: Number.isFinite(authTime) && authTime > 0 ? `fb:${authTime}` : null,
        }
        : null;
    } catch {
      return null;
    }
  };

  const identity = hinted === "firebase"
    ? (await tryFirebase()) ?? (await trySupabase())
    : (await trySupabase()) ?? (await tryFirebase());
  if (!identity) throw new Error("unauthorized");
  if (!identity.email) {
    const { data } = await ctx.client.from("users").select("email").eq("uid", identity.uid).maybeSingle();
    identity.email = str((data as Row | null)?.email, 320).toLowerCase();
  }
  return identity;
}

// ---- TOTP secret encryption (AES-GCM; key only in this function's env) ----

async function encryptionKey(): Promise<CryptoKey> {
  const material = Deno.env.get("ACCOUNT_SECURITY_ENCRYPTION_KEY")?.trim() ||
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")?.trim() || "";
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(`qs-totp:${material}`));
  return crypto.subtle.importKey("raw", digest, { name: "AES-GCM" }, false, ["encrypt", "decrypt"]);
}

function toBase64(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes));
}

function fromBase64(text: string): Uint8Array {
  return Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
}

async function encryptSecret(plain: string): Promise<string> {
  const iv = randomBytes(12);
  const cipher = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv: iv as BufferSource }, await encryptionKey(), new TextEncoder().encode(plain)),
  );
  return `${toBase64(iv)}.${toBase64(cipher)}`;
}

async function decryptSecret(stored: string): Promise<string> {
  const [iv, cipher] = stored.split(".");
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: fromBase64(iv) as BufferSource },
    await encryptionKey(),
    fromBase64(cipher) as BufferSource,
  );
  return new TextDecoder().decode(plain);
}

// ---- shared state helpers ----

async function securityRow(ctx: Ctx, uid: string): Promise<Row | null> {
  const { data, error } = await ctx.client
    .from("qs_account_security").select("*").eq("user_id", uid).maybeSingle();
  if (error) throw new Error("security_not_ready");
  return (data as Row | null) ?? null;
}

async function deviceSession(ctx: Ctx, uid: string, deviceId: string): Promise<Row | null> {
  if (!deviceId) return null;
  const { data, error } = await ctx.client
    .from("qs_device_sessions").select("*").eq("user_id", uid).eq("device_id", deviceId).maybeSingle();
  if (error) throw new Error("security_not_ready");
  return (data as Row | null) ?? null;
}

async function tokenMatches(session: Row | null, token: string): Promise<boolean> {
  if (!session || !token || typeof session.session_token_hash !== "string") return false;
  return timingSafeEqual(session.session_token_hash, await sha256Hex(token));
}

function isTrusted(session: Row | null): boolean {
  return Boolean(session && session.trusted === true && !session.revoked_at);
}

async function issueToken(ctx: Ctx, sessionId: string, signInKey: string | null = null): Promise<string> {
  const token = randomToken();
  await ctx.client.from("qs_device_sessions")
    .update({
      session_token_hash: await sha256Hex(token),
      trusted: true,
      revoked_at: null,
      last_seen_at: new Date().toISOString(),
      // The sign-in this trust was granted for. A later app open carries the
      // same key and is not challenged again; a fresh sign-in carries a new
      // one and is (Youssef, 22 Dec 12:30).
      ...(signInKey ? { trusted_sign_in: signInKey } : {}),
    })
    .eq("id", sessionId);
  return token;
}

async function deletionState(ctx: Ctx, uid: string): Promise<Row | null> {
  const { data } = await ctx.client
    .from("qs_account_deletion_requests").select("*").eq("user_id", uid).maybeSingle();
  const row = data as Row | null;
  if (!row || row.status !== "scheduled") return null;
  return { requested_at: row.requested_at, delete_after: row.delete_after };
}

async function recentChallengeCount(ctx: Ctx, uid: string, kind: string): Promise<number> {
  const since = new Date(Date.now() - 60 * 60_000).toISOString();
  const { count } = await ctx.client
    .from("qs_login_challenges").select("id", { count: "exact", head: true })
    .eq("user_id", uid).eq("kind", kind).gte("created_at", since);
  return count ?? 0;
}

async function recordFailure(ctx: Ctx, uid: string): Promise<void> {
  const row = await securityRow(ctx, uid);
  const attempts = Number(row?.failed_attempts ?? 0) + 1;
  const patch: Row = { failed_attempts: attempts, updated_at: new Date().toISOString() };
  if (attempts >= MAX_CHALLENGE_ATTEMPTS) {
    patch.locked_until = new Date(Date.now() + 15 * 60_000).toISOString();
    patch.failed_attempts = 0;
  }
  await ctx.client.from("qs_account_security").upsert({ user_id: uid, ...patch }, { onConflict: "user_id" });
}

async function clearFailures(ctx: Ctx, uid: string): Promise<void> {
  await ctx.client.from("qs_account_security")
    .update({ failed_attempts: 0, locked_until: null, updated_at: new Date().toISOString() })
    .eq("user_id", uid);
}

function locked(row: Row | null): boolean {
  return Boolean(row?.locked_until && new Date(String(row.locked_until)).getTime() > Date.now());
}

/** Verifies a TOTP or recovery code against the enrolled secret. */
async function verifySecondFactor(ctx: Ctx, uid: string, code: string): Promise<boolean> {
  const row = await securityRow(ctx, uid);
  if (!row || row.totp_enabled !== true || typeof row.totp_secret_enc !== "string") return false;
  const clean = code.replace(/\s/g, "");
  if (/^\d{6}$/.test(clean)) {
    return verifyTotp(await decryptSecret(row.totp_secret_enc), clean);
  }
  const hashes = Array.isArray(row.recovery_code_hashes) ? row.recovery_code_hashes as string[] : [];
  const candidate = await sha256Hex(normalizeRecoveryCode(clean));
  const index = hashes.findIndex((hash) => timingSafeEqual(hash, candidate));
  if (index < 0) return false;
  hashes.splice(index, 1); // one-time: burn it
  await ctx.client.from("qs_account_security")
    .update({ recovery_code_hashes: hashes, updated_at: new Date().toISOString() }).eq("user_id", uid);
  return true;
}

async function trustSession(ctx: Ctx, identity: Identity, session: Row): Promise<string> {
  await ctx.client.from("qs_login_challenges")
    .update({ status: "consumed", resolved_at: new Date().toISOString() })
    .eq("device_session_id", session.id).eq("status", "pending");
  await clearFailures(ctx, identity.uid);
  return issueToken(ctx, String(session.id), identity.signInKey);
}

function clientIp(request: Request): string {
  const forwarded = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  return (request.headers.get("cf-connecting-ip") || forwarded || "").slice(0, 64);
}


// One verification channel at a time (Youssef, 23 Dec): either the trusted
// device approves by number matching, or an email code is sent - never both
// together. Picking one channel expires the other channel's pending
// challenge for this session, and each channel is rate limited on its own.
const CHANNEL_COOLDOWN_MS = 60_000;
const CHANNEL_HOURLY_LIMIT = 5;

async function otherTrustedDevice(ctx: Ctx, uid: string, sessionId: string): Promise<{ exists: boolean; recent: boolean }> {
  const { data } = await ctx.client.from("qs_device_sessions")
    .select("last_seen_at").eq("user_id", uid).eq("trusted", true)
    .is("revoked_at", null).neq("id", sessionId)
    .order("last_seen_at", { ascending: false }).limit(1);
  const last = (data as Row[] | null)?.[0]?.last_seen_at;
  return {
    exists: Boolean(last),
    recent: Boolean(last && Date.now() - new Date(String(last)).getTime() < 10 * 60_000),
  };
}

async function expirePendingChannel(ctx: Ctx, sessionId: string, kind: string): Promise<void> {
  await ctx.client.from("qs_login_challenges")
    .update({ status: "expired", resolved_at: new Date().toISOString() })
    .eq("device_session_id", sessionId).eq("kind", kind).eq("status", "pending");
}

/** Seconds until this channel may send again, or 0 when it may send now. */
async function channelCooldownLeft(ctx: Ctx, uid: string, kind: string): Promise<number> {
  const { data } = await ctx.client.from("qs_login_challenges")
    .select("created_at").eq("user_id", uid).eq("kind", kind)
    .order("created_at", { ascending: false }).limit(1);
  const last = (data as Row[] | null)?.[0]?.created_at;
  if (!last) return 0;
  const left = CHANNEL_COOLDOWN_MS - (Date.now() - new Date(String(last)).getTime());
  return left > 0 ? Math.ceil(left / 1000) : 0;
}

/**
 * The approval request lands in the account's notifications and, so it
 * appears even with the app fully closed/killed (Youssef, 31 Dec), as a
 * high-priority FCM push to the tokens bound to currently-trusted device
 * sessions - never the requesting device, never an unbound legacy token.
 * The payload carries the challenge id only, never the match number.
 * Best-effort throughout: a lost push must not block sign-in, and the
 * trusted device's 15s approval poll remains the fallback. The generic
 * dispatch-notification-push path skips device FCM for type "security" so
 * this targeted send is the only device push and cannot leak to the
 * requesting phone through the untargeted notification trigger.
 */
async function notifyApprovalRequest(
  ctx: Ctx,
  uid: string,
  challenge: Row,
  requesterDeviceId: string,
): Promise<void> {
  const deviceName = str(challenge.requester_device_name, 120) || "جهاز جديد";
  try {
    await ctx.client.rpc("send_app_notification", {
      p_user_id: uid,
      p_type: "security",
      p_title: "محاولة تسجيل دخول جديدة",
      p_body: `جهاز «${deviceName}» بيحاول يدخل حسابك. افتح Quiz Space على جهازك الموثوق واختار الرقم الظاهر على شاشته عشان توافق، أو ارفض لو مش أنت.`,
      p_sender_name: "Quiz Space",
    });
  } catch { /* inbox notice only; the push and the poll still stand */ }
  try {
    const account = readFcmServiceAccount();
    if (!account) return; // FCM_SERVICE_ACCOUNT_JSON not configured yet
    const { data: trustedRows } = await ctx.client.from("qs_device_sessions")
      .select("device_id").eq("user_id", uid).eq("trusted", true)
      .is("revoked_at", null).neq("id", String(challenge.device_session_id));
    const trustedDeviceIds = ((trustedRows as Row[] | null) ?? [])
      .map((row) => str(row.device_id, 128)).filter(Boolean);
    if (!trustedDeviceIds.length) return;
    const { data: tokenRows, error } = await ctx.client.from("device_tokens")
      .select("id, token, security_device_id, platform")
      .eq("user_id", uid).in("security_device_id", trustedDeviceIds)
      .order("last_seen_at", { ascending: false }).limit(20);
    if (error) return; // binding column not migrated yet: poll fallback only
    const targets = selectTrustedApprovalTokens(
      ((tokenRows as Row[] | null) ?? []) as unknown as DeviceTokenRow[],
      trustedDeviceIds,
      requesterDeviceId,
    );
    if (!targets.length) return;
    const result = await sendFcmMessages(account, targets, (row) =>
      buildApprovalFcmMessage({
        token: row.token,
        challengeId: String(challenge.id),
        requesterDeviceName: deviceName,
        expiresAt: String(challenge.expires_at),
      }));
    if (result.deadIds.length) {
      await ctx.client.from("device_tokens").delete().in("id", result.deadIds);
    }
    if (result.sentIds.length) {
      await ctx.client.from("device_tokens")
        .update({ last_seen_at: new Date().toISOString() }).in("id", result.sentIds);
    }
    if (result.failed) console.warn("approval push failures", result.failed);
  } catch {
    console.warn("approval push failed");
  }
}

/**
 * Binds this installation's FCM token to its device session. The session
 * need not be trusted yet (a phone that has just passed verification must
 * not miss registration), because approval eligibility is re-checked
 * against the session's trusted flag at send time and the requesting
 * device is always excluded.
 */
async function registerPushToken(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const found = await requireSession(ctx, identity, body);
  if (found instanceof Response) return found;
  const registration = validatePushTokenRegistration(body);
  if (!registration) return fail("device_token_invalid", 400, "تعذر تسجيل إشعارات هذا الجهاز.");
  const { error } = await ctx.client.from("device_tokens").upsert({
    user_id: identity.uid,
    token: registration.token,
    platform: registration.platform,
    security_device_id: str(found.session.device_id, 128),
    last_seen_at: new Date().toISOString(),
  }, { onConflict: "token" });
  if (error) throw new Error("security_not_ready");
  return response({ registered: true, trusted: isTrusted(found.session) });
}

async function unregisterPushToken(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const registration = validatePushTokenRegistration(
    { token: body.token, platform: body.platform ?? "android" },
  );
  if (!registration) return fail("device_token_invalid", 400, "تعذر إلغاء إشعارات هذا الجهاز.");
  await ctx.client.from("device_tokens").delete()
    .eq("token", registration.token).eq("user_id", identity.uid);
  return response({ unregistered: true });
}

// ---- actions ----

async function registerSession(ctx: Ctx, identity: Identity, request: Request, body: Row): Promise<Response> {
  const deviceId = str(body.device_id, 128);
  if (!deviceId) return fail("device_missing", 400, "تعذر التعرف على الجهاز.");
  const platform = ["web", "android", "ios"].includes(str(body.platform, 16)) ? str(body.platform, 16) : "web";
  const deviceName = str(body.device_name, 120) || (platform === "web" ? "متصفح ويب" : "تطبيق Quiz Space");
  const presentedToken = str(body.session_token, 256);

  const deletion = await deletionState(ctx, identity.uid);
  if (deletion && new Date(String(deletion.delete_after)).getTime() <= Date.now()) {
    await processDeletion(ctx, identity.uid);
    return fail("account_deleted", 410, "تم حذف هذا الحساب نهائيًا بعد انتهاء مهلة التراجع.");
  }

  const security = await securityRow(ctx, identity.uid);
  const twoFactor = security?.totp_enabled === true;
  let session = await deviceSession(ctx, identity.uid, deviceId);
  const presentedValid = await tokenMatches(session, presentedToken);
  const now = new Date().toISOString();
  let issuedToken: string | null = null;

  if (!session) {
    const { data, error } = await ctx.client.from("qs_device_sessions").insert({
      user_id: identity.uid,
      device_id: deviceId,
      platform,
      device_name: deviceName,
      user_agent: str(body.user_agent, 300) || null,
      ip_address: clientIp(request) || null,
      location: str(body.location, 120) || null,
      auth_session_id: identity.authSessionId,
      trusted: !twoFactor,
      last_seen_at: now,
    }).select("*").single();
    if (error) throw new Error("security_not_ready");
    session = data as Row;
    if (!twoFactor) issuedToken = await issueToken(ctx, String(session.id), identity.signInKey);
  } else {
    const wasRevoked = Boolean(session.revoked_at);
    const patch: Row = {
      platform,
      device_name: deviceName,
      user_agent: str(body.user_agent, 300) || session.user_agent || null,
      ip_address: clientIp(request) || session.ip_address || null,
      location: str(body.location, 120) || session.location || null,
      auth_session_id: identity.authSessionId ?? session.auth_session_id ?? null,
      last_seen_at: now,
    };
    if (wasRevoked) {
      // Revocation must stick: this installation signs out and rotates its
      // device id, so a deliberate fresh sign-in registers as a new device
      // while a still-logged-in revoked device cannot resurrect itself.
      return fail("session_revoked", 401, "تم إنهاء جلسة هذا الجهاز. سجّل الدخول مرة أخرى.");
    }
    await ctx.client.from("qs_device_sessions").update(patch).eq("id", session.id);
    session = { ...session, ...patch };
    if (!twoFactor && !presentedValid) issuedToken = await issueToken(ctx, String(session.id), identity.signInKey);
  }

  // Two-factor is asked when a member signs in, not every time he opens the
  // app (Youssef, 22 Dec 12:30). A device that was trusted during this same
  // sign-in stays trusted; a new sign-in, a new device or a revoked one still
  // has to prove itself. Before this, the presented token decided it, so a
  // device whose token had been rotated - or a 2FA device that never got one -
  // was challenged on every open.
  const signedInFresh = twoFactor &&
    identity.signInKey !== null &&
    String(session.trusted_sign_in ?? "") !== identity.signInKey;
  const trustedNow = isTrusted(session) && !signedInFresh;
  const base: Row = {
    two_factor_enabled: twoFactor,
    trusted: trustedNow,
    needs_verification: twoFactor && !trustedNow,
    session_id: session.id,
    deletion,
    email_available: Boolean(Deno.env.get("RESEND_API_KEY")?.trim() && identity.email),
    ...(issuedToken ? { session_token: issuedToken } : {}),
  };
  if (!base.needs_verification) return response(base);

  // No other trusted device (app deleted and reinstalled, nothing signed in
  // elsewhere): there is nobody to approve by number, so do not mint an
  // approval challenge nobody can answer. The one channel left is the
  // email code; the client offers it (and TOTP) instead.
  const otherTrusted = await otherTrustedDevice(ctx, identity.uid, String(session.id));
  if (!otherTrusted.exists) {
    return response({
      ...base,
      trusted_device_available: false,
      trusted_recent: false,
      verification_channel: "email",
      challenge: null,
    });
  }

  // Approval is the live channel now: a pending email code for this session
  // dies, so the two channels never run together (one channel at a time).
  await expirePendingChannel(ctx, String(session.id), "email");
  // Number-matching approval challenge, reused while still fresh so polling
  // clients do not mint a new number every heartbeat.
  const { data: existing } = await ctx.client.from("qs_login_challenges").select("*")
    .eq("device_session_id", session.id).eq("kind", "approval").eq("status", "pending")
    .gt("expires_at", now).order("created_at", { ascending: false }).limit(1);
  let challenge = (existing as Row[] | null)?.[0] ?? null;
  if (!challenge) {
    if (await recentChallengeCount(ctx, identity.uid, "approval") >= CHANNEL_HOURLY_LIMIT) {
      return response({ ...base, challenge: null, rate_limited: true });
    }
    const matchNumber = randomInt(10, 99);
    const { data, error } = await ctx.client.from("qs_login_challenges").insert({
      user_id: identity.uid,
      device_session_id: session.id,
      kind: "approval",
      match_number: matchNumber,
      options: matchOptions(matchNumber),
      requester_device_name: deviceName,
      requester_platform: platform,
      requester_ip: clientIp(request) || null,
      expires_at: new Date(Date.now() + CHALLENGE_TTL_MS).toISOString(),
    }).select("*").single();
    if (error) throw new Error("security_not_ready");
    challenge = data as Row;
    await notifyApprovalRequest(ctx, identity.uid, challenge, deviceId);
  }

  const { data: trustedRows } = await ctx.client.from("qs_device_sessions")
    .select("last_seen_at").eq("user_id", identity.uid).eq("trusted", true)
    .is("revoked_at", null).neq("id", session.id)
    .order("last_seen_at", { ascending: false }).limit(1);
  const lastTrusted = (trustedRows as Row[] | null)?.[0]?.last_seen_at;
  const trustedRecent = Boolean(lastTrusted && Date.now() - new Date(String(lastTrusted)).getTime() < 10 * 60_000);

  return response({
    ...base,
    trusted_device_available: true,
    verification_channel: "approval",
    trusted_recent: trustedRecent,
    challenge: {
      id: challenge.id,
      match_number: challenge.match_number,
      expires_at: challenge.expires_at,
    },
  });
}

async function requireSession(ctx: Ctx, identity: Identity, body: Row): Promise<{ session: Row; tokenValid: boolean } | Response> {
  const session = await deviceSession(ctx, identity.uid, str(body.device_id, 128));
  if (!session || session.revoked_at) {
    return fail("session_revoked", 401, "انتهت جلسة هذا الجهاز. سجّل الدخول مرة أخرى.");
  }
  return { session, tokenValid: await tokenMatches(session, str(body.session_token, 256)) };
}

async function requireTrusted(ctx: Ctx, identity: Identity, body: Row): Promise<Row | Response> {
  const found = await requireSession(ctx, identity, body);
  if (found instanceof Response) return found;
  const security = await securityRow(ctx, identity.uid);
  if (security?.totp_enabled === true && !(isTrusted(found.session) && found.tokenValid)) {
    return fail("verification_required", 403, "أكمل التحقق بخطوتين على هذا الجهاز الأول.");
  }
  if (!found.tokenValid) return fail("session_revoked", 401, "انتهت جلسة هذا الجهاز. سجّل الدخول مرة أخرى.");
  return found.session;
}

async function verifyCode(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const found = await requireSession(ctx, identity, body);
  if (found instanceof Response) return found;
  const security = await securityRow(ctx, identity.uid);
  if (locked(security)) {
    return fail("locked", 429, "محاولات كثيرة غلط. استنى 15 دقيقة وحاول تاني.");
  }
  const method = str(body.method, 16);
  const code = str(body.code, 32);
  let ok = false;
  if (method === "email") {
    const challengeId = str(body.challenge_id, 64);
    const { data } = await ctx.client.from("qs_login_challenges").select("*")
      .eq("id", challengeId).eq("user_id", identity.uid)
      .eq("device_session_id", found.session.id).eq("kind", "email").maybeSingle();
    const challenge = data as Row | null;
    if (challenge && challenge.status === "pending" &&
      new Date(String(challenge.expires_at)).getTime() > Date.now() &&
      Number(challenge.attempts ?? 0) < MAX_CHALLENGE_ATTEMPTS) {
      ok = typeof challenge.code_hash === "string" &&
        timingSafeEqual(challenge.code_hash, await sha256Hex(`${identity.uid}:${code.replace(/\D/g, "")}`));
      await ctx.client.from("qs_login_challenges").update({
        attempts: Number(challenge.attempts ?? 0) + 1,
        ...(ok ? { status: "consumed", resolved_at: new Date().toISOString() } : {}),
      }).eq("id", challenge.id);
    }
  } else {
    ok = await verifySecondFactor(ctx, identity.uid, code);
  }
  if (!ok) {
    await recordFailure(ctx, identity.uid);
    return fail("invalid_code", 400, "الكود غير صحيح أو منتهي. راجعه وحاول مرة أخرى.");
  }
  const token = await trustSession(ctx, identity, found.session);
  return response({ trusted: true, session_token: token });
}

async function requestEmailCode(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const found = await requireSession(ctx, identity, body);
  if (found instanceof Response) return found;
  const apiKey = Deno.env.get("RESEND_API_KEY")?.trim();
  if (!apiKey || !identity.email) {
    return fail("email_not_configured", 503, "إرسال أكواد البريد لسه مش مفعّل على السيرفر. استخدم تطبيق المصادقة أو الموافقة من جهاز موثوق.");
  }
  if (await recentChallengeCount(ctx, identity.uid, "email") >= CHANNEL_HOURLY_LIMIT) {
    return fail("rate_limited", 429, "طلبت أكواد كتير. استنى شوية وحاول تاني.");
  }
  const cooldown = await channelCooldownLeft(ctx, identity.uid, "email");
  if (cooldown > 0) {
    return fail("rate_limited", 429, `استنى ${cooldown} ثانية قبل ما تطلب كود جديد.`);
  }
  // Email is now the one live channel: any pending trusted-device approval
  // for this session dies, so the two never run together.
  await expirePendingChannel(ctx, String(found.session.id), "approval");
  const code = String(randomInt(0, 999_999)).padStart(6, "0");
  const { data, error } = await ctx.client.from("qs_login_challenges").insert({
    user_id: identity.uid,
    device_session_id: found.session.id,
    kind: "email",
    code_hash: await sha256Hex(`${identity.uid}:${code}`),
    requester_device_name: str(found.session.device_name, 120),
    requester_platform: str(found.session.platform, 16),
    expires_at: new Date(Date.now() + EMAIL_CODE_TTL_MS).toISOString(),
  }).select("id, expires_at").single();
  if (error) throw new Error("security_not_ready");
  const sent = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${apiKey}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from: EMAIL_FROM,
      to: [identity.email],
      subject: "كود تسجيل الدخول إلى Quiz Space",
      html: `<div dir="rtl" style="font-family:sans-serif;text-align:center;padding:24px">
        <h2>كود تسجيل الدخول</h2>
        <p>حد بيحاول يدخل حسابك على Quiz Space من جهاز جديد. لو ده أنت، اكتب الكود ده:</p>
        <p style="font-size:32px;font-weight:900;letter-spacing:6px">${code}</p>
        <p>الكود صالح 10 دقائق. لو مش أنت، غيّر كلمة المرور فورًا وما تشاركش الكود مع أي حد.</p></div>`,
    }),
  });
  if (!sent.ok) {
    await ctx.client.from("qs_login_challenges").delete().eq("id", (data as Row).id);
    return fail("email_failed", 502, "تعذر إرسال الكود للبريد دلوقتي. جرّب تطبيق المصادقة.");
  }
  return response({ challenge_id: (data as Row).id, expires_at: (data as Row).expires_at });
}


async function requestApproval(ctx: Ctx, identity: Identity, request: Request, body: Row): Promise<Response> {
  const found = await requireSession(ctx, identity, body);
  if (found instanceof Response) return found;
  const otherTrusted = await otherTrustedDevice(ctx, identity.uid, String(found.session.id));
  if (!otherTrusted.exists) {
    return fail("no_trusted_device", 409, "مفيش جهاز موثوق مسجل في حتة تانية. استخدم كود البريد.");
  }
  const now = new Date().toISOString();
  const { data: existing } = await ctx.client.from("qs_login_challenges").select("*")
    .eq("device_session_id", found.session.id).eq("kind", "approval").eq("status", "pending")
    .gt("expires_at", now).order("created_at", { ascending: false }).limit(1);
  let challenge = (existing as Row[] | null)?.[0] ?? null;
  if (challenge) await expirePendingChannel(ctx, String(found.session.id), "email");
  if (!challenge) {
    if (await recentChallengeCount(ctx, identity.uid, "approval") >= CHANNEL_HOURLY_LIMIT) {
      return fail("rate_limited", 429, "طلبت موافقات كتير. استنى شوية وحاول تاني.");
    }
    const cooldown = await channelCooldownLeft(ctx, identity.uid, "approval");
    if (cooldown > 0) {
      return fail("rate_limited", 429, `استنى ${cooldown} ثانية قبل ما تطلب موافقة جديدة.`);
    }
    // Approval is now the one live channel: pending email codes die.
    await expirePendingChannel(ctx, String(found.session.id), "email");
    const matchNumber = randomInt(10, 99);
    const deviceName = str(found.session.device_name, 120) || "جهاز جديد";
    const { data, error } = await ctx.client.from("qs_login_challenges").insert({
      user_id: identity.uid,
      device_session_id: found.session.id,
      kind: "approval",
      match_number: matchNumber,
      options: matchOptions(matchNumber),
      requester_device_name: deviceName,
      requester_platform: str(found.session.platform, 16),
      requester_ip: clientIp(request) || null,
      expires_at: new Date(Date.now() + CHALLENGE_TTL_MS).toISOString(),
    }).select("*").single();
    if (error) throw new Error("security_not_ready");
    challenge = data as Row;
    await notifyApprovalRequest(ctx, identity.uid, challenge, str(found.session.device_id, 128));
  }
  return response({
    challenge: {
      id: challenge.id,
      match_number: challenge.match_number,
      expires_at: challenge.expires_at,
    },
    trusted_recent: otherTrusted.recent,
  });
}

async function pollChallenge(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const found = await requireSession(ctx, identity, body);
  if (found instanceof Response) return found;
  const { data } = await ctx.client.from("qs_login_challenges").select("*")
    .eq("id", str(body.challenge_id, 64)).eq("user_id", identity.uid)
    .eq("device_session_id", found.session.id).maybeSingle();
  const challenge = data as Row | null;
  if (!challenge) return fail("challenge_missing", 404, "طلب الموافقة مش موجود. ابدأ تسجيل الدخول من جديد.");
  if (challenge.status === "pending" && new Date(String(challenge.expires_at)).getTime() <= Date.now()) {
    await ctx.client.from("qs_login_challenges").update({ status: "expired" }).eq("id", challenge.id);
    return response({ status: "expired" });
  }
  if (challenge.status === "approved") {
    // Consume it in the same step: a second poll must not trust again and
    // rotate the session token out from under the register that follows.
    const { data: consumed } = await ctx.client.from("qs_login_challenges")
      .update({ status: "consumed", resolved_at: new Date().toISOString() })
      .eq("id", challenge.id).eq("status", "approved").select("id");
    if (!consumed?.length) return response({ status: "consumed" });
    const token = await trustSession(ctx, identity, found.session);
    return response({ status: "approved", trusted: true, session_token: token });
  }
  return response({ status: challenge.status });
}

async function pendingApprovals(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  await ctx.client.from("qs_device_sessions")
    .update({ last_seen_at: new Date().toISOString() }).eq("id", session.id);
  const { data } = await ctx.client.from("qs_login_challenges")
    .select("id, options, requester_device_name, requester_platform, requester_ip, created_at, expires_at, device_session_id")
    .eq("user_id", identity.uid).eq("kind", "approval").eq("status", "pending")
    .gt("expires_at", new Date().toISOString())
    .neq("device_session_id", session.id)
    .order("created_at", { ascending: false }).limit(5);
  return response({ approvals: data ?? [], deletion: await deletionState(ctx, identity.uid) });
}

async function resolveApproval(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const { data } = await ctx.client.from("qs_login_challenges").select("*")
    .eq("id", str(body.challenge_id, 64)).eq("user_id", identity.uid).maybeSingle();
  const challenge = data as Row | null;
  if (!challenge || challenge.status !== "pending" ||
    new Date(String(challenge.expires_at)).getTime() <= Date.now() ||
    challenge.device_session_id === session.id) {
    return fail("challenge_missing", 404, "طلب الموافقة انتهى أو مش موجود.");
  }
  if (body.deny === true) {
    const { data: denied } = await ctx.client.from("qs_login_challenges")
      .update({ status: "denied", resolved_at: new Date().toISOString() })
      .eq("id", challenge.id).eq("status", "pending").select("id");
    if (!denied?.length) return fail("challenge_missing", 404, "طلب الموافقة انتهى أو مش موجود.");
    return response({ status: "denied" });
  }
  const selected = Number(body.selected_number);
  if (selected !== Number(challenge.match_number)) {
    const attempts = Number(challenge.attempts ?? 0) + 1;
    await ctx.client.from("qs_login_challenges").update({
      attempts,
      ...(attempts >= 3 ? { status: "denied", resolved_at: new Date().toISOString() } : {}),
    }).eq("id", challenge.id);
    return fail("wrong_number", 400, "الرقم ده مش اللي ظاهر على الجهاز التاني. راجع الرقم وحاول تاني.");
  }
  const { data: approved } = await ctx.client.from("qs_login_challenges")
    .update({ status: "approved", resolved_at: new Date().toISOString() })
    .eq("id", challenge.id).eq("status", "pending").select("id");
  if (!approved?.length) return fail("challenge_missing", 404, "طلب الموافقة انتهى أو مش موجود.");
  return response({ status: "approved" });
}

async function listSessions(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const { data } = await ctx.client.from("qs_device_sessions")
    .select("id, platform, device_name, ip_address, location, trusted, created_at, last_seen_at")
    .eq("user_id", identity.uid).is("revoked_at", null)
    .order("last_seen_at", { ascending: false }).limit(50);
  const sessions = ((data as Row[] | null) ?? []).map((row) => ({
    ...row,
    current: row.id === session.id,
  }));
  const security = await securityRow(ctx, identity.uid);
  return response({
    sessions,
    two_factor_enabled: security?.totp_enabled === true,
    recovery_codes_left: Array.isArray(security?.recovery_code_hashes) ? security.recovery_code_hashes.length : 0,
    deletion: await deletionState(ctx, identity.uid),
  });
}

async function revokeOne(ctx: Ctx, session: Row): Promise<void> {
  await ctx.client.from("qs_device_sessions").update({
    revoked_at: new Date().toISOString(),
    trusted: false,
    session_token_hash: null,
  }).eq("id", session.id);
  // A revoked device must stop receiving approval pushes at once; the
  // send-time trusted check already excludes it, this removes the binding.
  await ctx.client.from("device_tokens").delete()
    .eq("user_id", String(session.user_id))
    .eq("security_device_id", str(session.device_id, 128));
  if (typeof session.auth_session_id === "string" && session.auth_session_id) {
    // Kill the Supabase refresh token too; best-effort if the RPC is absent.
    await ctx.client.rpc("qs_revoke_auth_session", { p_session_id: session.auth_session_id });
  }
}

async function revokeSession(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const { data } = await ctx.client.from("qs_device_sessions").select("*")
    .eq("id", str(body.session_id, 64)).eq("user_id", identity.uid).maybeSingle();
  if (!data) return fail("session_missing", 404, "الجلسة دي مش موجودة.");
  await revokeOne(ctx, data as Row);
  return response({ revoked: true, was_current: (data as Row).id === session.id });
}

async function revokeOthers(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const { data } = await ctx.client.from("qs_device_sessions").select("*")
    .eq("user_id", identity.uid).is("revoked_at", null).neq("id", session.id);
  for (const row of (data as Row[] | null) ?? []) await revokeOne(ctx, row);
  return response({ revoked: ((data as Row[] | null) ?? []).length });
}

async function totpEnrollStart(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const security = await securityRow(ctx, identity.uid);
  if (security?.totp_enabled === true) {
    return fail("already_enabled", 409, "التحقق بخطوتين مفعّل بالفعل.");
  }
  const secret = base32Encode(randomBytes(20));
  const { error } = await ctx.client.from("qs_account_security").upsert({
    user_id: identity.uid,
    pending_secret_enc: await encryptSecret(secret),
    pending_expires_at: new Date(Date.now() + 10 * 60_000).toISOString(),
    updated_at: new Date().toISOString(),
  }, { onConflict: "user_id" });
  if (error) throw new Error("security_not_ready");
  const label = encodeURIComponent(`Quiz Space:${identity.email || identity.uid}`);
  return response({
    secret,
    otpauth_url: `otpauth://totp/${label}?secret=${secret}&issuer=${encodeURIComponent("Quiz Space")}&digits=6&period=30`,
  });
}

async function totpEnrollConfirm(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const security = await securityRow(ctx, identity.uid);
  if (locked(security)) return fail("locked", 429, "محاولات كثيرة غلط. استنى 15 دقيقة وحاول تاني.");
  if (!security || typeof security.pending_secret_enc !== "string" ||
    !security.pending_expires_at ||
    new Date(String(security.pending_expires_at)).getTime() <= Date.now()) {
    return fail("enrollment_expired", 400, "انتهت جلسة الإعداد. ابدأ التفعيل من جديد.");
  }
  const secret = await decryptSecret(security.pending_secret_enc);
  if (!await verifyTotp(secret, str(body.code, 16))) {
    await recordFailure(ctx, identity.uid);
    return fail("invalid_code", 400, "الكود غير صحيح. اكتب الكود الحالي من تطبيق المصادقة.");
  }
  const recoveryCodes = generateRecoveryCodes(10);
  const hashes = await Promise.all(recoveryCodes.map((code) => sha256Hex(normalizeRecoveryCode(code))));
  await ctx.client.from("qs_account_security").update({
    totp_secret_enc: security.pending_secret_enc,
    totp_enabled: true,
    pending_secret_enc: null,
    pending_expires_at: null,
    recovery_code_hashes: hashes,
    failed_attempts: 0,
    locked_until: null,
    updated_at: new Date().toISOString(),
  }).eq("user_id", identity.uid);
  // Every other device must prove itself again now that 2FA exists.
  await ctx.client.from("qs_device_sessions")
    .update({ trusted: false, session_token_hash: null })
    .eq("user_id", identity.uid).neq("id", session.id).is("revoked_at", null);
  await ctx.client.from("qs_device_sessions")
    .update({ trusted: true }).eq("id", session.id);
  return response({ enabled: true, recovery_codes: recoveryCodes });
}

async function totpDisable(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  if (locked(await securityRow(ctx, identity.uid))) {
    return fail("locked", 429, "محاولات كثيرة غلط. استنى 15 دقيقة وحاول تاني.");
  }
  if (!await verifySecondFactor(ctx, identity.uid, str(body.code, 32))) {
    await recordFailure(ctx, identity.uid);
    return fail("invalid_code", 400, "الكود غير صحيح. الإيقاف محتاج كود حالي من تطبيق المصادقة أو كود استرداد.");
  }
  await ctx.client.from("qs_account_security").update({
    totp_enabled: false,
    totp_secret_enc: null,
    pending_secret_enc: null,
    pending_expires_at: null,
    recovery_code_hashes: [],
    failed_attempts: 0,
    locked_until: null,
    updated_at: new Date().toISOString(),
  }).eq("user_id", identity.uid);
  await ctx.client.from("qs_device_sessions")
    .update({ trusted: true }).eq("user_id", identity.uid).is("revoked_at", null);
  return response({ enabled: false });
}

async function recoveryRegenerate(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const security = await securityRow(ctx, identity.uid);
  if (locked(security)) return fail("locked", 429, "محاولات كثيرة غلط. استنى 15 دقيقة وحاول تاني.");
  if (security?.totp_enabled !== true || typeof security.totp_secret_enc !== "string" ||
    !await verifyTotp(await decryptSecret(security.totp_secret_enc), str(body.code, 16))) {
    await recordFailure(ctx, identity.uid);
    return fail("invalid_code", 400, "الكود غير صحيح.");
  }
  const recoveryCodes = generateRecoveryCodes(10);
  const hashes = await Promise.all(recoveryCodes.map((code) => sha256Hex(normalizeRecoveryCode(code))));
  await ctx.client.from("qs_account_security")
    .update({ recovery_code_hashes: hashes, updated_at: new Date().toISOString() })
    .eq("user_id", identity.uid);
  return response({ recovery_codes: recoveryCodes });
}

// ---- account deletion: 7-day grace, cancel by signing back in ----

async function deletionRequest(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const { data: user } = await ctx.client.from("users")
    .select("email, is_admin").eq("uid", identity.uid).maybeSingle();
  if ((user as Row | null)?.is_admin === true) {
    return fail("admin_account", 403, "حسابات الإدارة لا تُحذف من هنا. تواصل مع الدعم.");
  }
  const accountEmail = (str((user as Row | null)?.email, 320) || identity.email).toLowerCase();
  if (!accountEmail || str(body.confirm_email, 320).toLowerCase() !== accountEmail) {
    return fail("email_mismatch", 400, "اكتب بريد الحساب بالظبط للتأكيد.");
  }
  const security = await securityRow(ctx, identity.uid);
  if (locked(security)) return fail("locked", 429, "محاولات كثيرة غلط. استنى 15 دقيقة وحاول تاني.");
  if (security?.totp_enabled === true &&
    !await verifySecondFactor(ctx, identity.uid, str(body.code, 32))) {
    await recordFailure(ctx, identity.uid);
    return fail("invalid_code", 400, "الحذف محتاج كود التحقق بخطوتين الحالي.");
  }
  const deleteAfter = new Date(Date.now() + DELETION_GRACE_MS).toISOString();
  const { error } = await ctx.client.from("qs_account_deletion_requests").upsert({
    user_id: identity.uid,
    requested_at: new Date().toISOString(),
    delete_after: deleteAfter,
    status: "scheduled",
  }, { onConflict: "user_id" });
  if (error) throw new Error("security_not_ready");
  // Sign out everywhere else right away; this device signs out client-side
  // and can cancel by signing back in during the grace week.
  const { data: others } = await ctx.client.from("qs_device_sessions").select("*")
    .eq("user_id", identity.uid).is("revoked_at", null).neq("id", session.id);
  for (const row of (others as Row[] | null) ?? []) await revokeOne(ctx, row);
  return response({ scheduled: true, delete_after: deleteAfter });
}

async function deletionCancel(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  await ctx.client.from("qs_account_deletion_requests")
    .update({ status: "cancelled" }).eq("user_id", identity.uid).eq("status", "scheduled");
  return response({ cancelled: true });
}

/**
 * Final deletion. Content the member owns goes, the profile row is
 * anonymized (institution/audit foreign keys RESTRICT a hard delete), the
 * Supabase Auth user is removed and the Firebase link is cut. The Firebase
 * identity itself needs a service account to delete; without it a fresh
 * sign-in simply creates a brand-new empty account.
 */
async function processDeletion(ctx: Ctx, uid: string): Promise<void> {
  const { data: user } = await ctx.client.from("users")
    .select("is_admin").eq("uid", uid).maybeSingle();
  if ((user as Row | null)?.is_admin === true) return;
  await ctx.client.from("qs_account_deletion_requests")
    .update({ status: "done" }).eq("user_id", uid);
  for (const table of ["qs_login_challenges", "qs_device_sessions", "qs_account_security",
    "user_sessions", "push_subscriptions", "device_tokens", "bookmarks", "completions", "quizzes",
    "mobile_firebase_identity_links"]) {
    const column = table === "quizzes" ? "creator_id"
      : table === "completions" ? "taker_id"
      : table === "mobile_firebase_identity_links" ? "app_user_uid"
      : "user_id";
    await ctx.client.from(table).delete().eq(column, uid);
  }
  await ctx.client.from("users").update({
    name: "مستخدم محذوف",
    email: null,
    photo_url: null,
    bio: null,
    location: null,
    phone: null,
    custom_id: null,
    is_premium: false,
    is_suspended: true,
  }).eq("uid", uid);
  if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(uid)) {
    await ctx.client.auth.admin.deleteUser(uid).catch(() => undefined);
  }
}

async function processDueDeletions(ctx: Ctx, request: Request): Promise<Response> {
  const secret = Deno.env.get("ACCOUNT_SECURITY_CRON_SECRET")?.trim();
  if (!secret || request.headers.get("x-cron-secret") !== secret) {
    return fail("unauthorized", 401, "غير مصرح.");
  }
  const { data } = await ctx.client.from("qs_account_deletion_requests")
    .select("user_id").eq("status", "scheduled")
    .lte("delete_after", new Date().toISOString()).limit(50);
  let processed = 0;
  for (const row of (data as Row[] | null) ?? []) {
    await processDeletion(ctx, String(row.user_id));
    processed += 1;
  }
  return response({ processed });
}

// ---- backup snapshot / restore (same file format as the website) ----

async function backupSnapshot(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const uid = identity.uid;
  const [profile, quizzes, attempts, bookmarks] = await Promise.all([
    ctx.client.from("users")
      .select("uid,name,email,custom_id,bio,photo_url,cover_url,gender,birthdate,location,phone,xp,level,created_at")
      .eq("uid", uid).maybeSingle(),
    ctx.client.from("quizzes")
      .select("id,title,description,category,tags,time_limit,distribution_routing,classroom_id,essay_grading_mode,created_at,questions")
      .eq("creator_id", uid).order("created_at", { ascending: true }).limit(500),
    ctx.client.from("completions")
      .select("id,quiz_id,quiz_title,score,total_questions,rating,feedback,created_at,attempt_number,is_best")
      .eq("taker_id", uid).order("created_at", { ascending: true }).limit(5000),
    ctx.client.from("bookmarks").select("quiz_id,created_at").eq("user_id", uid).limit(5000),
  ]);
  const profileRow = (profile.data as Row | null) ?? null;
  const snapshot = {
    format: "quiz-space-backup",
    version: 1,
    createdAt: new Date().toISOString(),
    app: { name: "Quiz Space", url: "https://www.quiz-space.live" },
    account: {
      uid,
      email: identity.email || null,
      name: str(profileRow?.name, 160) || null,
      customId: str(profileRow?.custom_id, 80) || null,
    },
    profile: profileRow,
    quizzes: ((quizzes.data as Row[] | null) ?? []).map((row) => ({
      id: String(row.id),
      title: String(row.title ?? ""),
      description: row.description ?? null,
      category: row.category ?? null,
      tags: Array.isArray(row.tags) ? row.tags : [],
      timeLimit: Number(row.time_limit ?? 0),
      distributionRouting: str(row.distribution_routing, 32) || "public",
      classroomId: row.classroom_id ?? null,
      essayGradingMode: row.essay_grading_mode ?? null,
      createdAt: row.created_at ?? null,
      questions: Array.isArray(row.questions) ? row.questions : [],
    })),
    attempts: ((attempts.data as Row[] | null) ?? []).map((row) => ({
      id: String(row.id),
      quizId: String(row.quiz_id ?? ""),
      quizTitle: row.quiz_title ?? null,
      score: row.score ?? null,
      totalQuestions: row.total_questions ?? null,
      rating: row.rating ?? null,
      feedback: row.feedback ?? null,
      createdAt: row.created_at ?? null,
      attemptNumber: row.attempt_number ?? null,
      isBest: row.is_best ?? null,
    })),
    bookmarks: ((bookmarks.data as Row[] | null) ?? []).map((row) => ({
      quizId: String(row.quiz_id),
      createdAt: row.created_at ?? null,
    })),
    game: { balances: null, secretWord: null, arcade: [], badges: [] },
  };
  return response({ snapshot });
}

async function backupRestore(ctx: Ctx, identity: Identity, body: Row): Promise<Response> {
  const session = await requireTrusted(ctx, identity, body);
  if (session instanceof Response) return session;
  const snapshot = body.snapshot as Row | null;
  if (!snapshot || snapshot.format !== "quiz-space-backup" || Number(snapshot.version) > 1 ||
    !Array.isArray(snapshot.quizzes) || snapshot.quizzes.length > 500) {
    return fail("invalid_backup", 400, "الملف ده مش نسخة احتياطية صالحة من Quiz Space.");
  }
  const uid = identity.uid;
  const { data: me } = await ctx.client.from("users").select("name").eq("uid", uid).maybeSingle();
  const creatorName = str((me as Row | null)?.name, 160) || "صانع متميز";
  const quizzes = snapshot.quizzes as Row[];
  const ids = quizzes.map((quiz) => str(quiz.id, 256)).filter(Boolean);
  const { data: existing } = ids.length
    ? await ctx.client.from("quizzes").select("id, creator_id").in("id", ids)
    : { data: [] as Row[] };
  const existingIds = new Set(((existing as Row[] | null) ?? []).map((row) => String(row.id)));

  let quizzesAdded = 0;
  let quizzesSkipped = 0;
  for (const quiz of quizzes) {
    const id = str(quiz.id, 256);
    const questions = Array.isArray(quiz.questions) ? quiz.questions.slice(0, 200) : [];
    if (!id || existingIds.has(id) || !str(quiz.title, 300)) {
      quizzesSkipped += 1;
      continue;
    }
    const { error } = await ctx.client.from("quizzes").insert({
      id,
      title: str(quiz.title, 300),
      description: str(quiz.description, 4000) || null,
      category: str(quiz.category, 80) || null,
      tags: Array.isArray(quiz.tags) ? quiz.tags.slice(0, 20).map((tag) => str(tag, 60)) : [],
      time_limit: Math.min(Math.max(Number(quiz.timeLimit ?? 0) || 0, 0), 86_400),
      // Classroom membership cannot be re-proven from a file: restored
      // quizzes land public/community as recorded, never inside a classroom.
      distribution_routing: quiz.distributionRouting === "community" ? "community" : "public",
      classroom_id: null,
      essay_grading_mode: quiz.essayGradingMode === "ai" ? "ai" : "manual",
      creator_id: uid,
      creator_name: creatorName,
      questions,
    });
    if (error) quizzesSkipped += 1;
    else quizzesAdded += 1;
  }

  let bookmarksAdded = 0;
  const bookmarkIds = (Array.isArray(snapshot.bookmarks) ? snapshot.bookmarks as Row[] : [])
    .map((row) => str(row.quizId, 256)).filter(Boolean).slice(0, 5000);
  if (bookmarkIds.length) {
    const { data: present } = await ctx.client.from("quizzes").select("id").in("id", bookmarkIds);
    const presentIds = new Set(((present as Row[] | null) ?? []).map((row) => String(row.id)));
    const rows = bookmarkIds.filter((id) => presentIds.has(id))
      .map((quizId) => ({ id: `${uid}_${quizId}`.slice(0, 200), user_id: uid, quiz_id: quizId }));
    if (rows.length) {
      const { data: inserted } = await ctx.client.from("bookmarks")
        .upsert(rows, { onConflict: "user_id,quiz_id", ignoreDuplicates: true }).select("id");
      bookmarksAdded = ((inserted as Row[] | null) ?? []).length;
    }
  }

  let profileRestored = false;
  if (body.restore_profile === true && snapshot.profile && typeof snapshot.profile === "object") {
    const profile = snapshot.profile as Row;
    const patch: Row = {};
    if (str(profile.name, 160)) patch.name = str(profile.name, 160);
    if (typeof profile.bio === "string") patch.bio = profile.bio.slice(0, 1000);
    if (typeof profile.photo_url === "string" && profile.photo_url.startsWith("https://")) {
      patch.photo_url = profile.photo_url.slice(0, 2048);
    }
    if (Object.keys(patch).length) {
      const { error } = await ctx.client.from("users").update(patch).eq("uid", uid);
      profileRestored = !error;
    }
  }
  return response({ quizzes_added: quizzesAdded, quizzes_skipped: quizzesSkipped, bookmarks_added: bookmarksAdded, profile_restored: profileRestored });
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") return response({}, 204);
  if (request.method !== "POST") return fail("method", 405, "غير مسموح.");
  try {
    const ctx = createContext();
    let body: Row;
    try {
      const parsed = await request.json();
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("bad_body");
      body = parsed as Row;
    } catch {
      return fail("bad_body", 400, "طلب غير صالح.");
    }
    const action = str(body.action, 48);
    if (action === "process_due_deletions") return await processDueDeletions(ctx, request);

    const identity = await resolveIdentity(ctx, request);
    switch (action) {
      case "register_session": return await registerSession(ctx, identity, request, body);
      case "verify_code": return await verifyCode(ctx, identity, body);
      case "request_email_code": return await requestEmailCode(ctx, identity, body);
      case "request_approval": return await requestApproval(ctx, identity, request, body);
      case "poll_challenge": return await pollChallenge(ctx, identity, body);
      case "pending_approvals": return await pendingApprovals(ctx, identity, body);
      case "register_push_token": return await registerPushToken(ctx, identity, body);
      case "unregister_push_token": return await unregisterPushToken(ctx, identity, body);
      case "resolve_approval": return await resolveApproval(ctx, identity, body);
      case "sessions": return await listSessions(ctx, identity, body);
      case "revoke_session": return await revokeSession(ctx, identity, body);
      case "revoke_others": return await revokeOthers(ctx, identity, body);
      case "totp_enroll_start": return await totpEnrollStart(ctx, identity, body);
      case "totp_enroll_confirm": return await totpEnrollConfirm(ctx, identity, body);
      case "totp_disable": return await totpDisable(ctx, identity, body);
      case "recovery_regenerate": return await recoveryRegenerate(ctx, identity, body);
      case "deletion_request": return await deletionRequest(ctx, identity, body);
      case "deletion_cancel": return await deletionCancel(ctx, identity, body);
      case "backup_snapshot": return await backupSnapshot(ctx, identity, body);
      case "backup_restore": return await backupRestore(ctx, identity, body);
      default: return fail("unknown_action", 400, "طلب غير معروف.");
    }
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    if (message === "unauthorized") return fail("unauthorized", 401, "سجّل الدخول مرة أخرى.");
    if (message === "security_not_ready") {
      return fail("security_not_ready", 503, "أدوات الأمان لسه بتتفعّل على السيرفر. جرّب بعد شوية.");
    }
    console.error("account-security failed", message || "unknown");
    return fail("server_error", 500, "حصلت مشكلة على السيرفر. حاول مرة أخرى.");
  }
});
