// FCM HTTP v1 sending, shared by dispatch-notification-push (general
// notifications) and account-security (login-approval requests).
//
// The credential is a Google service account JSON in the edge-function
// secret FCM_SERVICE_ACCOUNT_JSON (project_id, client_email, private_key).
// It is NOT the Supabase service role key, and no value from it is ever
// logged or returned. Without the secret every send reports
// `no_service_account` and callers carry on: push is an addition to the
// approval flow, never a gate on sign-in.
//
// Approval payloads deliberately carry no match number and no options:
// the number is shown only on the requesting device, and a trusted device
// proves itself by picking it. A push that contained the answer would
// defeat number matching for anyone who could read the tray.

export const FCM_DEFAULT_CHANNEL_ID = "quizspace_default";
export const FCM_SECURITY_CHANNEL_ID = "quizspace_security";

export type FcmServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

export function parseFcmServiceAccount(raw: string | null | undefined): FcmServiceAccount | null {
  if (!raw || !raw.trim()) return null;
  try {
    const parsed = JSON.parse(raw) as Record<string, unknown>;
    if (
      typeof parsed.project_id !== "string" || !parsed.project_id ||
      typeof parsed.client_email !== "string" || !parsed.client_email ||
      typeof parsed.private_key !== "string" || !parsed.private_key.includes("PRIVATE KEY")
    ) return null;
    return {
      project_id: parsed.project_id,
      client_email: parsed.client_email,
      private_key: parsed.private_key,
    };
  } catch {
    return null;
  }
}

/** Reads the secret from the Deno environment when there is one. */
export function readFcmServiceAccount(): FcmServiceAccount | null {
  const deno = (globalThis as { Deno?: { env: { get(name: string): string | undefined } } }).Deno;
  return parseFcmServiceAccount(deno?.env.get("FCM_SERVICE_ACCOUNT_JSON"));
}

export type DeviceTokenRow = {
  id: string;
  token: string;
  security_device_id?: string | null;
  platform?: string | null;
};

/**
 * The only tokens an approval push may go to: bound (at registration) to a
 * device session that is trusted right now, and never the requesting
 * device itself. Unbound legacy tokens and tokens bound to an untrusted or
 * revoked session are excluded; eligibility is decided at send time, so a
 * device that becomes trusted later starts receiving approvals and a
 * revoked one stops immediately.
 */
export function selectTrustedApprovalTokens(
  rows: DeviceTokenRow[],
  trustedDeviceIds: Iterable<string>,
  requesterDeviceId: string | null | undefined,
): DeviceTokenRow[] {
  const trusted = new Set(trustedDeviceIds);
  const seen = new Set<string>();
  return rows.filter((row) => {
    const bound = row.security_device_id ?? "";
    if (!bound || !trusted.has(bound)) return false;
    if (requesterDeviceId && bound === requesterDeviceId) return false;
    if (!row.token || seen.has(row.token)) return false;
    seen.add(row.token);
    return true;
  });
}

export function approvalDeepLink(challengeId: string): string {
  return `quizspace://security-approval/${challengeId}`;
}

export type ApprovalPushInput = {
  token: string;
  challengeId: string;
  requesterDeviceName: string;
  expiresAt: string;
  /** Injectable clock for tests. */
  nowMs?: number;
};

/**
 * One FCM message for a login-approval request, or null when the challenge
 * has already expired (an expired approval must never buzz a phone).
 * Notification + data: the system draws the notification while the app is
 * backgrounded or killed, and the data carries the challenge id the tap
 * routes on. TTL and collapse key are bounded by the challenge lifetime so
 * a phone that was offline does not surface a dead request hours later.
 */
export function buildApprovalFcmMessage(input: ApprovalPushInput): Record<string, unknown> | null {
  const nowMs = input.nowMs ?? Date.now();
  const expiresMs = new Date(input.expiresAt).getTime();
  if (!input.token || !input.challengeId || !Number.isFinite(expiresMs) || expiresMs <= nowMs) {
    return null;
  }
  const ttlSeconds = Math.max(1, Math.min(3600, Math.floor((expiresMs - nowMs) / 1000)));
  const deviceName = (input.requesterDeviceName || "جهاز جديد").slice(0, 120);
  const title = "محاولة تسجيل دخول جديدة";
  const body = `جهاز «${deviceName}» بيحاول يدخل حسابك. اضغط للموافقة أو الرفض من جهازك الموثوق.`;
  const tag = `security-approval-${input.challengeId}`;
  return {
    message: {
      token: input.token,
      notification: { title, body },
      data: {
        type: "security_approval",
        category: "security",
        challenge_id: input.challengeId,
        link: approvalDeepLink(input.challengeId),
        expires_at: new Date(expiresMs).toISOString(),
        title,
        body,
      },
      android: {
        priority: "HIGH",
        ttl: `${ttlSeconds}s`,
        collapse_key: tag,
        notification: {
          channel_id: FCM_SECURITY_CHANNEL_ID,
          tag,
          // Lock screen shows that a sign-in is waiting, not its details.
          visibility: "PRIVATE",
          notification_priority: "PRIORITY_HIGH",
          default_sound: true,
          default_vibrate_timings: true,
        },
      },
      apns: {
        headers: {
          "apns-priority": "10",
          "apns-expiration": String(Math.floor(expiresMs / 1000)),
          "apns-collapse-id": tag.slice(0, 64),
        },
        payload: { aps: { sound: "default", badge: 1, category: "security_approval" } },
      },
    },
  };
}

