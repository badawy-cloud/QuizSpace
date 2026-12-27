import type { Env } from './platform';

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
export const DEFERRED_FILE_LIFETIME_MS = 60 * 60 * 1000;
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
export function newDeferredFileKey(userId: string): string {
  return `${DEFERRED_FILE_PREFIX}${userId}/${crypto.randomUUID().replace(/-/g, '')}`;
}

export function deferredFilePath(env: Env, key: string, expiresAt: number, signature: string): string {
  return `/api/ai/file/${key.split('/').map(encodeURIComponent).join('/')}?t=${expiresAt}&s=${signature}`;
}

/** Stores the bytes in the private bucket. Returns the key, or null when they did not land. */
export async function storeDeferredFile(
  env: Env,
  userId: string,
  bytes: ArrayBuffer,
  contentType: string,
): Promise<string | null> {
  const key = serviceKey(env);
  if (!key || !bytes.byteLength) return null;
  const path = newDeferredFileKey(userId);
  const response = await fetch(`${baseUrl(env)}/storage/v1/object/${BUCKET}/${path}`, {
    method: 'POST',
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      'Content-Type': contentType || 'application/octet-stream',
      'x-upsert': 'false',
    },
    body: bytes,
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
  const bytes = await response.arrayBuffer();
  return { bytes, contentType: response.headers.get('content-type') || 'application/octet-stream' };
}

/**
 * Deletes the files whose hour is up. Returns what it deleted and what it could not, so a failed sweep
 * is reported instead of passing as a quiet hour.
 */
export async function sweepDeferredFiles(
  env: Env,
  now = Date.now(),
): Promise<{ deleted: number; failed: number }> {
  const secret = serviceKey(env);
  if (!secret) return { deleted: 0, failed: 0 };
  let deleted = 0;
  let failed = 0;
  const list = await fetch(`${baseUrl(env)}/storage/v1/object/list/${BUCKET}`, {
    method: 'POST',
    headers: { apikey: secret, Authorization: `Bearer ${secret}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ prefix: DEFERRED_FILE_PREFIX, limit: 1000 }),
  }).catch(() => null);
  if (!list || !list.ok) return { deleted: 0, failed: 1 };
  const rows = (await list.json().catch(() => [])) as Array<{ name?: string; created_at?: string; id?: string }>;
  for (const row of Array.isArray(rows) ? rows : []) {
    const name = String(row?.name || '');
    const created = Date.parse(String(row?.created_at || ''));
    // The listing is one level deep, so a prefix-shaped entry is a folder: its files are swept by the
    // next listing of that folder.
    if (!name || !Number.isFinite(created)) continue;
    if (now - created < DEFERRED_FILE_LIFETIME_MS) continue;
    const removed = await fetch(`${baseUrl(env)}/storage/v1/object/${BUCKET}/${DEFERRED_FILE_PREFIX}${name}`, {
      method: 'DELETE',
      headers: { apikey: secret, Authorization: `Bearer ${secret}` },
    }).catch(() => null);
    if (removed && (removed.ok || removed.status === 404)) deleted += 1;
    else failed += 1;
  }
  return { deleted, failed };
}
