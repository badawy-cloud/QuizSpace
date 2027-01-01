import type { Env } from './platform';
import { COSMO_CHAT_FILE_RETENTION_MS } from './cosmoRetention';

/**
 * The file door on our own domain.
 *
 * The gateway's assistant will not open a link that is not ours, and the deferred explanation is about
 * a file, so the file needs an address on a host we own. Supabase Storage stays private: nothing here
 * hands out a storage link, and the bytes only ever leave through this worker.
 *
 * The address is a key plus an expiry plus a signature over both, so a link cannot be edited to live
 * longer or to name another file. The signature is keyed from a secret the worker already holds, so no
 * new secret has to be planted for this to work.
 */

export const DEFERRED_FILE_PREFIX = 'deferred/';
/**
 * A Cosmo chat file lives at most three days (cosmoRetention.ts), so the
 * agent can still reach it in a follow-up; the signed link dies at the same
 * mark and the sweep deletes the bytes. This is not the create-flow window
 * (three hours, extraction/storage.ts) and the two sweeps never cross.
 */
export const DEFERRED_FILE_LIFETIME_MS = COSMO_CHAT_FILE_RETENTION_MS;
const BUCKET = 'quiz-extraction-uploads';

function baseUrl(env: Env): string {
  return env.SUPABASE_URL.replace(/\/$/, '');
}

function serviceKey(env: Env): string {
  return String(env.SUPABASE_SERVICE_ROLE_KEY || '');
}

/** The signing key: derived once from the service key, so the same secret never signs two purposes. */
export async function fileSigningKey(env: Env): Promise<CryptoKey | null> {
  const secret = serviceKey(env);
  if (!secret) return null;
  const material = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`cosmo-file-link:${secret}`));
  return crypto.subtle.importKey('raw', material, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
}

function toHex(buffer: ArrayBuffer): string {
  return [...new Uint8Array(buffer)].map(byte => byte.toString(16).padStart(2, '0')).join('');
}

/** The signature over one key and one expiry. Changing either makes it invalid. */
export async function signFileToken(env: Env, key: string, expiresAt: number): Promise<string> {
  const signingKey = await fileSigningKey(env);
  if (!signingKey) return '';
  const signature = await crypto.subtle.sign('HMAC', signingKey, new TextEncoder().encode(`${key}:${expiresAt}`));
  return toHex(signature);
}

/** True only for a signature this worker made, for this key, with time left on it. */
export async function verifyFileToken(
  env: Env,
  key: string,
  expiresAt: number,
  token: string,
  now = Date.now(),
): Promise<boolean> {
  if (!key || !token || !Number.isFinite(expiresAt)) return false;
  if (expiresAt <= now) return false;
  const expected = await signFileToken(env, key, expiresAt);
  if (!expected || expected.length !== token.length) return false;
  let diff = 0;
  for (let index = 0; index < expected.length; index += 1) diff |= expected.charCodeAt(index) ^ token.charCodeAt(index);
  return diff === 0;
}

/** A random, unguessable name. The user id is in the path so a sweep can tell whose file it was. */
export function newDeferredFileKey(userId: string, extension = ''): string {
  const cleanExtension = extension.replace(/[^a-z0-9.]/gi, '').replace(/^\.+|\.+$/g, '').toLowerCase();
  const suffix = cleanExtension ? `.${cleanExtension}` : '';
  return `${DEFERRED_FILE_PREFIX}${userId}/${crypto.randomUUID().replace(/-/g, '')}${suffix}`;
}

/** The type a stored file should be served as, from its own name when the store kept a generic one. */
const TYPE_BY_EXTENSION: Record<string, string> = {
  mp3: 'audio/mpeg', mpeg: 'audio/mpeg', mp4: 'audio/mp4', m4a: 'audio/mp4', ogg: 'audio/ogg', wav: 'audio/wav', webm: 'audio/webm',
  pdf: 'application/pdf', png: 'image/png', jpg: 'image/jpeg', webp: 'image/webp', txt: 'text/plain',
  csv: 'text/csv', md: 'text/markdown',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
};

