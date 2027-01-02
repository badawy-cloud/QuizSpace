// Cosmo Assistant Gateway — hardened v2
// Youssef owns this API. External assistant connects TO it.
//   Client    -> POST /v1/messages           (Bearer CLIENT_TOKEN when configured)
//   Assistant -> GET  /v1/assistant/pending  (Bearer ASSISTANT_TOKEN)
//   Assistant -> POST /v1/assistant/claim    (Bearer; returns claim_token)
//   Assistant -> POST /v1/assistant/reply    (Bearer + claim_token when claimed)
//   Client    -> GET  /v1/messages/:id       (read_token header when issued+enforced)
//
// Security notes:
// - Fail closed: assistant endpoints require ASSISTANT_TOKEN; if CLIENT_TOKEN
//   is configured, message creation requires it too (roll out client first,
//   then set the secret — no downtime, no unauthenticated queue injection).
// - Privacy: expired messages are deleted; done replies are deleted after
//   DONE_RETENTION_MS. Nothing is kept forever.
// - Reply/message links: only https, no credentials-in-URL, no private /
//   loopback / link-local hosts (SSRF / phishing guard for rendered cards).
// - Rate limits + queue caps + per-user daily cap are stored in the Durable
//   Object (survive isolate restarts), not process memory.
// - Idempotency-Key on create prevents duplicate queue entries on retries.

const TTL_MS = 10 * 60 * 1000;
// A claimed job whose holder heartbeats is actively being worked, so the
// heartbeat extends its expiry — bounded by this total job life, which
// matches the QuizSpace worker's 30-minute study-explain/deferred wait
// window. Before this, a job expired 10 minutes after creation no matter
// how often the holder heartbeated, and a long explain reply that needed
// one shortening round-trip died with it (2027-01-02 incident).
const MAX_JOB_LIFE_MS = 30 * 60 * 1000;
// File jobs in personal-Muse mode wait for a hook wake + agent spawn, so
// they get a longer queue life; still bounded and swept after expiry.
const FILE_TTL_MS = 30 * 60 * 1000;
const CLAIM_LEASE_MS = 2 * 60 * 1000;
const DONE_RETENTION_MS = 30 * 60 * 1000;
const MAX_MESSAGE = 4000;
const MAX_REPLY = 12000;
const MAX_BODY_BYTES = 32768;
// Extractor normalization jobs (2026-12-28): a member's file chunk travels
// through this queue carrying only request_id + gateway_id + anonymous uid,
// an isolated server-side worker rewrites its formatting, and the canonical
// text returns through the same request. File text is larger than a chat
// message and may legitimately contain URLs, so this kind gets its own
// limits and skips the rendered-link guard (the reply is parsed as data by
// the extractor, never rendered as links). Authenticated client only: the
// QuizSpace worker already applied the member's plan quota upstream.
const EXTRACT_KIND = 'extract-normalize';
// Generation jobs (2026-12-28) travel the same queue shape, separate kind and
// separate daily counter: extraction and generation never share a budget.
const GENERATE_KIND = 'generate-questions';
// Answer-review jobs (2027-01-01): post-extraction solving batches that carry
// the member's file (attachment text or a source excerpt) travel this queue
// in personal-Muse mode instead of an external provider. Same file-job
// shape: authenticated worker only, own daily counter, reply parsed as JSON
// data by the worker, never rendered as links.
const ANSWER_REVIEW_KIND = 'answer-review';
const FILE_KINDS = new Set([EXTRACT_KIND, GENERATE_KIND, ANSWER_REVIEW_KIND]);
// Personal-Muse single job (2026-12-30): one job carries the whole prompt +
// spread-sampled material (48k) + custom instruction, so the old 16k cap
// rejected every large-file job at create (400) before it ever queued —
// the member saw a provider-refusal line in <1min despite the 570s deadline.
const MAX_EXTRACT_MESSAGE = 64000;
const MAX_EXTRACT_REPLY = 60000; // 30 Arabic questions as JSON can pass 20k chars
const MAX_EXTRACT_BODY_BYTES = 131072;
const MAX_PENDING_EXTRACT_PER_USER = 12;
const EXTRACT_DAILY_LIMIT = 600;
const MAX_PENDING_GLOBAL = 200;
const MAX_PENDING_PER_USER = 3;
const DAILY_LIMIT_PER_USER = 50; // no-plan fallback; env override DAILY_LIMIT
// Per-package ceilings, aligned with QuizSpace's explain caps (worker/src/aiDailyCaps.ts):
// the gateway is the explain path, so one member gets the same daily number either way in.
// A plan is honoured only from an authenticated client (CLIENT_TOKEN): the plan is read
// server-side from the member's row by the QuizSpace worker, never sent by the member.
const PLAN_DAILY_LIMITS = { free: 10, silver: 50, gold: 150, diamond: 300 };
const DELAY_NOTICE_AFTER_MS = 60 * 1000;
// Long poll: GET /v1/messages/:id?wait=N holds the request until the job is
// done or N seconds pass, so a waiting caller spends one call per N seconds.
const MAX_LONG_POLL_S = 25;
const LONG_POLL_TICK_MS = 1000;
// Isolated agent pool (2026-12-28): extraction, generation and Cosmo jobs
// run in bounded parallel slots, enforced HERE on claims because this
// Durable Object is the one place every isolate and assistant shares — a
// per-isolate bound would multiply with every new isolate. Configurable
// via AGENT_POOL_CONCURRENCY (default 4, clamped 1..16); jobs beyond the
// bound stay pending in the queue instead of running unbounded.
const DEFAULT_POOL_CONCURRENCY = 4;
// A Cosmo turn carries its full conversation context (the worker composes
// up to ~28k chars). That size is honoured only from the authenticated
// QuizSpace worker; an unauthenticated create keeps the small chat limit.
const MAX_COSMO_MESSAGE = 32000;
const MAX_BODY_BYTES_AUTHENTICATED = 262144; // 64k Arabic chars ~= 128k UTF-8 bytes + envelope