export function buildGeneralFcmMessage(input: {
  token: string;
  title: string;
  body: string;
  link: string;
  category: string;
  notificationId: string;
}): Record<string, unknown> {
  return {
    message: {
      token: input.token,
      notification: {
        title: String(input.title || "QuizSpace").slice(0, 120),
        body: String(input.body || "").slice(0, 400),
      },
      data: {
        link: input.link,
        category: String(input.category || "info"),
        notification_id: String(input.notificationId || ""),
      },
      android: {
        priority: "HIGH",
        // Bounded life + collapse identity: a phone offline for days used
        // to receive a burst of stale pushes (FCM default TTL ~4 weeks),
        // and a double-fired trigger stacked duplicates.
        ttl: "259200s",
        collapse_key: `quizspace-${String(input.notificationId || input.category || "info")}`.slice(0, 64),
        notification: {
          channel_id: FCM_DEFAULT_CHANNEL_ID,
          tag: `quizspace-${String(input.notificationId || input.category || "info")}`.slice(0, 64),
        },
      },
      apns: {
        headers: { "apns-collapse-id": `quizspace-${String(input.notificationId || input.category || "info")}`.slice(0, 64) },
        payload: { aps: { sound: "default", badge: 1 } },
      },
    },
  };
}

/** Shape check for a token registration body; null means refuse it. */
export function validatePushTokenRegistration(
  body: Record<string, unknown>,
): { token: string; platform: "android" | "ios" } | null {
  const token = typeof body.token === "string" ? body.token.trim() : "";
  if (token.length < 20 || token.length > 4096 || /\s/.test(token)) return null;
  const platform = body.platform === "ios" ? "ios" : body.platform === "android" ? "android" : null;
  if (!platform) return null;
  return { token, platform };
}

function base64url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function privateKeyBytes(pem: string): Uint8Array {
  const body = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

export async function fcmAccessToken(
  account: FcmServiceAccount,
  fetchFn: typeof fetch = fetch,
): Promise<string> {
  const issuedAt = Math.floor(Date.now() / 1000);
  const encoder = new TextEncoder();
  const header = base64url(encoder.encode(JSON.stringify({ alg: "RS256", typ: "JWT" })));
  const claims = base64url(encoder.encode(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: issuedAt,
    exp: issuedAt + 3600,
  })));
  const signingInput = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    privateKeyBytes(account.private_key) as BufferSource,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, encoder.encode(signingInput)),
  );
  const tokenResponse = await fetchFn("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${signingInput}.${base64url(signature)}`,
    }),
  });
  if (!tokenResponse.ok) throw new Error(`fcm_oauth_${tokenResponse.status}`);
  const tokenBody = await tokenResponse.json() as { access_token?: string };
  if (!tokenBody.access_token) throw new Error("fcm_oauth_missing_token");
  return tokenBody.access_token;
}

export type FcmSendResult = { sentIds: string[]; deadIds: string[]; failed: number };

/**
 * Sends one pre-built message per token row. Only a definitive
 * UNREGISTERED (or 404) prunes a token: an INVALID_ARGUMENT can be our own
 * payload bug, and deleting every trusted device's token over it would
 * silence approval push until each phone happened to re-register.
 */
export async function sendFcmMessages(
  account: FcmServiceAccount,
  rows: DeviceTokenRow[],
  build: (row: DeviceTokenRow) => Record<string, unknown> | null,
  fetchFn: typeof fetch = fetch,
): Promise<FcmSendResult> {
  const result: FcmSendResult = { sentIds: [], deadIds: [], failed: 0 };
  const jobs = rows
    .map((row) => ({ row, payload: build(row) }))
    .filter((job): job is { row: DeviceTokenRow; payload: Record<string, unknown> } => job.payload !== null);
  if (!jobs.length) return result;
  const accessToken = await fcmAccessToken(account, fetchFn);
  const endpoint = `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`;
  await Promise.all(jobs.map(async ({ row, payload }) => {
    try {
      const response = await fetchFn(endpoint, {
        method: "POST",
        headers: { Authorization: `Bearer ${accessToken}`, "Content-Type": "application/json" },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(8_000),
      });
      if (response.ok) {
        result.sentIds.push(row.id);
        return;
      }
      const detail = await response.text().catch(() => "");
      if (response.status === 404 || detail.includes("UNREGISTERED")) result.deadIds.push(row.id);
      else result.failed += 1;
    } catch {
      result.failed += 1;
    }
  }));
  return result;
}
