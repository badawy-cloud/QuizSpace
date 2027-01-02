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
  // Attached-file turns carry a SOURCE DOCUMENT header («File: name»):
  // the word-colon form is a document label, not a file: link, and must
  // not reject the turn. Same for a reply naming the file.
  let r = await call(env, 'POST', '/v1/messages', { message: 'اشرح الملف\n\nSOURCE DOCUMENT (reference only):\nFile: lecture-explanation.docx\nMIME: application/vnd.openxmlformats-officedocument.wordprocessingml.document\nData: body fluids' });
  assert(r.status === 201, 'SOURCE DOCUMENT File: header accepted');
  const docId = (await r.json()).id;
  r = await call(env, 'POST', '/v1/assistant/reply', { id: docId, reply: 'File: lecture-explanation.docx بيشرح سوائل الجسم.' }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'reply naming the file accepted');
  r = await call(env, 'POST', '/v1/messages', { message: 'اسمع https://quiz-space.live/audio/a.mp3' });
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
  // Trusted server bearer polls without the read token (deferred cron);
  // a member holds neither secret.
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'assistant bearer poll allowed under ENFORCE_READ_TOKEN');
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, auth('member-guess'));
  assert(r.status === 401, 'unknown bearer still blocked under ENFORCE_READ_TOKEN');
  // Never-claimed reply is refused under enforcement.
  r = await call(env, 'POST', '/v1/messages', { message: 'unclaimed' });
  const unclaimed = await r.json();
  r = await call(env, 'POST', '/v1/assistant/reply', { id: unclaimed.id, reply: 'x' }, auth(env.ASSISTANT_TOKEN));
  const unclaimedBody = await r.json();
  assert(r.status === 403 && unclaimedBody.error === 'claim_required', 'ENFORCE_CLAIM_TOKEN blocks unclaimed reply');
}

// --- incognito no_store: deleted on first done-read ---
{
  const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real', ENFORCE_READ_TOKEN: '1', ENFORCE_CLAIM_TOKEN: '1' });
  const h = auth('client-secret-not-real');
  let r = await call(env, 'POST', '/v1/messages', { message: 'secret turn', no_store: true }, h);
  const created = await r.json();
  assert(r.status === 201 && env._store.get(`msg:${created.id}`)?.no_store === true, 'no_store recorded from authenticated client');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  const claim = await r.json();
  r = await call(env, 'POST', '/v1/assistant/reply', { id: created.id, reply: 'جواب مؤقت', claim_token: claim.claim_token }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'no_store reply with claim_token ok');
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, { 'x-read-token': created.read_token });
  const done = await r.json();
  assert(done.status === 'done' && done.reply.includes('مؤقت'), 'no_store reply delivered on first read');
  assert(!env._store.has(`msg:${created.id}`), 'no_store message deleted after first done-read');
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, { 'x-read-token': created.read_token });
  assert(r.status === 404, 'no_store message gone on second read');
  // Unauthenticated create cannot set no_store (and is refused outright here).
  r = await call(env, 'POST', '/v1/messages', { message: 'x', no_store: true });
  assert(r.status === 401, 'unauthenticated no_store create refused when CLIENT_TOKEN set');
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


