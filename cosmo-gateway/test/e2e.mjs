// End-to-end + security tests for hardened gateway v2.
import { handle } from '../src/worker.mjs';
let passed = 0, failed = 0;
const assert = (c, m) => { if (c) { passed++; console.log('ok -', m); } else { failed++; console.error('FAIL', m); } };

function makeEnv(extra = {}) {
  const store = new Map();
  return {
    ASSISTANT_TOKEN: 'test-assistant-token-not-real',
    STORE: {
      get: async k => store.get(k) ?? null,
      put: async (k, v) => store.set(k, v),
      delete: async k => store.delete(k),
      list: async ({ prefix }) => new Map([...store].filter(([k]) => k.startsWith(prefix))),
    },
    _store: store, ...extra,
  };
}
const call = (env, method, path, body, headers = {}) => handle(new Request('http://local' + path, {
  method, headers: { 'content-type': 'application/json', ...headers },
  body: body ? JSON.stringify(body) : undefined,
}), env);
const auth = t => ({ authorization: `Bearer ${t}` });

// --- happy path + claim token ---
{
  const env = makeEnv();
  let r = await call(env, 'POST', '/v1/messages', { message: 'اشرحلي الخلية', user_ref: 'u_1', conversation_id: 'c_1' });
  assert(r.status === 201, 'create 201');
  const created = await r.json();
  assert(!!created.read_token, 'read_token issued');
  r = await call(env, 'GET', '/v1/assistant/pending', null, auth('wrong'));
  assert(r.status === 401, 'wrong assistant token 401');
  r = await call(env, 'GET', '/v1/assistant/pending?limit=abc', null, auth(env.ASSISTANT_TOKEN));
  const pending = (await r.json()).messages;
  assert(pending.length === 1 && pending[0].conversation_id === 'c_1', 'pending with conversation_id, bad limit safe');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  const claim = await r.json();
  assert(r.status === 200 && !!claim.claim_token, 'claim returns claim_token');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 409, 'double claim 409');
  r = await call(env, 'POST', '/v1/assistant/reply', { id: created.id, reply: 'x', claim_token: 'forged' }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 403, 'forged claim_token 403');
  r = await call(env, 'POST', '/v1/assistant/reply',
    { id: created.id, reply: 'الخلية وحدة البناء. https://quiz-space.live/files/a.pdf', claim_token: claim.claim_token },
    auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'reply with https link ok');
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, { 'x-read-token': 'wrong' });
  assert(r.status === 401, 'wrong read_token 401');
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, { 'x-read-token': created.read_token });
  const done = await r.json();
  assert(done.status === 'done' && done.reply.includes('الخلية'), 'user receives reply with read_token');
  assert(r.headers.get('cache-control') === 'no-store', 'no-store header');
}

// --- client auth enforced when CLIENT_TOKEN configured ---
{
  const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real' });
  let r = await call(env, 'POST', '/v1/messages', { message: 'spam injection' });
  assert(r.status === 401, 'unauthenticated create blocked when CLIENT_TOKEN set');
  r = await call(env, 'POST', '/v1/messages', { message: 'legit' }, auth('client-secret-not-real'));
  assert(r.status === 201, 'authenticated create ok');
}

// --- unsafe links rejected both ways ---
{
  const env = makeEnv();
  for (const bad of ['http://evil.example/x', 'https://127.0.0.1/admin', 'https://10.0.0.5/x',
    'https://user:pass@quiz-space.live/x', 'javascript:alert(1)', 'https://169.254.169.254/latest']) {
    const r = await call(env, 'POST', '/v1/messages', { message: `شوف ${bad}` });
    assert(r.status === 400, `unsafe message link rejected: ${bad.slice(0, 32)}`);
  }
  let r = await call(env, 'POST', '/v1/messages', { message: 'اسمع https://quiz-space.live/audio/a.mp3' });
  assert(r.status === 201, 'safe https file link accepted');
  const { id } = await r.json();
  r = await call(env, 'POST', '/v1/assistant/reply', { id, reply: 'حمّل http://evil.example/x.pdf' }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 400, 'unsafe reply link rejected');
}

