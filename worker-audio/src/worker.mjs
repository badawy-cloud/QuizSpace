/**
 * The files our own domain hands out: a picture a member sends Cosmo, the audio Cosmo sends back,
 * and the file a deferred explanation is about.
 *
 * Two endpoints and nothing else:
 *   POST /upload   with the shared key in a header - stores the bytes under a random key, returns the link
 *   GET  /f/<key>  no auth - serves the bytes while the key is alive, 404 once it is not
 *
 * Rules that are not negotiable, because this is a public door:
 *   - the key travels in a header, never in the URL, so it cannot end up in a log line or a Referer
 *   - a key is random and never overwritten: an upload can create a name, it cannot replace one
 *   - only the types we serve are accepted, and only up to the size limit
 *   - every file dies after an hour: the key's own expiry, plus an hourly sweep for what is left
 *   - there is no listing, so the only way to a file is the key
 */

import { SAMPLE_MP3_BASE64 } from './sample.mjs';

const MAX_BYTES = 10 * 1024 * 1024;
const LIFETIME_SECONDS = 60 * 60;

const ALLOWED_TYPES = new Map([
  ['application/pdf', 'pdf'],
  ['application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'docx'],
  ['text/plain', 'txt'],
  ['image/png', 'png'],
  ['image/jpeg', 'jpg'],
  ['image/webp', 'webp'],
  ['audio/mpeg', 'mp3'],
  ['audio/mp4', 'm4a'],
  ['audio/ogg', 'ogg'],
  ['audio/wav', 'wav'],
  ['audio/webm', 'webm'],
]);

function json(body, status = 200, extra = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', ...extra },
  });
}

/** Constant-time compare, so a wrong key cannot be found one character at a time. */
function sameSecret(a, b) {
  const left = String(a || '');
  const right = String(b || '');
  if (!left || !right || left.length !== right.length) return false;
  let diff = 0;
  for (let index = 0; index < left.length; index += 1) diff |= left.charCodeAt(index) ^ right.charCodeAt(index);
  return diff === 0;
}

/** The sample clip the old worker served, decoded once per isolate. */
let sampleBytes = null;
function sample() {
  if (!sampleBytes) {
    const binary = atob(SAMPLE_MP3_BASE64);
    const bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
    sampleBytes = bytes;
  }
  return sampleBytes;
}

async function upload(request, env) {
  if (!sameSecret(request.headers.get('x-upload-key'), env.UPLOAD_KEY)) {
    return json({ error: 'unauthorized' }, 401);
  }
  const type = String(request.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
  if (!ALLOWED_TYPES.has(type)) return json({ error: 'type_not_allowed', type }, 415);
  const declared = Number(request.headers.get('content-length') || 0);
  if (declared > MAX_BYTES) return json({ error: 'too_large', limit: MAX_BYTES }, 413);
  const bytes = await request.arrayBuffer();
  if (!bytes.byteLength) return json({ error: 'empty' }, 400);
  if (bytes.byteLength > MAX_BYTES) return json({ error: 'too_large', limit: MAX_BYTES }, 413);

  const key = crypto.randomUUID().replace(/-/g, '');
  const existing = await env.FILES.get(key);
  // A fresh random key should never exist. If it somehow does, refuse rather than overwrite it.
  if (existing) return json({ error: 'key_collision' }, 409);

  const expiresAt = Date.now() + LIFETIME_SECONDS * 1000;
  await env.FILES.put(key, bytes, {
    expirationTtl: LIFETIME_SECONDS,
    metadata: { type, size: bytes.byteLength, expiresAt },
  });
  const origin = new URL(request.url).origin;
  return json({ key, url: `${origin}/f/${key}`, expiresAt: new Date(expiresAt).toISOString() }, 201);
}

async function serve(key, env) {
  const stored = await env.FILES.getWithMetadata(key, { type: 'arrayBuffer' });
  if (!stored || !stored.value) return new Response('Not found', { status: 404 });
  const meta = stored.metadata || {};
  if (typeof meta.expiresAt === 'number' && meta.expiresAt < Date.now()) {
    await env.FILES.delete(key);
    return new Response('Not found', { status: 404 });
  }
  return new Response(stored.value, {
    status: 200,
    headers: {
      'content-type': meta.type || 'application/octet-stream',
      'content-length': String(stored.value.byteLength || meta.size || 0),
      'cache-control': 'private, max-age=300',
      'x-content-type-options': 'nosniff',
      // Served bytes are never a page: nothing here can run script on our domain.
      'content-disposition': 'inline',
    },
  });
}

/** The hourly sweep: keys carry their own expiry, and this catches anything left behind. */
async function sweep(env) {
  let cursor;
  let deleted = 0;
  do {
    const page = await env.FILES.list({ cursor, limit: 1000 });
    for (const entry of page.keys) {
      const meta = entry.metadata || {};
      const expiresAt = typeof meta.expiresAt === 'number' ? meta.expiresAt : 0;
      if (expiresAt && expiresAt < Date.now()) {
        await env.FILES.delete(entry.name);
        deleted += 1;
      }
    }
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  return deleted;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === 'POST' && url.pathname === '/upload') return upload(request, env);
    if (request.method === 'GET' && url.pathname.startsWith('/f/')) {
      const key = url.pathname.slice(3);
      if (!/^[a-z0-9]{16,64}$/i.test(key)) return new Response('Not found', { status: 404 });
      return serve(key, env);
    }
    if (request.method === 'GET' && url.pathname === '/cell-sample.mp3') {
      const bytes = sample();
      return new Response(bytes, {
        status: 200,
        headers: {
          'content-type': 'audio/mpeg',
          'content-length': String(bytes.byteLength),
          'accept-ranges': 'bytes',
          'cache-control': 'public, max-age=3600',
        },
      });
    }
    if (request.method === 'GET' && url.pathname === '/healthz') return json({ ok: true });
    return json({ error: 'not_found' }, 404);
  },
  async scheduled(_event, env) {
    const deleted = await sweep(env);
    if (deleted) console.log('expired files deleted', deleted);
  },
};
