/**
 * Answer now, explain later.
 *
 * A member who sends a file used to wait two silent minutes for the turn. Now the turn answers at once
 * with a fixed sentence and hands the heavy explanation to the gateway, and the explanation arrives as
 * its own Cosmo message when it is ready - the same shape as every other reply, in the same thread.
 *
 * The state lives on the message the member already got: the instant reply row carries a `deferred`
 * object in its metadata (status, the gateway message id, when it started, the file it is about). The
 * cron reads that, asks the gateway once, and writes the answer. There is no new table and no new
 * migration, and the row that says "still waiting" is the row the member can see.
 *
 * Three rules, and they are the whole design:
 *   - Nothing is lost: a reply that arrives within 30 minutes is written, however late. After that the
 *     member is told the explanation will not come, and the row is closed as late. Silence is the one
 *     outcome this path must never produce.
 *   - Nothing is written twice: the reply's client message id is derived from the instant row, so a
 *     second poll, a retried cron or an overlapping isolate collides on the unique index instead of
 *     making a second message.
 *   - Nothing stays stored: a file is read through a one-hour signed link, and the sweep deletes the
 *     object once that link is dead.
 */
import type { Env } from './platform';
import { anonymousConversationRef, composeGatewayMessage, memberRef } from './cosmoGateway';
import { readMemberPlanTier } from './aiDailyCaps';
import { rehostLinks } from './deferredLinks';
import type { CosmoGatewayHistoryItem } from './cosmoGateway';

export const DEFERRED_POLL_CRON = '* * * * *';
export const DEFERRED_MAX_AGE_MS = 30 * 60 * 1000;
export const DEFERRED_FILE_LIFETIME_MS = 60 * 60 * 1000;
export const DEFERRED_DELAY_NOTICE_MS = 60 * 1000;
const DEFERRED_POLL_BATCH = 20;
const DEFAULT_GATEWAY_URL = 'https://cosmo-gateway.yo01009950871.workers.dev';

export type DeferredKind = 'file' | 'voice';
export type DeferredStatus = 'pending' | 'done' | 'failed' | 'late';

export interface DeferredState {
  status: DeferredStatus;
  kind: DeferredKind;
  gatewayId: string;
  gatewayConversation: string;
  createdAt: string;
  filePath?: string;
  fileExpiresAt?: string;
  delayNoticeAt?: string;
}

/** What the member sees the second they hit send. Fixed text, no model call, honest per kind. */
export function deferredInstantText(kind: DeferredKind): string {
  return kind === 'voice'
    ? 'استلمت الرسالة الصوتية، بسمعها وبشتغل عليها. الشرح هيوصلك هنا في رسالة لوحده كمان شوية.'
    : 'استلمت الملف، بقرأه وبشتغل عليه. الشرح هيوصلك هنا في رسالة لوحده كمان شوية.';
}

/** One honest update while a heavy explanation is still running, instead of silence. */
export function deferredDelayText(): string {
  return 'الشرح بياخد وقت أطول من المعتاد، لسه شغال عليه وهيوصلك هنا في رسالة لوحده.';
}

/** The member-facing daily ceiling for gateway explanations. */
export function deferredDailyLimitText(limit = 50): string {
  return `وصلت للحد اليومي لطلبات الشرح (${limit} طلب في اليوم). الحد بيتجدد بعد منتصف الليل، وكل طلب شرح جديد بياخد من الحد.`;
}

/** The sentence a member gets when the explanation never came. */
export function deferredLateText(): string {
  return 'الشرح اتأخر أكتر من اللازم ومش هيوصل في المحادثة دي. الملف وصل وبقى عندي، ابعت السؤال تاني لو لسه محتاجه.';
}

/** The sentence a member gets when the gateway itself gave up on the turn. */
export function deferredFailedText(): string {
  return 'مقدرتش أكمّل شرح الملف المرة دي. مفيش حاجة اتخصمت منك، جرّب تبعته تاني.';
}

function baseUrl(env: Env): string {
  return env.SUPABASE_URL.replace(/\/$/, '');
}

