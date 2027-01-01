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
 *   - Nothing stays stored past its window: a Cosmo chat file is read through a signed link that
 *     lives at most three days (the owner's retention order, cosmoRetention.ts, so the agent can
 *     reach it in a follow-up), and the sweep deletes the object once that link is dead.
 *   - The pool answers: with the external assistant stopped, an isolated
 *     server-side pool agent claims the pending turn on the minute cron,
 *     runs the model with this chat's full context, and replies through
 *     the same gateway_id. Bounded concurrency and per-chat lanes keep
 *     chats parallel and unmixed (agentPool.ts).
 */
import type { Env } from './platform';
import { anonymousConversationRef, composeGatewayMessage, memberRef, personalMuseMode } from './cosmoGateway';
import { readMemberPlanTier } from './aiDailyCaps';
import { rehostLinks } from './deferredLinks';
import { runInAgentPool } from './agentPool';
import { generateWithProviderChain } from './providerChain';
import { COSMO_CHAT_FILE_RETENTION_MS } from './cosmoRetention';
import { logCosmoFileGenerated } from './cosmoQuota';
import { logAiPerformance } from './services/aiLogger';
import {
  enrichReplyWithAudio,
  normalizeReplyMediaLinks,
  noteMissingPdf,
  type ReplyMediaDeps,
} from './cosmoReplyMedia';
import type { CosmoGatewayHistoryItem } from './cosmoGateway';

export const DEFERRED_POLL_CRON = '* * * * *';
export const DEFERRED_MAX_AGE_MS = 30 * 60 * 1000;
export const DEFERRED_FILE_LIFETIME_MS = COSMO_CHAT_FILE_RETENTION_MS;
export const DEFERRED_DELAY_NOTICE_MS = 60 * 1000;
const DEFERRED_POLL_BATCH = 20;
const DEFAULT_GATEWAY_URL = 'https://cosmo-gateway.yo01009950871.workers.dev';

export type DeferredKind = 'file' | 'voice' | 'tool';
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
  /** The member asked to hear the explanation: append a spoken player link. */
  wantsAudio?: boolean;
  /** The member asked for a PDF: the reply must carry a PDF card or say it could not. */
  wantsPdf?: boolean;
  requestId?: string;
}

/** What the member sees the second they hit send. Fixed text, no model call, honest per kind. */
export function deferredInstantText(kind: DeferredKind): string {
  if (kind === 'voice') return 'استلمت الرسالة الصوتية، بسمعها وبشتغل عليها. الشرح هيوصلك هنا في رسالة لوحده كمان شوية.';
  // A tool job's result is a file or an answer, not an explanation: say so.
  if (kind === 'tool') return 'استلمت الملف وطلبك، بشتغل عليه عند الايجنت. النتيجة هتوصلك هنا في رسالة لوحدها كمان شوية.';
  return 'استلمت الملف، بقرأه وبشتغل عليه. الشرح هيوصلك هنا في رسالة لوحده كمان شوية.';
}

/** One honest update while a heavy explanation is still running, instead of silence. */
export function deferredDelayText(kind: DeferredKind = 'file'): string {
  return kind === 'tool'
    ? 'شغل الملف بياخد وقت أطول من المعتاد، لسه شغال عليه والنتيجة هتوصلك هنا في رسالة لوحدها.'
    : 'الشرح بياخد وقت أطول من المعتاد، لسه شغال عليه وهيوصلك هنا في رسالة لوحده.';
}

/** The member-facing daily ceiling for gateway explanations. */
export function deferredDailyLimitText(limit = 50): string {
  return `وصلت للحد اليومي لطلبات الشرح (${limit} طلب في اليوم). الحد بيتجدد بعد منتصف الليل، وكل طلب شرح جديد بياخد من الحد.`;
}

/** The sentence a member gets when the explanation never came. */
export function deferredLateText(kind: DeferredKind = 'file'): string {
  return kind === 'tool'
    ? 'شغل الملف اتأخر أكتر من اللازم ومش هيوصل في المحادثة دي. الملف وصل وبقى عندي، ابعت الطلب تاني لو لسه محتاجه.'
    : 'الشرح اتأخر أكتر من اللازم ومش هيوصل في المحادثة دي. الملف وصل وبقى عندي، ابعت السؤال تاني لو لسه محتاجه.';
}