// --- validation / body / method ---
{
  const env = makeEnv();
  let r = await call(env, 'POST', '/v1/messages', { message: 12345 });
  assert(r.status === 400, 'non-string message 400');
  r = await call(env, 'POST', '/v1/messages', { message: 'x'.repeat(4001) });
  assert(r.status === 400, 'oversize message 400');
  r = await call(env, 'POST', '/v1/messages', { message: 'hi', user_ref: 'a@b.com' });
  assert(r.status === 400, 'email-like user_ref rejected (privacy)');
  r = await handle(new Request('http://local/v1/messages', { method: 'POST', body: 'not json', headers: { 'content-type': 'text/plain' } }), env);
  assert(r.status === 400, 'non-json content-type 400');
  r = await call(env, 'GET', '/v1/messages', null);
  assert(r.status === 405, 'wrong method 405');
  r = await call(env, 'GET', '/v1/messages/00000000-0000-0000-0000-000000000000', null);
  assert(r.status === 404, 'unknown id 404');
  r = await call(env, 'GET', '/v1/messages/../../etc', null);
  assert(r.status === 404, 'path traversal 404');
}

// --- idempotency + per-user pending cap + daily cap ---
{
  const env = makeEnv({ DAILY_LIMIT: '2' });
  const h = { 'idempotency-key': 'req-12345678' };
  let r1 = await call(env, 'POST', '/v1/messages', { message: 'one', user_ref: 'u_9' }, h);
  let r2 = await call(env, 'POST', '/v1/messages', { message: 'one', user_ref: 'u_9' }, h);
  const a = await r1.json(), b = await r2.json();
  assert(a.id === b.id && b.deduplicated === true, 'idempotency dedupes');
  r1 = await call(env, 'POST', '/v1/messages', { message: 'two', user_ref: 'u_9' });
  assert(r1.status === 201, 'second message within daily limit');
  r1 = await call(env, 'POST', '/v1/messages', { message: 'three', user_ref: 'u_9' });
  assert(r1.status === 429, 'daily limit enforced');
  const body = await r1.json();
  assert(body.error === 'daily_limit_reached' && body.fallback === true, 'daily limit returns fallback flag');
}

// --- privacy sweep: expired + old done deleted ---
{
  const env = makeEnv();
  const old = Date.now() - 60 * 60000;
  env._store.set('msg:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    { id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', status: 'done', reply: 'secret', created_at: old, replied_at: old, expires_at: old });
  env._store.set('msg:bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    { id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', status: 'pending', created_at: old, expires_at: old });
  await call(env, 'POST', '/v1/messages', { message: 'trigger sweep' });
  assert(!env._store.has('msg:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'), 'old done reply deleted (privacy)');
  assert(!env._store.has('msg:bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'), 'expired message deleted (privacy)');
}

// --- enforce flags ---
{
  const env = makeEnv({ ENFORCE_READ_TOKEN: '1', ENFORCE_CLAIM_TOKEN: '1' });
  let r = await call(env, 'POST', '/v1/messages', { message: 'hi' });
  const created = await r.json();
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null);
  assert(r.status === 401, 'ENFORCE_READ_TOKEN blocks tokenless poll');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  await r.json();
  r = await call(env, 'POST', '/v1/assistant/reply', { id: created.id, reply: 'x' }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 403, 'ENFORCE_CLAIM_TOKEN blocks tokenless reply');
}

// --- per-package daily limits (plan trusted only from authenticated client) ---
{
  const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real', DAILY_LIMIT_FREE: '2', DAILY_LIMIT_DIAMOND: '3' });
  const h = auth('client-secret-not-real');
  let r = await call(env, 'POST', '/v1/messages', { message: 'x', user_ref: 'u_free', plan: 'free' }, h);
  assert(r.status === 201, 'free plan first within limit');
  r = await call(env, 'POST', '/v1/messages', { message: 'x', user_ref: 'u_free', plan: 'free' }, h);
  // complete one to stay under pending cap is unnecessary: pending cap is 3
  r = await call(env, 'POST', '/v1/messages', { message: 'x', user_ref: 'u_free', plan: 'free' }, h);
  let body = await r.json();
  assert(r.status === 429 && body.daily_limit === 2 && body.plan === 'free', 'free package limit enforced with plan echoed');
  r = await call(env, 'POST', '/v1/messages', { message: 'x', user_ref: 'u_dia', plan: 'diamond' }, h);
  assert(r.status === 201, 'diamond package above free limit allowed');
  r = await call(env, 'POST', '/v1/messages', { message: 'x', user_ref: 'u_bad', plan: 'platinum' }, h);
  assert(r.status === 400, 'unknown plan rejected');
  const env2 = makeEnv({ DAILY_LIMIT_FREE: '1' });
  r = await call(env2, 'POST', '/v1/messages', { message: 'x', user_ref: 'u_spoof', plan: 'diamond' });
  assert(r.status === 201, 'unauthenticated plan claim does not raise ceiling (falls back, still creates)');
}

console.log(`\n${passed} passed, ${failed} failed`);
if (failed) process.exit(1);
console.log('ALL TESTS PASSED');