// --- isolated agent pool: bounded claims, queueing, per-chat lanes ---
{
  const env = makeEnv({ AGENT_POOL_CONCURRENCY: '2' });
  const ids = [];
  for (let i = 0; i < 3; i++) {
    const r = await call(env, 'POST', '/v1/messages',
      { message: `job ${i}`, user_ref: `u_pool_${i}`, conversation_id: `c_pool_${i}`, request_id: `req-pool-${i}` });
    assert(r.status === 201, `pool job ${i} created`);
    ids.push((await r.json()).id);
  }
  let r = await call(env, 'GET', '/v1/assistant/pending?limit=5', null, auth(env.ASSISTANT_TOKEN));
  let body = await r.json();
  assert(body.messages.length === 2, 'pending hands out at most the free pool slots');
  assert(body.pool.concurrency === 2 && body.pool.queued === 3, 'pool stats report bound and queue');
  for (const id of ids.slice(0, 2)) {
    r = await call(env, 'POST', '/v1/assistant/claim', { id }, auth(env.ASSISTANT_TOKEN));
    assert(r.status === 200, 'claim inside the pool bound ok');
  }
  r = await call(env, 'POST', '/v1/assistant/claim', { id: ids[2] }, auth(env.ASSISTANT_TOKEN));
  body = await r.json();
  assert(r.status === 429 && body.error === 'pool_busy' && body.fallback === false,
    'claim beyond the pool bound queues (pool_busy, not fallback)');
  r = await call(env, 'GET', '/v1/assistant/pending?limit=5', null, auth(env.ASSISTANT_TOKEN));
  assert((await r.json()).messages.length === 0, 'no dispatch while every slot is busy');
  // Free one slot: the queued job can now be claimed.
  r = await call(env, 'POST', '/v1/assistant/reply', { id: ids[0], reply: 'done' }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'reply frees a pool slot');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: ids[2] }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'queued job claimed after a slot frees');
}
{
  // Two turns of one chat never run at once; a different chat is unaffected.
  const env = makeEnv();
  const mk = async (user, conv, msg) => {
    const r = await call(env, 'POST', '/v1/messages', { message: msg, user_ref: user, conversation_id: conv });
    return (await r.json()).id;
  };
  const a1 = await mk('u_a', 'chat_a', 'first');
  const a2 = await mk('u_a', 'chat_a', 'second');
  const b1 = await mk('u_b', 'chat_b', 'other chat');
  let r = await call(env, 'GET', '/v1/assistant/pending?limit=5', null, auth(env.ASSISTANT_TOKEN));
  const pendingIds = (await r.json()).messages.map(m => m.id);
  assert(pendingIds.includes(a1) && pendingIds.includes(b1) && !pendingIds.includes(a2),
    'pending: earliest turn per chat only, other chats in parallel');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: a2 }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 409 && (await r.json()).error === 'conversation_busy',
    'second turn of a chat cannot jump its lane');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: a1 }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'first turn of the chat claims');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: b1 }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'different chat claims in parallel');
  await call(env, 'POST', '/v1/assistant/reply', { id: a1, reply: 'answer one' }, auth(env.ASSISTANT_TOKEN));
  r = await call(env, 'POST', '/v1/assistant/claim', { id: a2 }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'follow-up claims after the earlier turn answered');
}

// --- plan daily limits at their real numbers (free 10, diamond above it) ---
{
  const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real' });
  const h = auth('client-secret-not-real');
  const completeOne = async (user, plan) => {
    const r = await call(env, 'POST', '/v1/messages', { message: 'x', user_ref: user, plan }, h);
    if (r.status !== 201) return r;
    const { id } = await r.json();
    await call(env, 'POST', '/v1/assistant/claim', { id }, auth(env.ASSISTANT_TOKEN));
    await call(env, 'POST', '/v1/assistant/reply', { id, reply: 'ok' }, auth(env.ASSISTANT_TOKEN));
    return r;
  };
  for (let i = 0; i < 10; i++) {
    const r = await completeOne('u_free10', 'free');
    assert(r.status === 201, `free plan turn ${i + 1} of 10 allowed`);
  }
  let r = await completeOne('u_free10', 'free');
  let body = await r.json();
  assert(r.status === 429 && body.daily_limit === 10 && body.plan === 'free',
    'free plan 11th turn refused at the daily limit of 10');
  for (let i = 0; i < 11; i++) {
    r = await completeOne('u_diamond11', 'diamond');
  }
  assert(r.status === 201, 'diamond plan turn 11 allowed (limit 300)');
}

// --- full conversation context size only from the authenticated worker ---
{
  const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real' });
  let r = await call(env, 'POST', '/v1/messages',
    { message: 'س'.repeat(20000), user_ref: 'u_big', conversation_id: 'c_big' },
    auth('client-secret-not-real'));
  assert(r.status === 201, 'authenticated full-context Cosmo message accepted');
  const env2 = makeEnv();
  r = await call(env2, 'POST', '/v1/messages', { message: 'x'.repeat(5000) });
  assert(r.status === 400, 'unauthenticated oversize message still refused');
}