function poolConcurrency(env) {
  const parsed = Number(env?.AGENT_POOL_CONCURRENCY);
  if (!Number.isFinite(parsed)) return DEFAULT_POOL_CONCURRENCY;
  return Math.min(16, Math.max(1, Math.floor(parsed)));
}
function claimedActive(all) {
  return all.filter(m => m.status === 'claimed' && m.claimed_until > now() && now() <= m.expires_at);
}
function poolStats(env, all) {
  const claimed = claimedActive(all).length;
  const queued = all.filter(m => m.status === 'pending' && now() <= m.expires_at).length;
  const concurrency = poolConcurrency(env);
  return { concurrency, claimed, queued, available: Math.max(0, concurrency - claimed) };
}
// One chat, one agent at a time: a non-file job may not be handed out or
// claimed while an earlier job for the same conversation is pending or
// claimed, so two turns of one chat can never run (or answer) out of order
// or mix. File chunks are exempt: chunks of one extraction are independent
// and identified by chunk index, and parallel chunks are the point.
function conversationBlocked(all, candidate) {
  if (FILE_KINDS.has(candidate.kind) || !candidate.conversation_id) return false;
  return all.some(m => m.id !== candidate.id
    && m.conversation_id === candidate.conversation_id
    && !FILE_KINDS.has(m.kind)
    && now() <= m.expires_at
    && (m.status === 'claimed' && m.claimed_until > now()
      // Sequence, not the clock: two turns created in the same millisecond
      // still have an order, and the lane must honour it.
      || (m.status === 'pending' && (m.seq ?? 0) < (candidate.seq ?? 0))));
}

const memory = new Map();

function json(obj, status = 200, extra = {}) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      'x-content-type-options': 'nosniff',
      'referrer-policy': 'no-referrer',
      ...extra,
    },
  });
}
const now = () => Date.now();

async function storeGet(env, key) {
  if (env?.STORE) return (await env.STORE.get(key)) ?? null;
  return memory.get(key) ?? null;
}
async function storePut(env, key, val) {
  if (env?.STORE) return env.STORE.put(key, val);
  memory.set(key, val);
}
async function storeDelete(env, key) {
  if (env?.STORE) return env.STORE.delete(key);
  memory.delete(key);
}
async function storeList(env, prefix) {
  if (env?.STORE) {
    const map = await env.STORE.list({ prefix });
    return [...map.entries()].map(([k, v]) => [k, v]);
  }
  return [...memory.entries()].filter(([k]) => k.startsWith(prefix));
}