function serviceHeaders(env: Env): Record<string, string> | null {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  return { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
}

/** The worker's own address, which is where the file door lives. */
function workerOrigin(env: Env): string {
  return String(env.WORKER_ORIGIN || 'https://quiz-space-ai.yo01009950871.workers.dev').replace(/\/$/, '');
}

function gatewayBase(env: Env): string {
  return String(env.COSMO_GATEWAY_URL || DEFAULT_GATEWAY_URL).replace(/\/$/, '');
}

/**
 * One way in to the gateway. The service binding is the only one that works from a worker: a plain fetch
 * to the gateway's own workers.dev host is refused by the platform with error 1042, which is what stopped
 * the deferred path from starting at all. The url form stays for local runs and tests.
 */
function gatewayFetch(env: Env, fetchFn: typeof fetch) {
  return (path: string, init?: RequestInit): Promise<Response> => {
    const binding = env.COSMO_GATEWAY;
    if (binding && typeof binding.fetch === 'function') {
      return binding.fetch(`${gatewayBase(env)}${path}`, init);
    }
    return fetchFn(`${gatewayBase(env)}${path}`, init);
  };
}

export interface DeferredMessageRow {
  id: string;
  user_id: string;
  conversation_id: string | null;
  client_message_id: string | null;
  text: string;
  metadata: Record<string, unknown> | null;
  created_at: string;
}

/** The deferred object on a row, when it has one. */
export function readDeferredState(row: Pick<DeferredMessageRow, 'metadata'>): DeferredState | null {
  const raw = row?.metadata && typeof row.metadata === 'object'
    ? (row.metadata as { deferred?: unknown }).deferred
    : null;
  if (!raw || typeof raw !== 'object') return null;
  const state = raw as Partial<DeferredState>;
  if (!state.status || !state.gatewayId || !state.createdAt) return null;
  return {
    status: state.status,
    kind: state.kind === 'voice' ? 'voice' : 'file',
    gatewayId: String(state.gatewayId),
    gatewayConversation: String(state.gatewayConversation || ''),
    createdAt: String(state.createdAt),
    filePath: state.filePath ? String(state.filePath) : undefined,
    fileExpiresAt: state.fileExpiresAt ? String(state.fileExpiresAt) : undefined,
    delayNoticeAt: state.delayNoticeAt ? String(state.delayNoticeAt) : undefined,
  };
}

/** A reply that arrives inside the window is written; one that arrives after it is not. */
export function deferredIsTooLate(createdAt: string, now: number): boolean {
  const started = Date.parse(createdAt);
  if (!Number.isFinite(started)) return true;
  return now - started > DEFERRED_MAX_AGE_MS;
}

/**
 * Starts a deferred turn: asks the gateway for a message, then writes the instant reply that carries
 * the state. Returns null when the turn cannot be deferred, and the caller keeps today's path.
 */
export type DeferredStart =
  | { ok: true; text: string; state: DeferredState | null }
  | { ok: false; reason: string };

export async function createDeferredReply(
  env: Env,
  input: {
    userId: string;
    conversationId: string;
    clientMessageId: string;
    kind: DeferredKind;
    prompt: string;
    history?: CosmoGatewayHistoryItem[];
    filePath?: string;
    fetchFn?: typeof fetch;
    now?: number;
  },
): Promise<DeferredStart> {
  const headers = serviceHeaders(env);
  if (!headers) return { ok: false, reason: 'no-service-key' };
  const now = input.now ?? Date.now();
  const fetchFn = input.fetchFn ?? fetch;
  const secret = String(env.COSMO_USERREF_SECRET || '').trim();
  let gatewayConversation = '';
  let gatewayId = '';
  try {
    gatewayConversation = await anonymousConversationRef(input.userId, input.conversationId);
    const userRef = secret ? await memberRef(secret, input.userId) : gatewayConversation;
    const call = gatewayFetch(env, fetchFn);
    const created = await call('/v1/messages', {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...(env.COSMO_CLIENT_TOKEN ? { authorization: `Bearer ${env.COSMO_CLIENT_TOKEN}` } : {}) },
      body: JSON.stringify({
        conversation_id: gatewayConversation,
        user_ref: userRef,
        plan: await readMemberPlanTier(env, input.userId) ?? undefined,
        message: composeGatewayMessage(input.prompt, input.history ?? []),
      }),
    });
    if (!created.ok) {
      const detail = await created.text().catch(() => '');
      if (created.status === 429 && detail.includes('daily_limit_reached')) {
        const limit = Number(detail.match(/"daily_limit"\s*:\s*(\d+)/)?.[1]) || 50;
        return { ok: true, text: deferredDailyLimitText(limit), state: null };
      }
      return { ok: false, reason: `gateway-${created.status}@${gatewayBase(env)}:${detail.slice(0, 80)}` };
    }
    const body: unknown = await created.json().catch(() => null);
    gatewayId = typeof (body as { id?: unknown })?.id === 'string' ? String((body as { id: string }).id) : '';
    if (!gatewayId) return { ok: false, reason: 'gateway-no-id' };
  } catch (error) {
    console.warn('Deferred turn could not reach the gateway', error);
    return { ok: false, reason: 'gateway-threw' };
  }

  const state: DeferredState = {
    status: 'pending',
    kind: input.kind,
    gatewayId,
    gatewayConversation,
    createdAt: new Date(now).toISOString(),
    filePath: input.filePath,
    fileExpiresAt: input.filePath ? new Date(now + DEFERRED_FILE_LIFETIME_MS).toISOString() : undefined,
  };
  const text = deferredInstantText(input.kind);
  const row = {
    user_id: input.userId,
    role: 'cosmo',
    text,
    had_image: false,
    conversation_id: input.conversationId || null,
    client_message_id: input.clientMessageId || null,
    status: 'sent',
    mode: 'instant',
    metadata: { deferred: state },
  };
  const inserted = await fetchFn(`${baseUrl(env)}/rest/v1/cosmo_messages`, {
    method: 'POST',
    headers: { ...headers, Prefer: 'return=representation' },
    body: JSON.stringify(row),
  }).catch(() => null);
  if (!inserted) return { ok: false, reason: 'insert-threw' };
  if (!inserted.ok) {
    const detail = await inserted.text().catch(() => '');
    return { ok: false, reason: `insert-${inserted.status}:${detail.slice(0, 120)}` };
  }
  return { ok: true, text, state };
}