// --- delay notice after 60 seconds ---
{
  const env = makeEnv();
  const old = Date.now() - 61_000;
  env._store.set('msg:cccccccc-cccc-4ccc-8ccc-cccccccccccc', {
    id: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', status: 'pending', message: 'x',
    user_ref: 'u_delay', conversation_id: 'c_delay', request_id: 'req-delay',
    created_at: old, expires_at: Date.now() + 600_000,
  });
  let r = await call(env, 'GET', '/v1/messages/cccccccc-cccc-4ccc-8ccc-cccccccccccc');
  let body = await r.json();
  assert(typeof body.delay_message === 'string' && body.delay_message.length > 0,
    'delay message after 60s instead of silent waiting');
  assert(body.pool && body.pool.concurrency === 4, 'status reports the default pool bound of 4');
}

// --- personal-Muse wake signal + heartbeat (2026-12-30) ---
{
const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real' });
  let r = await call(env, 'POST', '/v1/messages',
    { kind: 'generate-questions', request_id: 'req-pm', user_ref: 'u_pm', conversation_id: 'req-pm', message: '{"instruction":"generate 5"}' },
    auth('client-secret-not-real'));
  assert(r.status === 201, 'personal-muse file job queued');
  const created = await r.json();
  assert(created.expires_at - created.created_at === 30 * 60 * 1000, 'file job TTL is 30 minutes');
  r = await call(env, 'GET', '/v1/assistant/pending-count');
  const counts = await r.json();
  assert(r.status === 200 && counts.pending === 1 && counts.file_pending === 1 && !('messages' in counts),
    'pending-count wakes the hook with counts only, no ids or content');
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  const claim = await r.json();
  r = await call(env, 'POST', '/v1/assistant/heartbeat', { id: created.id, claim_token: 'forged' }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 403, 'heartbeat with forged claim token refused');
  r = await call(env, 'POST', '/v1/assistant/heartbeat', { id: created.id, claim_token: claim.claim_token }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200 && (await r.json()).claimed_until > claim.claimed_until - 1000, 'heartbeat extends the claim lease');
}

// --- personal-Muse single job size (2026-12-30 live failure) ---
{
  const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real' });
  // 48k sampled material + prompt + custom instruction ~= 55k chars, Arabic
  // (2 UTF-8 bytes each): the old 16k message cap rejected this at create.
  const big = JSON.stringify({ instruction: 'generate exactly 5 ' + 'مادة '.repeat(11000) });
  let r = await call(env, 'POST', '/v1/messages',
    { kind: 'generate-questions', request_id: 'req-big', user_ref: 'u_big', conversation_id: 'req-big', message: big },
    auth('client-secret-not-real'));
  assert(r.status === 201, 'large personal-Muse file job (55k chars) queued, not size-rejected');
  const created = await r.json();
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  const claim = await r.json();
  r = await call(env, 'POST', '/v1/assistant/reply',
    { id: created.id, claim_token: claim.claim_token, reply: '{"questions":[' + 'سؤال '.repeat(6000) + ']}' },
    auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'large reply (30k chars) accepted');
}

// --- assistant upload door: key stays between the two workers ---
{
  let seen = null;
  const env = makeEnv({
    ASSISTANT_UPLOAD_KEY: 'test-upload-key-not-real',
    QUIZ_WORKER: { fetch: async (url, init) => {
      seen = { url, key: init.headers['x-assistant-key'], type: init.headers['content-type'], bytes: init.body.byteLength };
      return new Response(JSON.stringify({ url: 'https://quiz.example/file', bytes: init.body.byteLength }),
        { status: 201, headers: { 'content-type': 'application/json' } });
    } },
  });
  const up = (headers, body) => handle(new Request('http://local/v1/assistant/upload', {
    method: 'POST', headers: { 'content-type': 'text/plain', ...headers }, body,
  }), env);
  let r = await up({}, 'hello');
  assert(r.status === 401, 'upload without assistant token 401');
  assert(seen === null, 'unauthenticated upload never reaches the AI worker');
  r = await up(auth(env.ASSISTANT_TOKEN), 'hello');
  assert(r.status === 201, 'upload with assistant token forwards 201');
  assert(seen && seen.key === 'test-upload-key-not-real', 'gateway presents the upload key itself');
  assert(seen && seen.url.endsWith('/api/ai/assistant/upload') && seen.type === 'text/plain' && seen.bytes === 5,
    'upload forwards raw bytes and type to the AI worker door');
  r = await up(auth(env.ASSISTANT_TOKEN), '');
  assert(r.status === 400, 'empty upload refused before forwarding');
  const bare = makeEnv();
  r = await handle(new Request('http://local/v1/assistant/upload', {
    method: 'POST', headers: { 'content-type': 'text/plain', ...auth(bare.ASSISTANT_TOKEN) }, body: 'x',
  }), bare);
  assert(r.status === 503, 'upload without configured key/binding fails closed 503');
}