export function contentTypeForKey(key: string, storedType?: string | null): string {
  const clean = String(storedType || '').split(';')[0].trim().toLowerCase();
  const byExtension = TYPE_BY_EXTENSION[String(key).split('.').pop()?.toLowerCase() || ''];
  if (clean === 'text/plain' && byExtension && byExtension !== 'text/plain') return byExtension;
  if (clean && clean !== 'application/octet-stream' && clean !== 'binary/octet-stream') return clean;
  const extension = String(key).split('.').pop()?.toLowerCase() || '';
  return TYPE_BY_EXTENSION[extension] || clean || 'application/octet-stream';
}

export function deferredFilePath(env: Env, key: string, expiresAt: number, signature: string): string {
  return `/api/ai/file/${key.split('/').map(encodeURIComponent).join('/')}?t=${expiresAt}&s=${signature}`;
}

/** Base64 in chunks: spreading a whole recording into one call overflows the stack. */
function toBase64(bytes: ArrayBuffer): string {
  const view = new Uint8Array(bytes);
  let binary = '';
  const chunk = 0x8000;
  for (let index = 0; index < view.length; index += chunk) {
    binary += String.fromCharCode(...view.subarray(index, index + chunk));
  }
  return btoa(binary);
}

/** Stores the bytes in the private bucket. Returns the key, or null when they did not land. */
export async function storeDeferredFile(
  env: Env,
  userId: string,
  bytes: ArrayBuffer,
  contentType: string,
  storageType = contentType,
): Promise<string | null> {
  const key = serviceKey(env);
  if (!key || !bytes.byteLength) return null;
  // The bucket accepts documents and refuses audio outright, so a recording is stored as base64 text
  // under a name that says what it really is, and the door decodes it back on the way out. The member
  // still gets an audio file at an audio URL; only the storage form differs.
  // The stored name's extension is what the client keys on: audio/mpeg must
  // land as .mp3 or the reply renders a bare link instead of the in-chat
  // player (the player's extension list has mp3, not mpeg).
  const EXTENSION_BY_TYPE: Record<string, string> = {
    'audio/mpeg': 'mp3', 'audio/mp4': 'm4a', 'audio/x-m4a': 'm4a',
    'audio/ogg': 'ogg', 'audio/wav': 'wav', 'audio/x-wav': 'wav',
    'audio/webm': 'webm', 'application/pdf': 'pdf',
    // A tool job's result must land under its real extension: the clients
    // key their file/image cards on it, and the subtype fallback below
    // would name a Word result «.vnd.openxmlformats-…» instead of «.docx».
    'text/plain': 'txt', 'text/csv': 'csv', 'text/markdown': 'md',
    'image/png': 'png', 'image/jpeg': 'jpg', 'image/webp': 'webp',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document': 'docx',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': 'xlsx',
    'application/vnd.openxmlformats-officedocument.presentationml.presentation': 'pptx',
  };
  const extension = EXTENSION_BY_TYPE[String(contentType).split(';')[0].trim().toLowerCase()]
    || String(contentType).split('/').pop() || '';
  const asBase64 = contentType.startsWith('audio/');
  const path = newDeferredFileKey(userId, asBase64 ? `b64.${extension}` : extension);
  const payload = asBase64
    ? new TextEncoder().encode(toBase64(bytes)).buffer as ArrayBuffer
    : bytes;
  const response = await fetch(`${baseUrl(env)}/storage/v1/object/${BUCKET}/${path}`, {
    method: 'POST',
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      'Content-Type': asBase64 ? 'text/plain' : (storageType || 'application/octet-stream'),
      'x-upsert': 'false',
    },
    body: payload,
  }).catch(() => null);
  if (!response || !response.ok) return null;
  return path;
}