async function readPending(env: Env, fetchFn: typeof fetch): Promise<DeferredMessageRow[]> {
  const headers = serviceHeaders(env);
  if (!headers) return [];
  const query = `${baseUrl(env)}/rest/v1/cosmo_messages?metadata->deferred->>status=eq.pending&select=id,user_id,conversation_id,client_message_id,text,metadata,created_at&order=created_at.asc&limit=${DEFERRED_POLL_BATCH}`;
  const response = await fetchFn(query, { headers }).catch(() => null);
  if (!response || !response.ok) return [];
  const rows = (await response.json().catch(() => [])) as DeferredMessageRow[];
  return Array.isArray(rows) ? rows : [];
}

async function markRow(
  env: Env,
  fetchFn: typeof fetch,
  row: DeferredMessageRow,
  state: DeferredState,
): Promise<void> {
  const headers = serviceHeaders(env);
  if (!headers) return;
  const metadata = { ...(row.metadata || {}), deferred: state };
  await fetchFn(`${baseUrl(env)}/rest/v1/cosmo_messages?id=eq.${encodeURIComponent(row.id)}`, {
    method: 'PATCH',
    headers: { ...headers, Prefer: 'return=minimal' },
    body: JSON.stringify({ metadata }),
  }).catch(() => null);
}

/**
 * Writes the explanation as its own Cosmo message. The client message id is derived from the instant
 * row, so a repeated poll cannot make a second message: the unique index refuses it and nothing is lost.
 */
async function writeFollowUp(
  env: Env,
  fetchFn: typeof fetch,
  row: DeferredMessageRow,
  text: string,
  origin = '',
  idSuffix = '',
): Promise<boolean> {
  const headers = serviceHeaders(env);
  if (!headers) return false;
  // A link the assistant sent usually lives somewhere the member cannot open, and the gateway will not
  // open it either. It is re-hosted on our own door before the message is written.
  let body = text;
  if (origin) {
    try {
      const rehosted = await rehostLinks(env, row.user_id, text, origin, { fetchFn });
      body = rehosted.text;
    } catch {
      body = text;
    }
  }
  const response = await fetchFn(`${baseUrl(env)}/rest/v1/cosmo_messages`, {
    method: 'POST',
    headers: { ...headers, Prefer: 'return=minimal,resolution=ignore-duplicates' },
    body: JSON.stringify({
      user_id: row.user_id,
      role: 'cosmo',
      text: body,
      had_image: false,
      conversation_id: row.conversation_id,
      client_message_id: `deferred-${idSuffix}${row.id}`,
      status: 'sent',
      mode: 'instant',
      metadata: { deferred_follow_up: true, answers_message_id: row.id },
    }),
  }).catch(() => null);
  if (!response) return false;
  // 201 created, or 409 from the unique index on a repeat: both mean the message is there.
  return response.ok || response.status === 409;
}