// --- answer-review file jobs (2027-01-01): solving batches carrying a
// member's file queue like the other file kinds, authenticated worker only ---
{
const env = makeEnv({ CLIENT_TOKEN: 'client-secret-not-real' });
  let r = await call(env, 'POST', '/v1/messages',
    { kind: 'answer-review', request_id: 'req-ar', user_ref: 'u_ar', conversation_id: 'req-ar', message: '{"instruction":"review 3 with source excerpt"}' });
  assert(r.status === 401, 'answer-review job without client auth refused');
  r = await call(env, 'POST', '/v1/messages',
    { kind: 'answer-review', request_id: 'req-ar', user_ref: 'u_ar', conversation_id: 'req-ar', message: '{"instruction":"review 3 with source excerpt"}' },
    auth('client-secret-not-real'));
  assert(r.status === 201, 'answer-review file job queued for the personal Muse');
  const created = await r.json();
  assert(created.kind === 'answer-review', 'answer-review kind kept, not folded into explain');
  assert(created.expires_at - created.created_at === 30 * 60 * 1000, 'answer-review TTL is 30 minutes');
  r = await call(env, 'GET', '/v1/assistant/pending-count');
  const counts = await r.json();
  assert(counts.file_pending === 1, 'answer-review counts as a pending file job for the wake hook');
}

// --- over-long explain reply + heartbeat expiry (2027-01-02 incident):
// a reply over the 12000 cap is truncated at a section boundary instead of
// refused whole, and a heartbeat extends the job expiry (bounded by the
// 30-minute job life) so a claimed explain cannot expire mid-work ---
{
  const env = makeEnv();
  let r = await call(env, 'POST', '/v1/messages', { message: 'اشرح بنك الأسئلة', user_ref: 'u_long', conversation_id: 'c_long' });
  const created = await r.json();
  r = await call(env, 'POST', '/v1/assistant/claim', { id: created.id }, auth(env.ASSISTANT_TOKEN));
  const claim = await r.json();
  // Age the job to just before its 10-minute expiry, then heartbeat.
  const stored = env._store.get(`msg:${created.id}`);
  stored.created_at = Date.now() - 9 * 60 * 1000;
  stored.expires_at = Date.now() + 30 * 1000;
  r = await call(env, 'POST', '/v1/assistant/heartbeat', { id: created.id, claim_token: claim.claim_token }, auth(env.ASSISTANT_TOKEN));
  const beat = await r.json();
  assert(r.status === 200 && beat.expires_at > Date.now() + 60 * 1000, 'heartbeat extends job expiry past the 10-minute TTL');
  assert(beat.expires_at <= stored.created_at + 30 * 60 * 1000, 'heartbeat extension bounded by 30-minute job life');
  const longReply = `# القسم الأول\n\n${'شرح مفصل. '.repeat(900)}\n\n# القسم الثاني\n\n${'تفاصيل. '.repeat(900)}`;
  assert(longReply.length > 12000, 'fixture reply is over the cap');
  r = await call(env, 'POST', '/v1/assistant/reply', { id: created.id, reply: longReply, claim_token: claim.claim_token }, auth(env.ASSISTANT_TOKEN));
  assert(r.status === 200, 'over-long explain reply accepted, not refused');
  r = await call(env, 'GET', `/v1/messages/${created.id}`, null, { 'x-read-token': created.read_token });
  const done = await r.json();
  assert(done.status === 'done' && done.reply.length <= 12000, 'stored reply within the 12000 cap');
  assert(done.reply.includes('# القسم الأول') && !done.reply.includes('# القسم الثاني'), 'truncated at a section boundary');
  assert(done.reply.includes('اتقص عند آخر قسم كامل'), 'truncation carries an honest note');
}

console.log(`\n${passed} passed, ${failed} failed`);
if (failed) process.exit(1);
console.log('ALL TESTS PASSED');