/** Reads the bytes back for one verified link. */
export async function readDeferredFile(
  env: Env,
  key: string,
): Promise<{ bytes: ArrayBuffer; contentType: string } | null> {
  const secret = serviceKey(env);
  if (!secret || !key.startsWith(DEFERRED_FILE_PREFIX)) return null;
  const response = await fetch(`${baseUrl(env)}/storage/v1/object/${BUCKET}/${key}`, {
    headers: { apikey: secret, Authorization: `Bearer ${secret}` },
  }).catch(() => null);
  if (!response || !response.ok) return null;
  const raw = await response.arrayBuffer();
  if (/\.b64\.?[a-z0-9]+$/i.test(key)) {
    const decoded = atob(new TextDecoder().decode(raw));
    const out = new Uint8Array(decoded.length);
    for (let index = 0; index < decoded.length; index += 1) out[index] = decoded.charCodeAt(index);
    return { bytes: out.buffer, contentType: contentTypeForKey(key.replace(/\.b64\.?/, '.'), '') };
  }
  const bytes = raw;
  return { bytes, contentType: contentTypeForKey(key, response.headers.get('content-type')) };
}

/**
 * Deletes every Cosmo chat file older than three days, completely.
 *
 * The listing is one level deep and the keys are deferred/<user>/<file>, so
 * the sweep walks both levels: the old version listed only `deferred/` and
 * skipped every folder-shaped entry, which meant re-hosted audio/PDF replies
 * and assistant uploads (which have no message row to expire them) were
 * never deleted at all. Returns what it deleted and what it could not, so
 * a failed sweep is reported instead of passing as a quiet quarter hour.
 */
export async function sweepDeferredFiles(
  env: Env,
  now = Date.now(),
  deps: { fetchFn?: typeof fetch } = {},
): Promise<{ deleted: number; failed: number }> {
  const secret = serviceKey(env);
  if (!secret) return { deleted: 0, failed: 0 };
  const fetchFn = deps.fetchFn ?? fetch;
  const headers = { apikey: secret, Authorization: `Bearer ${secret}`, 'Content-Type': 'application/json' };
  type Entry = { name?: string; created_at?: string; id?: string | null };
  const list = async (prefix: string): Promise<Entry[] | null> => {
    const response = await fetchFn(`${baseUrl(env)}/storage/v1/object/list/${BUCKET}`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ prefix, limit: 1000 }),
    }).catch(() => null);
    if (!response || !response.ok) return null;
    const rows = (await response.json().catch(() => [])) as Entry[];
    return Array.isArray(rows) ? rows : [];
  };
  const cutoff = now - DEFERRED_FILE_LIFETIME_MS;
  const stale: string[] = [];
  let failed = 0;
  const top = await list(DEFERRED_FILE_PREFIX);
  if (!top) return { deleted: 0, failed: 1 };
  for (const folder of top.slice(0, 500)) {
    const folderName = String(folder?.name || '');
    if (!folderName) continue;
    if (folder.id) {
      // A file directly under deferred/ (no user folder): its own age decides.
      const created = Date.parse(String(folder.created_at || ''));
      if (Number.isFinite(created) && created < cutoff) stale.push(`${DEFERRED_FILE_PREFIX}${folderName}`);
      continue;
    }
    const files = await list(`${DEFERRED_FILE_PREFIX}${folderName}`);
    if (!files) { failed += 1; continue; }
    for (const file of files) {
      const name = String(file?.name || '');
      const created = Date.parse(String(file?.created_at || ''));
      if (!name || !file.id || !Number.isFinite(created)) continue;
      if (created < cutoff) stale.push(`${DEFERRED_FILE_PREFIX}${folderName}/${name}`);
    }
  }
  let deleted = 0;
  for (let index = 0; index < stale.length; index += 100) {
    const batch = stale.slice(index, index + 100);
    const removed = await fetchFn(`${baseUrl(env)}/storage/v1/object/${BUCKET}`, {
      method: 'DELETE',
      headers,
      body: JSON.stringify({ prefixes: batch }),
    }).catch(() => null);
    if (removed && (removed.ok || removed.status === 404)) deleted += batch.length;
    else failed += batch.length;
  }
  return { deleted, failed };
}
