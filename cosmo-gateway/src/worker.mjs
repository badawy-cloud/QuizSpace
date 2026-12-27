// Cosmo Assistant Gateway — prototype
// Youssef owns this API. An external assistant (e.g. Instinct) connects TO it:
//   Cosmo/user -> POST /v1/messages -> queue
//   Assistant  -> GET  /v1/assistant/pending   (Bearer ASSISTANT_TOKEN)
//   Assistant  -> POST /v1/assistant/claim     (Bearer)
//   Assistant  -> POST /v1/assistant/reply     (Bearer)
//   Cosmo/user -> GET  /v1/messages/:id        (poll for reply; expired => fallback)
//
// Storage: Cloudflare KV binding COSMO_KV if present, else in-memory (local/tests).
// No private data: only the message text + an opaque user_ref the caller chooses.

const TTL_MS = 10 * 60 * 1000;          // message expires after 10 minutes
const CLAIM_LEASE_MS = 2 * 60 * 1000;   // claimed message returns to queue after 2 min without reply
const MAX_MESSAGE = 4000;
const MAX_REPLY = 12000;

const memory = new Map();
const rate = new Map();

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), { status, headers: { 'content-type': 'application/json' } });
}
function now() { return Date.now(); }
function id() { return crypto.randomUUID(); }

async function storeGet(env, key) {
  if (env?.STORE) return (await env.STORE.get(key)) ?? null; // Durable Object storage
  if (env?.COSMO_KV) { const v = await env.COSMO_KV.get(key); return v ? JSON.parse(v) : null; }
  return memory.get(key) ?? null;
}
async function storePut(env, key, val) {
  if (env?.STORE) return env.STORE.put(key, val);
  if (env?.COSMO_KV) return env.COSMO_KV.put(key, JSON.stringify(val), { expirationTtl: 3600 });
  memory.set(key, val);
}
async function storeList(env) {
  if (env?.STORE) {
    const map = await env.STORE.list({ prefix: 'msg:' });
    return [...map.values()];
  }
  if (env?.COSMO_KV) {
    const { keys } = await env.COSMO_KV.list({ prefix: 'msg:' });
    const out = [];
    for (const k of keys) { const v = await storeGet(env, k.name); if (v) out.push(v); }
    return out;
  }
  return [...memory.entries()].filter(([k]) => k.startsWith('msg:')).map(([, v]) => v);
}

function rateLimited(key, limit) {
  const t = now(), bucket = Math.floor(t / 60000);
  const k = `${key}:${bucket}`;
  const n = (rate.get(k) ?? 0) + 1;
  rate.set(k, n);
  if (rate.size > 5000) rate.clear();
  return n > limit;
}

function tokenOk(req, env) {
  const expected = env?.ASSISTANT_TOKEN;
  if (!expected) return false;
  const got = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (got.length !== expected.length) return false;
  let diff = 0;
  for (let i = 0; i < got.length; i++) diff |= got.charCodeAt(i) ^ expected.charCodeAt(i);
  return diff === 0;
}

function publicView(m) {
  const expired = m.status !== 'done' && now() > m.expires_at;
  return {
    id: m.id,
    status: expired ? 'expired' : m.status,
    reply: m.status === 'done' ? m.reply : null,
    fallback: expired, // Cosmo should answer with its current models instead of waiting
    created_at: m.created_at,
    expires_at: m.expires_at,
  };
}

export async function handle(req, env = {}) {
  const url = new URL(req.url);
  const path = url.pathname;
  const ip = req.headers.get('cf-connecting-ip') || 'local';

  if (path === '/health') return json({ ok: true, service: 'cosmo-gateway', version: '0.1.0-prototype' });

  // 1) Cosmo/user creates a message
  if (req.method === 'POST' && path === '/v1/messages') {
    if (rateLimited(`create:${ip}`, 30)) return json({ error: 'rate_limited' }, 429);
    let body; try { body = await req.json(); } catch { return json({ error: 'bad_json' }, 400); }
    const message = String(body?.message ?? '').trim();
    if (!message || message.length > MAX_MESSAGE) return json({ error: 'message_required_max_4000' }, 400);
    const m = {
      id: id(), message,
      user_ref: String(body?.user_ref ?? '').slice(0, 64) || null, // opaque, never email/name
      status: 'pending', reply: null, claimed_until: null,
      created_at: now(), expires_at: now() + TTL_MS,
    };
    await storePut(env, `msg:${m.id}`, m);
    return json(publicView(m), 201);
  }

  // 2) Cosmo/user polls status/reply
  const statusMatch = path.match(/^\/v1\/messages\/([0-9a-f-]{36})$/);
  if (req.method === 'GET' && statusMatch) {
    const m = await storeGet(env, `msg:${statusMatch[1]}`);
    if (!m) return json({ error: 'not_found' }, 404);
    return json(publicView(m));
  }

  // Assistant-only endpoints below
  if (path.startsWith('/v1/assistant/')) {
    if (!tokenOk(req, env)) return json({ error: 'unauthorized' }, 401);
    if (rateLimited(`assistant:${ip}`, 240)) return json({ error: 'rate_limited' }, 429);

    if (req.method === 'GET' && path === '/v1/assistant/pending') {
      const limit = Math.min(20, Math.max(1, Number(url.searchParams.get('limit') || 5)));
      const all = (await storeList(env))
        .filter(m => m.status === 'pending' && now() <= m.expires_at)
        .sort((a, b) => a.created_at - b.created_at)
        .slice(0, limit)
        .map(m => ({ id: m.id, message: m.message, user_ref: m.user_ref, created_at: m.created_at, expires_at: m.expires_at }));
      return json({ messages: all });
    }

    if (req.method === 'POST' && (path === '/v1/assistant/claim' || path === '/v1/assistant/reply')) {
      let body; try { body = await req.json(); } catch { return json({ error: 'bad_json' }, 400); }
      const m = await storeGet(env, `msg:${body?.id}`);
      if (!m) return json({ error: 'not_found' }, 404);
      if (m.status === 'done') return json({ error: 'already_done' }, 409);
      if (now() > m.expires_at) return json({ error: 'expired', fallback: true }, 410);

      if (path.endsWith('/claim')) {
        if (m.status === 'claimed' && m.claimed_until > now()) return json({ error: 'already_claimed' }, 409);
        m.status = 'claimed'; m.claimed_until = now() + CLAIM_LEASE_MS;
        await storePut(env, `msg:${m.id}`, m);
        return json({ id: m.id, status: 'claimed', claimed_until: m.claimed_until });
      }
      const reply = String(body?.reply ?? '').trim();
      if (!reply || reply.length > MAX_REPLY) return json({ error: 'reply_required_max_12000' }, 400);
      m.status = 'done'; m.reply = reply; m.replied_at = now();
      await storePut(env, `msg:${m.id}`, m);
      return json({ id: m.id, status: 'done' });
    }
  }

  return json({ error: 'not_found' }, 404);
}

// Single Durable Object holds the queue (strongly consistent, no KV needed).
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
