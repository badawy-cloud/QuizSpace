import type { Env } from './platform';
import { apiFailure, apiFailureFrom } from './apiFailure';
import { COSMO_CHAT_FILE_RETENTION_SECONDS } from './cosmoRetention';

/** Private bucket for files Cosmo builds. Only the worker (service key) writes, signs and deletes. */
export const COSMO_FILES_BUCKET = 'cosmo-generated-files';
/**
 * A generated Cosmo chat file lives at most three days (owner's order,
 * 2026-12-28, cosmoRetention.ts): the signed link and the stored bytes die
 * at the same mark, so the agent can still reach the file in a follow-up
 * inside the window and nothing of the member's stays stored past it.
 */
export const COSMO_FILE_TTL_SECONDS = COSMO_CHAT_FILE_RETENTION_SECONDS;
export const COSMO_FILE_MAX_BYTES = 8 * 1024 * 1024;
const MIME: Record<string, string> = { docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', pptx: 'application/vnd.openxmlformats-officedocument.presentationml.presentation', pdf: 'application/pdf', txt: 'text/plain; charset=utf-8', md: 'text/markdown; charset=utf-8', csv: 'text/csv; charset=utf-8', png: 'image/png', jpg: 'image/jpeg', webp: 'image/webp' };

let bucketReady = false;

function base(env: Env) { return `${env.SUPABASE_URL.replace(/\/$/, '')}/storage/v1`; }
function auth(env: Env, extra: Record<string, string> = {}) {
  const key = env.SUPABASE_SERVICE_ROLE_KEY as string;
  return { Authorization: `Bearer ${key}`, apikey: key, ...extra };
}
export function cosmoFilesConfigured(env: Env) {
  return Boolean(env.SUPABASE_SERVICE_ROLE_KEY) && !env.SUPABASE_URL.includes('placeholder');
}

async function ensureBucket(env: Env) {
  if (bucketReady) return;
  const res = await fetch(`${base(env)}/bucket`, {
    method: 'POST',
    headers: auth(env, { 'Content-Type': 'application/json' }),
    body: JSON.stringify({ id: COSMO_FILES_BUCKET, name: COSMO_FILES_BUCKET, public: false, file_size_limit: COSMO_FILE_MAX_BYTES }),
  });
  if (res.ok || res.status === 409) { bucketReady = true; return; }
  const text = await res.text();
  // Older storage versions answer 400 with "already exists".
  if (/already exists|Duplicate/i.test(text)) { bucketReady = true; return; }
  throw new Error(apiFailure('bucket create failed', res.status, text));
}

/**
 * DELIBERATE DECISION: the download link is a bearer capability, not identity-bound. Anyone who holds a signed URL can
 * fetch the bytes until it expires, exactly like a share link. This was chosen on purpose: the links are tapped from
 * WhatsApp on a phone, where the browser has no session, so a route that required the caller's token would fail at the
 * moment the feature is used. What protects the file is the rest of this design: unguessable uuid paths in a private
 * bucket (no public object route, a tokenless sign request is refused), a three-day signature (the owner's Cosmo chat
 * retention window), deletion within 15 minutes after, and the link only ever being shown to the owner in their own chat. Do not "fix" this into an
 * identity-bound stream without solving the no-session download case first.
 */
/** Whether this format can be stored and signed. Every kind an edit tool can produce has to be in here. */
export function storableFormat(format: string): boolean {
  return Boolean(MIME[format]);
}

async function signCosmoFile(env: Env, path: string): Promise<{ url: string; path: string; expiresAt: string }> {
  const sign = await fetch(`${base(env)}/object/sign/${COSMO_FILES_BUCKET}/${path}`, {
    method: 'POST',
    headers: auth(env, { 'Content-Type': 'application/json' }),
    body: JSON.stringify({ expiresIn: COSMO_FILE_TTL_SECONDS }),
  });
  if (!sign.ok) throw new Error(await apiFailureFrom('file sign failed', sign));
  const data = await sign.json() as { signedURL?: string };
  if (!data.signedURL) throw new Error('no signed url');
  const rel = data.signedURL.startsWith('/') ? data.signedURL : `/${data.signedURL}`;
  return { url: `${base(env)}${rel}`, path, expiresAt: new Date(Date.now() + COSMO_FILE_TTL_SECONDS * 1000).toISOString() };
}

export async function storeCosmoFile(env: Env, userId: string, format: string, bytes: ArrayBuffer): Promise<{ url: string; path: string; expiresAt: string }> {
  if (!MIME[format]) throw new Error('unsupported format');
  await ensureBucket(env);
  const path = `${userId}/${crypto.randomUUID()}.${format}`;
  const up = await fetch(`${base(env)}/object/${COSMO_FILES_BUCKET}/${path}`, {
    method: 'POST',
    headers: auth(env, { 'Content-Type': MIME[format], 'x-upsert': 'false' }),
    body: bytes,
  });
  if (!up.ok) throw new Error(await apiFailureFrom('file upload failed', up));
  return signCosmoFile(env, path);
}

/**
 * Store once per (user, dedupeKey): a status poll that lands on a finished
 * image job used to fetch and store a fresh copy on every poll, so one job
 * polled in a loop filled the bucket with duplicates no quota counted (the
 * image cap counts submits, not polls). The deterministic path makes every
 * later poll sign the copy that already exists instead of storing another.
 */
export async function storeCosmoFileOnce(env: Env, userId: string, format: string, bytes: ArrayBuffer, dedupeKey: string): Promise<{ url: string; path: string; expiresAt: string }> {
  if (!MIME[format]) throw new Error('unsupported format');
  await ensureBucket(env);
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${userId}:${dedupeKey}`));
  const name = [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, '0')).join('').slice(0, 40);
  const path = `${userId}/img-${name}.${format}`;
  // A signature alone does not prove the object exists (cosmoFileStatus
  // checks the object for the same reason), so the signed link is probed
  // before it is trusted; a miss falls through to the upload.
  const existing = await signCosmoFile(env, path).catch(() => null);
  if (existing) {
    const probe = await fetch(existing.url, { headers: { Range: 'bytes=0-0' } }).catch(() => null);
    if (probe?.ok) return existing;
  }
  const up = await fetch(`${base(env)}/object/${COSMO_FILES_BUCKET}/${path}`, {
    method: 'POST',
    headers: auth(env, { 'Content-Type': MIME[format], 'x-upsert': 'false' }),
    body: bytes,
  });
  if (!up.ok) {
    // A concurrent poll may have stored it first; signing that copy is success.
    try { return await signCosmoFile(env, path); } catch { /* report the upload failure below */ }
    throw new Error(await apiFailureFrom('file upload failed', up));
  }
  return signCosmoFile(env, path);
}

/**
 * The caller's own most recent generated file, read back from their own folder. This is how "edit the file you just made"
 * works without the client re-uploading anything: the path is built from the authenticated user id, never from text the
 * model produced, so it cannot reach another account's object.
 */
export async function latestCosmoFile(env: Env, userId: string, pattern: RegExp = /\.(docx|xlsx)$/i): Promise<{ path: string; name: string; bytes: Uint8Array } | null> {
  if (!cosmoFilesConfigured(env)) return null;
  const entries = (await list(env, userId)).filter((e) => e.id && pattern.test(e.name));
  if (!entries.length) return null;
  const newest = entries.sort((a, b) => Date.parse(b.created_at || '') - Date.parse(a.created_at || ''))[0];
  const path = `${userId}/${newest.name}`;
  const res = await fetch(`${base(env)}/object/${COSMO_FILES_BUCKET}/${path}`, { headers: auth(env) });
  if (!res.ok) return null;
  return { path, name: newest.name, bytes: new Uint8Array(await res.arrayBuffer()) };
}

type Entry = { name: string; id: string | null; created_at?: string | null };
async function list(env: Env, prefix: string): Promise<Entry[]> {
  const res = await fetch(`${base(env)}/object/list/${COSMO_FILES_BUCKET}`, {
    method: 'POST',
    headers: auth(env, { 'Content-Type': 'application/json' }),
    body: JSON.stringify({ prefix, limit: 1000, offset: 0 }),
  });
  if (!res.ok) throw new Error(await apiFailureFrom('list failed', res));
  return await res.json() as Entry[];
}

/**
 * Deletes every generated file older than the three-day Cosmo chat window. Runs from the cron trigger every
 * 15 minutes, so the guarantee is: the signed link dies at exactly three days, and the stored bytes are gone
 * within 15 minutes after. Never describe this to a user as "deleted after three days" without that margin.
 */
export async function deleteExpiredCosmoFiles(env: Env, now = Date.now()): Promise<number> {
  if (!cosmoFilesConfigured(env)) return 0;
  const cutoff = now - COSMO_FILE_TTL_SECONDS * 1000;
  let top: Entry[];
  try { top = await list(env, ''); } catch { return 0; } // bucket not created yet: nothing to clean
  const stale: string[] = [];
  for (const folder of top.slice(0, 500)) {
    if (folder.id) {
      if (folder.created_at && Date.parse(folder.created_at) < cutoff) stale.push(folder.name);
      continue;
    }
    for (const file of await list(env, folder.name)) {
      if (file.id && file.created_at && Date.parse(file.created_at) < cutoff) stale.push(`${folder.name}/${file.name}`);
    }
  }
  for (let i = 0; i < stale.length; i += 100) {
    const res = await fetch(`${base(env)}/object/${COSMO_FILES_BUCKET}`, {
      method: 'DELETE',
      headers: auth(env, { 'Content-Type': 'application/json' }),
      body: JSON.stringify({ prefixes: stale.slice(i, i + 100) }),
    });
    if (!res.ok) throw new Error(await apiFailureFrom('delete failed', res));
  }
  return stale.length;
}

/** Whether an object still exists: ask for a FRESH signed URL, then request it. Used to prove the cleanup really deleted it. */
export async function cosmoFileStatus(env: Env, path: string): Promise<{ exists: boolean; signStatus: number; objectStatus?: number }> {
  const sign = await fetch(`${base(env)}/object/sign/${COSMO_FILES_BUCKET}/${path}`, {
    method: 'POST',
    headers: auth(env, { 'Content-Type': 'application/json' }),
    body: JSON.stringify({ expiresIn: 60 }),
  });
  if (!sign.ok) return { exists: false, signStatus: sign.status };
  const data = await sign.json() as { signedURL?: string };
  if (!data.signedURL) return { exists: false, signStatus: sign.status };
  const rel = data.signedURL.startsWith('/') ? data.signedURL : `/${data.signedURL}`;
  const obj = await fetch(`${base(env)}${rel}`, { headers: { Range: 'bytes=0-0' } });
  return { exists: obj.ok, signStatus: sign.status, objectStatus: obj.status };
}