// Persistent fixed-window rate limit in DO storage.
async function rateLimited(env, key, limit, windowMs = 60000) {
  const bucket = Math.floor(now() / windowMs);
  const k = `rate:${key}:${bucket}`;
  const n = ((await storeGet(env, k)) ?? 0) + 1;
  await storePut(env, k, n);
  return n > limit;
}

async function sha256Hex(s) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s));
  return [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, '0')).join('');
}
// Constant-time compare over digests (no length leak).
async function tokenOk(got, expected) {
  if (!expected || !got) return false;
  const [a, b] = await Promise.all([sha256Hex(got), sha256Hex(expected)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
const bearer = req => (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '').trim();

const PRIVATE_HOST = /^(localhost|.*\.local|.*\.internal)$/i;
function isPrivateIp(host) {
  if (/^\d+\.\d+\.\d+\.\d+$/.test(host)) {
    const [a, b] = host.split('.').map(Number);
    return a === 10 || a === 127 || a === 0 || (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) || (a === 169 && b === 254) || a >= 224;
  }
  const h = host.toLowerCase();
  return h === '::1' || h.startsWith('fe80:') || h.startsWith('fc') || h.startsWith('fd');
}
// Every URL in text must be https, credential-free, public host.
function linksSafe(text) {
  const urls = text.match(/https?:\/\/[^\s<>"')\]]+/gi) || [];
  for (const raw of urls) {
    let u;
    try { u = new URL(raw.replace(/[.,;:]$/, '')); } catch { return false; }
    if (u.protocol !== 'https:') return false;
    if (u.username || u.password) return false;
    if (PRIVATE_HOST.test(u.hostname) || isPrivateIp(u.hostname)) return false;
  }
  // A scheme is only a link when it is used as one. The bare word-colon
  // form matched ordinary document headers — every attached-file turn
  // carries «File: name.docx» in its SOURCE DOCUMENT block, so the guard
  // rejected each one at create (unsafe_link_in_message) and Cosmo
  // answered generic unavailability instead of explaining the file.
  if (/(?:^|[\s("'<\[])(?:javascript|vbscript):\S/i.test(text)) return false;
  if (/\bdata:(?:[a-z]+\/[a-z0-9.+-]+)?[;,]/i.test(text)) return false;
  if (/\bfile:\/\//i.test(text)) return false;
  return true;
}

const REPLY_TRUNCATION_NOTE = '\n\n> ملحوظة: الشرح كان أطول من الحد المسموح، فاتقص عند آخر قسم كامل. اطلب شرح الجزء اللي ناقص لوحده لو محتاجه.';

// An over-long explain/chat reply is truncated at the last section or
// paragraph boundary that fits, with an honest note, instead of being
// refused outright — a refused reply loses the whole answer and the job
// then expires before a shortened one can arrive. File kinds keep the
// hard refusal: their replies are parsed as data (JSON/text protocols),
// where a truncated body is corrupt, not shorter.
export function truncateReplyAtBoundary(reply, max) {
  const text = String(reply || '').trim();
  if (text.length <= max) return text;
  const budget = Math.max(0, max - REPLY_TRUNCATION_NOTE.length);
  const head = text.slice(0, budget);
  // Prefer the last section heading: a paragraph break just after a heading
  // would otherwise keep the heading and orphan it from its body.
  const heading = head.lastIndexOf('\n# ');
  const boundary = heading > budget * 0.5 ? heading : head.lastIndexOf('\n\n');
  const cut = boundary > budget * 0.5 ? head.slice(0, boundary).trimEnd() : head.trimEnd();
  return `${cut}${REPLY_TRUNCATION_NOTE}`;
}

async function readJson(req, maxBytes = MAX_BODY_BYTES) {
  const ct = req.headers.get('content-type') || '';
  if (!ct.includes('application/json')) return { error: 'content_type_must_be_json' };
  const len = Number(req.headers.get('content-length') || 0);
  if (len > maxBytes) return { error: 'body_too_large', status: 413 };
  const text = await req.text();
  if (text.length > maxBytes) return { error: 'body_too_large', status: 413 };
  try { return { body: JSON.parse(text) }; } catch { return { error: 'bad_json' }; }
}

function publicView(m) {
  const expired = m.status !== 'done' && now() > m.expires_at;
  const waitingMs = now() - m.created_at;
  return {
    id: m.id,
    gateway_id: m.id,
    kind: m.kind || 'explain',
    request_id: m.request_id || null,
    uid: m.user_ref || null,
    status: expired ? 'expired' : m.status,
    reply: m.status === 'done' ? m.reply : null,
    fallback: expired,
    // Delay notice: client shows this instead of silent waiting.
    delay_message: !expired && m.status !== 'done' && waitingMs > DELAY_NOTICE_AFTER_MS
      ? 'الشرح بياخد وقت أطول من المعتاد، لسه شغالين عليه وهيوصلك هنا.'
      : null,
    created_at: m.created_at,
    expires_at: m.expires_at,
  };
}

// Privacy sweep: delete expired + old done messages and stale rate keys.
async function sweep(env) {
  const t = now();
  for (const [k, m] of await storeList(env, 'msg:')) {
    // Incognito (no_store) turns: the done reply is deleted on first read
    // (below); if nobody reads it, five minutes is the ceiling, not thirty.
    const doneRetention = m.no_store ? 5 * 60 * 1000 : DONE_RETENTION_MS;
    if (m.status === 'done' && t > (m.replied_at || m.created_at) + doneRetention) await storeDelete(env, k);
    else if (m.status !== 'done' && t > m.expires_at + 60000) await storeDelete(env, k);
  }
  const curBucket = Math.floor(t / 60000);
  for (const [k] of await storeList(env, 'rate:')) {
    const bucket = Number(k.split(':').pop());
    if (Number.isFinite(bucket) && bucket < curBucket - 2) await storeDelete(env, k);
  }
  for (const [k, v] of await storeList(env, 'idem:')) {
    if (t > v.expires_at) await storeDelete(env, k);
  }
}

export async function handle(req, env = {}) {
  const url = new URL(req.url);
  const path = url.pathname;
  const ip = req.headers.get('cf-connecting-ip') || 'local';

  if (path === '/health') {
    if (req.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
    return json({
      ok: true, service: 'cosmo-gateway', version: '2.3.0-agent-pool', pool_concurrency: poolConcurrency(env),
      // Enforcement state is not a secret; exposing it lets the owner verify
      // the flags are really on without reading secret values.
      enforce_claim_token: env.ENFORCE_CLAIM_TOKEN === '1',
      enforce_read_token: env.ENFORCE_READ_TOKEN === '1',
    });
  }

  // Wake signal for the owner's Muse hook: counts only, never ids or
  // content, so the polling hook needs no secret. Claiming/replying still
  // require ASSISTANT_TOKEN.
  if (path === '/v1/assistant/pending-count') {
    if (req.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
    if (await rateLimited(env, `pendingcount:${ip}`, 120)) return json({ error: 'rate_limited' }, 429);
    const all = (await storeList(env, 'msg:')).map(([, v]) => v);
    const pending = all.filter(m => m.status === 'pending' && now() <= m.expires_at);
    const oldest = pending.reduce((a, m) => Math.min(a, m.created_at), Number.POSITIVE_INFINITY);
    return json({
      pending: pending.length,
      file_pending: pending.filter(m => FILE_KINDS.has(m.kind)).length,
      oldest_age_ms: pending.length ? now() - oldest : 0,
      pool: poolStats(env, all),
    });
  }

  // 1) Client creates a message
  if (path === '/v1/messages') {
    if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
    // Auth first (when configured), then rate limit — unauthenticated floods
    // never reach the queue.
    const clientAuthenticated = Boolean(env.CLIENT_TOKEN) && await tokenOk(bearer(req), env.CLIENT_TOKEN);
    if (env.CLIENT_TOKEN && !clientAuthenticated) {
      if (await rateLimited(env, `authfail:${ip}`, 20)) return json({ error: 'rate_limited' }, 429);
      return json({ error: 'unauthorized' }, 401);
    }
    if (await rateLimited(env, `create:${ip}`, 60)) return json({ error: 'rate_limited' }, 429);
    const { body, error, status } = await readJson(req, MAX_BODY_BYTES_AUTHENTICATED);
    if (error) return json({ error }, status || 400);
    const kind = FILE_KINDS.has(body?.kind) ? body.kind : 'explain';
    if (body?.kind !== undefined && kind === 'explain' && body.kind !== 'explain') {
      return json({ error: 'bad_kind' }, 400);
    }
    // Extractor jobs fail closed: only the authenticated QuizSpace worker may
    // queue a member's file, and only with request_id + anonymous uid.
    const requestId = typeof body?.request_id === 'string' ? body.request_id.slice(0, 80) : null;
    if (requestId && !/^[A-Za-z0-9:_-]+$/.test(requestId)) return json({ error: 'bad_request_id' }, 400);
    if (FILE_KINDS.has(kind)) {
      if (!clientAuthenticated) return json({ error: 'unauthorized' }, 401);
      if (!requestId) return json({ error: 'bad_request_id' }, 400);
      if (typeof body.user_ref !== 'string' || !body.user_ref.trim()) return json({ error: 'uid_required' }, 400);
    }
    if (typeof body?.message !== 'string') return json({ error: 'message_required' }, 400);
    const message = body.message.trim();
    const maxMessage = FILE_KINDS.has(kind) ? MAX_EXTRACT_MESSAGE : clientAuthenticated ? MAX_COSMO_MESSAGE : MAX_MESSAGE;
    if (!message || message.length > maxMessage) return json({ error: `message_required_max_${maxMessage}` }, 400);
    // The link guard protects rendered text. An authenticated explain
    // message is a prompt to the answering agent — it legitimately
    // carries an attached file's extracted text, links and all, exactly
    // like the file kinds above; the reply guard still applies to what
    // the member sees. Unauthenticated creates keep the guard.
    if (!FILE_KINDS.has(kind) && !clientAuthenticated && !linksSafe(message)) return json({ error: 'unsafe_link_in_message' }, 400);
    const userRef = typeof body.user_ref === 'string' ? body.user_ref.slice(0, 64) : null;
    if (userRef && !/^[A-Za-z0-9:_-]+$/.test(userRef)) return json({ error: 'bad_user_ref' }, 400);
    const conversationId = typeof body.conversation_id === 'string'
      ? body.conversation_id.slice(0, 64) : null;
    if (conversationId && !/^[A-Za-z0-9:_-]+$/.test(conversationId)) return json({ error: 'bad_conversation_id' }, 400);
    const plan = typeof body.plan === 'string' && Object.hasOwn(PLAN_DAILY_LIMITS, body.plan) ? body.plan : null;
    if (body.plan !== undefined && !plan) return json({ error: 'bad_plan' }, 400);

    // Idempotency: same key returns the same message, no duplicate queueing.
    const idemKey = req.headers.get('idempotency-key');
    if (idemKey) {
      if (!/^[A-Za-z0-9:_-]{8,128}$/.test(idemKey)) return json({ error: 'bad_idempotency_key' }, 400);
      const prev = await storeGet(env, `idem:${idemKey}`);
      if (prev) {
        const m = await storeGet(env, `msg:${prev.id}`);
        if (m) return json({ ...publicView(m), read_token: prev.read_token, deduplicated: true }, 200);
      }
    }
    await sweep(env);
    const all = (await storeList(env, 'msg:')).map(([, v]) => v);
    const pending = all.filter(m => m.status !== 'done' && now() <= m.expires_at);
    if (pending.length >= MAX_PENDING_GLOBAL) return json({ error: 'queue_full', fallback: true }, 503);
    const pendingCap = FILE_KINDS.has(kind) ? MAX_PENDING_EXTRACT_PER_USER : MAX_PENDING_PER_USER;
    if (userRef && pending.filter(m => m.user_ref === userRef && (m.kind || 'explain') === kind).length >= pendingCap) {
      return json({ error: 'too_many_pending_for_user', fallback: true }, 429);
    }
    // Per-user daily cap (Cairo day), counted in DO storage.
    if (userRef) {
      const day = new Date(now() + 2 * 3600000).toISOString().slice(0, 10);
      // Extractor chunks do not spend the member's explain allowance: the
      // upstream worker already charged the generation quota for the file.
      const dailyLimit = FILE_KINDS.has(kind)
        ? EXTRACT_DAILY_LIMIT
        : plan && clientAuthenticated
          ? (Number(env[`DAILY_LIMIT_${plan.toUpperCase()}`]) || PLAN_DAILY_LIMITS[plan])
          : (Number(env.DAILY_LIMIT) || DAILY_LIMIT_PER_USER);
      const dk = FILE_KINDS.has(kind) ? `daily-${kind}:${userRef}:${day}` : `daily:${userRef}:${day}`;
      const used = (await storeGet(env, dk)) ?? 0;
      if (used >= dailyLimit) {
        return json({ error: 'daily_limit_reached', daily_limit: dailyLimit, plan: plan && clientAuthenticated ? plan : null, fallback: true }, 429);
      }
      await storePut(env, dk, used + 1);
    }
    const readToken = crypto.randomUUID() + crypto.randomUUID();
    const seq = ((await storeGet(env, 'meta:seq')) ?? 0) + 1;
    await storePut(env, 'meta:seq', seq);
    const m = {
      seq,
      id: crypto.randomUUID(), message, kind, request_id: requestId,
      user_ref: userRef, conversation_id: conversationId,
      status: 'pending', reply: null, claimed_until: null, claim_token_hash: null,
      // Incognito turn: honoured only from the authenticated QuizSpace
      // worker, which sets it from the member's no-store flag. The queue
      // entry is then deleted on first done-read (poll below).
      no_store: clientAuthenticated && body?.no_store === true,
      read_token_hash: await sha256Hex(readToken),
      created_at: now(), expires_at: now() + (FILE_KINDS.has(kind) ? FILE_TTL_MS : TTL_MS),
    };
    await storePut(env, `msg:${m.id}`, m);
    if (idemKey) await storePut(env, `idem:${idemKey}`, { id: m.id, read_token: readToken, expires_at: m.expires_at });
    return json({ ...publicView(m), read_token: readToken , pool: poolStats(env, [...all, m]) }, 201);
  }

  // 2) Client polls status/reply
  const statusMatch = path.match(/^\/v1\/messages\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/);
  if (statusMatch) {
    if (req.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
    if (await rateLimited(env, `poll:${ip}`, 300)) return json({ error: 'rate_limited' }, 429);
    let m = await storeGet(env, `msg:${statusMatch[1]}`);
    if (!m) return json({ error: 'not_found' }, 404);
    // When the client presents a read token it must match; enforcement is
    // switched on with ENFORCE_READ_TOKEN=1 once the client sends it.
    const presented = req.headers.get('x-read-token');
    // A trusted server bearer (the QuizSpace worker's CLIENT_TOKEN, or the
    // assistant token) may poll without the per-message read token: the
    // deferred-reply cron creates the job in one invocation and polls it in
    // another, so it cannot hold the read token without persisting it.
    // Members hold neither secret, so enforcement against them is unchanged.
    const trustedBearer = (await tokenOk(bearer(req), env.CLIENT_TOKEN))
      || (await tokenOk(bearer(req), env.ASSISTANT_TOKEN));
    if (!trustedBearer && m.read_token_hash && (presented || env.ENFORCE_READ_TOKEN === '1')) {
      if (!presented || (await sha256Hex(presented)) !== m.read_token_hash) {
        return json({ error: 'unauthorized' }, 401);
      }
    }
    // Hold only after the token check, and count one rate-limit hit per request.
    const waitS = Math.min(MAX_LONG_POLL_S, Math.max(0, Number(url.searchParams.get('wait')) || 0));
    const holdUntil = now() + waitS * 1000;
    while (m.status !== 'done' && now() <= m.expires_at && now() < holdUntil) {
      await new Promise(r => setTimeout(r, Math.min(LONG_POLL_TICK_MS, holdUntil - now())));
      m = await storeGet(env, `msg:${statusMatch[1]}`);
      if (!m) return json({ error: 'not_found' }, 404);
    }
    if (m.status !== 'done' && now() > m.expires_at + 60000) await storeDelete(env, `msg:${m.id}`);
    const all = (await storeList(env, 'msg:')).map(([, v]) => v);
    const view = { ...publicView(m), pool: poolStats(env, all) };
    // Incognito: the first read that delivers the reply is also the delete.
    // Nothing of the turn (prompt, reply, idempotency read-token copy)
    // stays in the queue afterwards.
    if (m.no_store && m.status === 'done') {
      await storeDelete(env, `msg:${m.id}`);
      for (const [k, v] of await storeList(env, 'idem:')) {
        if (v?.id === m.id) await storeDelete(env, k);
      }
    }
    return json(view);
  }

  // Assistant-only endpoints
  if (path.startsWith('/v1/assistant/')) {
    if (!(await tokenOk(bearer(req), env.ASSISTANT_TOKEN))) {
      if (await rateLimited(env, `authfail:${ip}`, 20)) return json({ error: 'rate_limited' }, 429);
      return json({ error: 'unauthorized' }, 401);
    }
    if (await rateLimited(env, `assistant:${ip}`, 240)) return json({ error: 'rate_limited' }, 429);

    // The assistant's file door. The upload key itself never leaves the two
    // workers: the assistant authenticates here with ASSISTANT_TOKEN (as for
    // claim/reply) and this worker presents ASSISTANT_UPLOAD_KEY to the AI
    // worker, which stores the file and returns its signed link. Rotating
    // the key is changing the GitHub secret and redeploying; no client holds it.
    if (path === '/v1/assistant/upload') {
      if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
      const uploadKey = env.ASSISTANT_UPLOAD_KEY || '';
      const quizWorker = env.QUIZ_WORKER;
      if (!uploadKey || !quizWorker || typeof quizWorker.fetch !== 'function') {
        return json({ error: 'upload_not_configured' }, 503);
      }
      const declared = Number(req.headers.get('content-length') || 0);
      if (declared > 10 * 1024 * 1024) return json({ error: 'too_large', limit: 10 * 1024 * 1024 }, 413);
      const bytes = await req.arrayBuffer();
      if (!bytes.byteLength) return json({ error: 'empty' }, 400);
      if (bytes.byteLength > 10 * 1024 * 1024) return json({ error: 'too_large', limit: 10 * 1024 * 1024 }, 413);
      // The AI worker builds the signed link from the request origin, so the
      // forwarded URL must carry its real origin even over the binding.
      const origin = String(env.QUIZ_WORKER_ORIGIN || 'https://quiz-space-ai.yo01009950871.workers.dev').replace(/\/$/, '');
      let upstream;
      try {
        upstream = await quizWorker.fetch(`${origin}/api/ai/assistant/upload`, {
          method: 'POST',
          headers: {
            'content-type': req.headers.get('content-type') || 'application/octet-stream',
            'x-assistant-key': uploadKey,
          },
          body: bytes,
        });
      } catch {
        return json({ error: 'upload_upstream_failed' }, 502);
      }
      const text = await upstream.text();
      return new Response(text, {
        status: upstream.status,
        headers: { 'content-type': upstream.headers.get('content-type') || 'application/json', 'cache-control': 'no-store' },
      });
    }

    if (path === '/v1/assistant/pending') {
      if (req.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
      await sweep(env);
      let limit = Number(url.searchParams.get('limit') || 5);
      if (!Number.isFinite(limit)) limit = 5;
      limit = Math.min(20, Math.max(1, Math.floor(limit)));
      const all = (await storeList(env, 'msg:')).map(([, v]) => v);
      const pool = poolStats(env, all);
      // Pool dispatch: hand out at most the free slots, oldest first, and
      // never a second turn of a chat that already has one in flight.
      const messages = all
        .filter(m => m.status === 'pending' && now() <= m.expires_at)
        .sort((a, b) => ((a.seq ?? 0) - (b.seq ?? 0)) || (a.created_at - b.created_at))
        .filter(m => !conversationBlocked(all, m))
        .slice(0, Math.min(limit, pool.available))
        .map(m => ({
          id: m.id, gateway_id: m.id, kind: m.kind || 'explain',
          request_id: m.request_id || null, uid: m.user_ref,
          message: m.message, user_ref: m.user_ref,
          conversation_id: m.conversation_id ?? null,
          created_at: m.created_at, expires_at: m.expires_at,
        }));
      return json({ messages, pool });
    }

    if (path === '/v1/assistant/claim' || path === '/v1/assistant/reply' || path === '/v1/assistant/heartbeat') {
      if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
      const { body, error, status } = await readJson(req, MAX_EXTRACT_BODY_BYTES);
      if (error) return json({ error }, status || 400);
      if (typeof body?.id !== 'string' || !/^[0-9a-f-]{36}$/.test(body.id)) return json({ error: 'bad_id' }, 400);
      const m = await storeGet(env, `msg:${body.id}`);
      if (!m) return json({ error: 'not_found' }, 404);
      if (m.status === 'done') return json({ error: 'already_done' }, 409);
      if (now() > m.expires_at) return json({ error: 'expired', fallback: true }, 410);

      if (path.endsWith('/claim')) {
        if (m.status === 'claimed' && m.claimed_until > now()) return json({ error: 'already_claimed' }, 409);
        const all = (await storeList(env, 'msg:')).map(([, v]) => v);
        const pool = poolStats(env, all);
        if (pool.available <= 0) {
          // Every agent slot is busy: the job stays queued, the claimer
          // retries shortly. fallback stays false — this is queueing, not
          // giving up, and the delay notice covers the member's wait.
          return json({ error: 'pool_busy', fallback: false, retry_after_ms: 1000, pool }, 429);
        }
        if (conversationBlocked(all, m)) {
          return json({ error: 'conversation_busy', fallback: false, retry_after_ms: 1000, pool }, 409);
        }
        const claimToken = crypto.randomUUID() + crypto.randomUUID();
        m.status = 'claimed';
        m.claimed_until = now() + CLAIM_LEASE_MS;
        m.claim_token_hash = await sha256Hex(claimToken);
        await storePut(env, `msg:${m.id}`, m);
        return json({ id: m.id, status: 'claimed', claimed_until: m.claimed_until, claim_token: claimToken });
      }
      if (path.endsWith('/heartbeat')) {
        // Personal Muse processing can outlive the 2-minute lease; only the
        // claim holder may extend it, bounded by the job expiry.
        const presented = typeof body.claim_token === 'string' ? body.claim_token : null;
        if (!presented || !m.claim_token_hash || (await sha256Hex(presented)) !== m.claim_token_hash) {
          return json({ error: 'bad_claim_token' }, 403);
        }
        // Heartbeat = the holder is still working: extend the job expiry
        // with the lease, bounded by MAX_JOB_LIFE_MS from creation, so a
        // long explain cannot expire mid-work under an active claim.
        m.expires_at = Math.min(
          Math.max(m.expires_at, now() + CLAIM_LEASE_MS),
          (m.created_at || now()) + MAX_JOB_LIFE_MS,
        );
        m.claimed_until = Math.min(now() + CLAIM_LEASE_MS, m.expires_at);
        await storePut(env, `msg:${m.id}`, m);
        return json({ id: m.id, status: 'claimed', claimed_until: m.claimed_until, expires_at: m.expires_at });
      }
      // Reply: if a claim token was issued, the replier must present it
      // (when presented it must match; ENFORCE_CLAIM_TOKEN=1 makes it required).
      const presentedClaim = typeof body.claim_token === 'string' ? body.claim_token : null;
      if (m.claim_token_hash && (presentedClaim || env.ENFORCE_CLAIM_TOKEN === '1')) {
        if (!presentedClaim || (await sha256Hex(presentedClaim)) !== m.claim_token_hash) {
          return json({ error: 'bad_claim_token' }, 403);
        }
      }
      // Enforcement also closes the never-claimed door: with the flag on, a
      // reply to a job nobody claimed is refused, so every reply is tied to
      // exactly one claim (and its lease/pool slot).
      if (env.ENFORCE_CLAIM_TOKEN === '1' && !m.claim_token_hash) {
        return json({ error: 'claim_required' }, 403);
      }
      if (typeof body.reply !== 'string') return json({ error: 'reply_required' }, 400);
      let reply = body.reply.trim();
      const maxReply = FILE_KINDS.has(m.kind) ? MAX_EXTRACT_REPLY : MAX_REPLY;
      if (!reply) return json({ error: `reply_required_max_${maxReply}` }, 400);
      if (reply.length > maxReply) {
        if (FILE_KINDS.has(m.kind)) return json({ error: `reply_required_max_${maxReply}` }, 400);
        reply = truncateReplyAtBoundary(reply, maxReply);
      }
      if (!FILE_KINDS.has(m.kind) && !linksSafe(reply)) return json({ error: 'unsafe_link_in_reply' }, 400);
      m.status = 'done'; m.reply = reply; m.replied_at = now();
      await storePut(env, `msg:${m.id}`, m);
      return json({ id: m.id, status: 'done' });
    }
    return json({ error: 'not_found' }, 404);
  }

  return json({ error: 'not_found' }, 404);
}

export class CosmoQueue {
  constructor(state, env) { this.state = state; this.env = env; }
  fetch(req) { return handle(req, { ...this.env, STORE: this.state.storage }); }
}

export default {
  fetch(req, env) {
    if (env?.COSMO_QUEUE) {
      const stub = env.COSMO_QUEUE.get(env.COSMO_QUEUE.idFromName('main'));
      return stub.fetch(req);
    }
    return handle(req, env);
  },
};