/**
 * One poll: every pending turn is asked about once. A reply inside the window is written; a turn past
 * the window, or one the gateway dropped, is closed with a sentence the member can act on.
 */
export async function pollDeferredReplies(
  env: Env,
  deps: { fetchFn?: typeof fetch; now?: () => number } = {},
): Promise<{ checked: number; delivered: number; closed: number }> {
  const fetchFn = deps.fetchFn ?? fetch;
  const now = deps.now ?? Date.now;
  const rows = await readPending(env, fetchFn);
  let delivered = 0;
  let closed = 0;
  for (const row of rows) {
    const state = readDeferredState(row);
    if (!state) continue;
    if (deferredIsTooLate(state.createdAt, now())) {
      if (await writeFollowUp(env, fetchFn, row, deferredLateText())) {
        await markRow(env, fetchFn, row, { ...state, status: 'late' });
        closed += 1;
      }
      continue;
    }
    const status = await gatewayFetch(env, fetchFn)(
      `/v1/messages/${encodeURIComponent(state.gatewayId)}`,
    ).catch(() => null);
    if (!status || !status.ok) continue;
    const body = (await status.json().catch(() => null)) as { status?: string; reply?: string; fallback?: boolean } | null;
    if (!body) continue;
    const waitingMs = now() - Date.parse(state.createdAt);
    if (body.status !== 'done' && !body.fallback && body.status !== 'expired' && !state.delayNoticeAt && waitingMs >= DEFERRED_DELAY_NOTICE_MS) {
      const notice = typeof (body as { delay_message?: unknown }).delay_message === 'string' && String((body as { delay_message: string }).delay_message).trim()
        ? String((body as { delay_message: string }).delay_message).trim()
        : deferredDelayText();
      if (await writeFollowUp(env, fetchFn, row, notice, '', 'delay-')) {
        await markRow(env, fetchFn, row, { ...state, delayNoticeAt: new Date(now()).toISOString() });
      }
      continue;
    }
    if (body.status === 'done' && typeof body.reply === 'string' && body.reply.trim()) {
      if (await writeFollowUp(env, fetchFn, row, body.reply.trim(), workerOrigin(env))) {
        await markRow(env, fetchFn, row, { ...state, status: 'done' });
        delivered += 1;
      }
      continue;
    }
    if (body.fallback || body.status === 'expired') {
      if (await writeFollowUp(env, fetchFn, row, deferredFailedText())) {
        await markRow(env, fetchFn, row, { ...state, status: 'failed' });
        closed += 1;
      }
    }
  }
  return { checked: rows.length, delivered, closed };
}

/** Deletes the uploaded files whose link has died. Nothing a member sent stays stored for its own sake. */
export async function deleteExpiredDeferredFiles(
  env: Env,
  deps: { fetchFn?: typeof fetch; now?: () => number } = {},
): Promise<{ deleted: number }> {
  const fetchFn = deps.fetchFn ?? fetch;
  const now = deps.now ?? Date.now;
  const headers = serviceHeaders(env);
  if (!headers) return { deleted: 0 };
  const query = `${baseUrl(env)}/rest/v1/cosmo_messages?metadata->deferred->>fileExpiresAt=not.is.null&select=id,metadata&limit=50`;
  const response = await fetchFn(query, { headers }).catch(() => null);
  if (!response || !response.ok) return { deleted: 0 };
  const rows = (await response.json().catch(() => [])) as DeferredMessageRow[];
  let deleted = 0;
  for (const row of Array.isArray(rows) ? rows : []) {
    const state = readDeferredState(row);
    if (!state?.filePath || !state.fileExpiresAt) continue;
    if (Date.parse(state.fileExpiresAt) > now()) continue;
    const removed = await fetchFn(
      `${baseUrl(env)}/storage/v1/object/quiz-extraction-uploads/${state.filePath}`,
      { method: 'DELETE', headers },
    ).catch(() => null);
    if (removed && (removed.ok || removed.status === 404)) deleted += 1;
  }
  return { deleted };
}