/** The sentence a member gets when the gateway itself gave up on the turn. */
export function deferredFailedText(kind: DeferredKind = 'file'): string {
  return kind === 'tool'
    ? 'مقدرتش أكمّل شغل الملف المرة دي. مفيش حاجة اتخصمت منك، جرّب تبعته تاني.'
    : 'مقدرتش أكمّل شرح الملف المرة دي. مفيش حاجة اتخصمت منك، جرّب تبعته تاني.';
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
    kind: state.kind === 'voice' ? 'voice' : state.kind === 'tool' ? 'tool' : 'file',
    gatewayId: String(state.gatewayId),
    gatewayConversation: String(state.gatewayConversation || ''),
    createdAt: String(state.createdAt),
    filePath: state.filePath ? String(state.filePath) : undefined,
    fileExpiresAt: state.fileExpiresAt ? String(state.fileExpiresAt) : undefined,
    delayNoticeAt: state.delayNoticeAt ? String(state.delayNoticeAt) : undefined,
    wantsAudio: state.wantsAudio === true,
    wantsPdf: state.wantsPdf === true,
    requestId: state.requestId ? String(state.requestId) : undefined,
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
    wantsAudio?: boolean;
    wantsPdf?: boolean;
    fetchFn?: typeof fetch;
    now?: number;
  },
): Promise<DeferredStart> {
  const headers = serviceHeaders(env);
  if (!headers) return { ok: false, reason: 'no-service-key' };
  const now = input.now ?? Date.now();
  const fetchFn = input.fetchFn ?? fetch;
  // The conversation id is client-supplied and this insert runs with the service role, which
  // bypasses RLS: without an ownership check a member could write the deferred reply (and its
  // follow-up explanation) into another member's conversation. Verify the row belongs to the
  // caller before anything is written; an unverified id degrades to no conversation, never to
  // someone else's thread.
  let ownedConversationId: string | null = null;
  if (input.conversationId) {
    try {
      const check = await fetchFn(
        `${baseUrl(env)}/rest/v1/cosmo_conversations?id=eq.${encodeURIComponent(input.conversationId)}&user_id=eq.${encodeURIComponent(input.userId)}&select=id&limit=1`,
        { headers },
      );
      if (check.ok) {
        const rows = (await check.json().catch(() => [])) as Array<{ id?: unknown }>;
        if (Array.isArray(rows) && rows.some(row => String(row?.id || '') === input.conversationId)) {
          ownedConversationId = input.conversationId;
        }
      }
    } catch {
      ownedConversationId = null;
    }
  }
  const secret = String(env.COSMO_USERREF_SECRET || '').trim();
  let gatewayConversation = '';
  let gatewayId = '';
  const requestId = crypto.randomUUID();
  try {
    gatewayConversation = await anonymousConversationRef(input.userId, input.conversationId);
    const userRef = secret ? await memberRef(secret, input.userId) : gatewayConversation;
    const call = gatewayFetch(env, fetchFn);
    const created = await call('/v1/messages', {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...(env.COSMO_CLIENT_TOKEN ? { authorization: `Bearer ${env.COSMO_CLIENT_TOKEN}` } : {}) },
      body: JSON.stringify({
        kind: 'explain',
        request_id: requestId,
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
    wantsAudio: input.wantsAudio === true,
    wantsPdf: input.wantsPdf === true,
    requestId,
  };
  const text = deferredInstantText(input.kind);
  const row = {
    user_id: input.userId,
    role: 'cosmo',
    text,
    had_image: false,
    conversation_id: ownedConversationId,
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
 * Media in the reply is finished here: agent links are re-hosted behind our signed door, bare
 * audio/PDF links become a player / PDF card with the link hidden, and a voice request answered in
 * text only is spoken by the worker and appended as a player.
 */
async function writeFollowUp(
  env: Env,
  fetchFn: typeof fetch,
  row: DeferredMessageRow,
  text: string,
  origin = '',
  idSuffix = '',
  state?: DeferredState | null,
  media?: ReplyMediaDeps,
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
    body = normalizeReplyMediaLinks(body);
    if (state?.wantsAudio) {
      body = await enrichReplyWithAudio(env, { userId: row.user_id, text: body, origin }, media);
    } else if (state?.wantsPdf) {
      body = noteMissingPdf(body);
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

export interface DeferredPollDeps {
  fetchFn?: typeof fetch;
  now?: () => number;
  /** Test seam / alternative model for the pool agent. */
  callModel?: (prompt: string) => Promise<{ text: string; provider?: string }>;
  media?: ReplyMediaDeps;
}

interface GatewayPendingMessage {
  id: string;
  message: string;
  conversation_id?: string | null;
  request_id?: string | null;
}

/**
 * The pool agent for one deferred turn: claim this exact gateway job, run
 * the model on this chat's composed context, reply on the same gateway_id.
 * Returns the reply text, or null when the job is not ours to run (pool
 * busy, another agent claimed it, ids do not match) — the turn then stays
 * pending for the next poll instead of being answered from mixed context.
 */
async function runDeferredPoolAgent(
  env: Env,
  fetchFn: typeof fetch,
  row: DeferredMessageRow,
  state: DeferredState,
  pendingMessage: GatewayPendingMessage | undefined,
  deps: DeferredPollDeps,
): Promise<string | null> {
  if (!env.COSMO_ASSISTANT_TOKEN || !pendingMessage?.message) return null;
  if (pendingMessage.conversation_id && state.gatewayConversation
    && pendingMessage.conversation_id !== state.gatewayConversation) return null;
  if (pendingMessage.request_id && state.requestId
    && pendingMessage.request_id !== state.requestId) return null;
  const call = gatewayFetch(env, fetchFn);
  const claimed = await call('/v1/assistant/claim', {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` },
    body: JSON.stringify({ id: state.gatewayId }),
  }).catch(() => null);
  if (!claimed?.ok) return null;
  const claimBody = (await claimed.json().catch(() => null)) as { claim_token?: unknown } | null;
  const claimToken = typeof claimBody?.claim_token === 'string' ? claimBody.claim_token : '';
  const callModel = deps.callModel || (async (prompt: string) => {
    const result = await generateWithProviderChain(env, [{ role: 'user', content: prompt }], {
      timeoutMs: 90_000,
      preferInception: true,
    });
    return { text: result.text, provider: `${result.provider}/${result.model}` };
  });
  const answer = await callModel(pendingMessage.message);
  if (!answer.text?.trim()) return null;
  const reply = answer.text.trim().slice(0, 12_000);
  const replied = await call('/v1/assistant/reply', {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` },
    body: JSON.stringify({ id: state.gatewayId, claim_token: claimToken, reply }),
  }).catch(() => null);
  return replied?.ok ? reply : null;
}

/**
 * One poll: pending turns are handled in parallel through the bounded agent
 * pool (one lane per conversation, so chats never mix and one chat stays in
 * order). A reply inside the window is written as a new message in the same
 * conversation; a turn past the window, or one the gateway dropped, is
 * closed with a sentence the member can act on; a turn still running after
 * sixty seconds gets one delay message instead of silence.
 */
export async function pollDeferredReplies(
  env: Env,
  deps: DeferredPollDeps = {},
): Promise<{ checked: number; delivered: number; closed: number }> {
  const fetchFn = deps.fetchFn ?? fetch;
  const now = deps.now ?? Date.now;
  const rows = await readPending(env, fetchFn);
  // The gateway hands out at most the free pool slots, oldest first, one
  // turn per conversation: that list is the dispatch decision, not ours.
  const pendingById = new Map<string, GatewayPendingMessage>();
  if (env.COSMO_ASSISTANT_TOKEN && rows.length) {
    const pending = await gatewayFetch(env, fetchFn)('/v1/assistant/pending?limit=20', {
      headers: { authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` },
    }).catch(() => null);
    if (pending?.ok) {
      const body = (await pending.json().catch(() => null)) as { messages?: GatewayPendingMessage[] } | null;
      for (const message of body?.messages ?? []) {
        if (message?.id) pendingById.set(message.id, message);
      }
    }
  }
  let delivered = 0;
  let closed = 0;
  const processRow = async (row: DeferredMessageRow): Promise<void> => {
    const state = readDeferredState(row);
    if (!state) return;
    if (deferredIsTooLate(state.createdAt, now())) {
      if (await writeFollowUp(env, fetchFn, row, deferredLateText(state.kind))) {
        await markRow(env, fetchFn, row, { ...state, status: 'late' });
        closed += 1;
      }
      return;
    }
    // Trusted server bearer: with ENFORCE_READ_TOKEN on, a tokenless poll is
    // refused, and this cron cannot hold the per-message read token without
    // persisting it. The gateway accepts the assistant bearer for polling.
    const status = await gatewayFetch(env, fetchFn)(
      `/v1/messages/${encodeURIComponent(state.gatewayId)}`,
      env.COSMO_ASSISTANT_TOKEN
        ? { headers: { authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` } }
        : undefined,
    ).catch(() => null);
    if (!status || !status.ok) return;
    let body = (await status.json().catch(() => null)) as { status?: string; reply?: string; fallback?: boolean; delay_message?: unknown } | null;
    if (!body) return;
    if (body.status !== 'done' && !body.fallback && body.status !== 'expired' && !personalMuseMode(env)) {
      // Nobody external is coming: the pool agent answers this turn now.
      // In personal-Muse mode this claim is forbidden: the owner's Muse
      // answers through the gateway himself, and this cron only delivers.
      const pendingMessage = pendingById.get(state.gatewayId);
      if (pendingMessage) {
        const reply = await runInAgentPool(env, {
          kind: 'cosmo-deferred',
          requestId: state.requestId || state.gatewayId,
          gatewayId: state.gatewayId,
          uid: state.gatewayConversation || row.id,
          conversationId: state.gatewayConversation || undefined,
          laneKey: state.gatewayConversation || row.conversation_id || row.id,
          isolationKey: `cosmo-deferred:${state.gatewayId}`,
        }, () => runDeferredPoolAgent(env, fetchFn, row, state, pendingMessage, deps), {
          timeoutMs: 120_000,
          queueTimeoutMs: 30_000,
        }).catch(error => {
          console.warn('Deferred pool agent could not answer', error);
          return null;
        });
        if (reply) body = { status: 'done', reply };
      }
    }
    const waitingMs = now() - Date.parse(state.createdAt);
    if (body.status !== 'done' && !body.fallback && body.status !== 'expired' && !state.delayNoticeAt && waitingMs >= DEFERRED_DELAY_NOTICE_MS) {
      const notice = typeof body.delay_message === 'string' && body.delay_message.trim()
        ? body.delay_message.trim()
        : deferredDelayText(state.kind);
      if (await writeFollowUp(env, fetchFn, row, notice, '', 'delay-')) {
        await markRow(env, fetchFn, row, { ...state, delayNoticeAt: new Date(now()).toISOString() });
      }
      return;
    }
    if (body.status === 'done' && typeof body.reply === 'string' && body.reply.trim()) {
      if (await writeFollowUp(env, fetchFn, row, body.reply.trim(), workerOrigin(env), '', state, deps.media)) {
        await markRow(env, fetchFn, row, { ...state, status: 'done' });
        delivered += 1;
        // A tool job is charged when its result actually lands, not when it
        // is accepted: a job that fails or arrives late costs the member
        // nothing, and a delivered file/image counts against the same daily
        // caps the deterministic tools check before they run.
        if (state.kind === 'tool') {
          const link = /\]\((https?:\/\/[^)\s]+)\)/.exec(body.reply)?.[1] || '';
          if (link) {
            if (/\.(?:png|jpe?g|webp)(?:\?|$)/i.test(link)) {
              await logAiPerformance(env, '', {
                user_id: row.user_id, operation: 'image_generate', provider: 'cosmo-gateway',
                model: 'agent-pool', status: 'success', latency_ms: 0,
              }).catch(() => undefined);
            } else {
              await logCosmoFileGenerated(env, '', row.user_id).catch(() => undefined);
            }
          }
        }
      }
      return;
    }
    if (body.fallback || body.status === 'expired') {
      if (await writeFollowUp(env, fetchFn, row, deferredFailedText(state.kind))) {
        await markRow(env, fetchFn, row, { ...state, status: 'failed' });
        closed += 1;
      }
    }
  };
  await Promise.all(rows.map(row => processRow(row).catch(error => {
    console.warn('Deferred reply poll row failed', error);
  })));
  return { checked: rows.length, delivered, closed };
}

/** Deletes the uploaded Cosmo chat files whose three days are up. Nothing a member sent stays stored for its own sake. */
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
