import type { CreateExtractionJobInput, ExtractionJobEnv } from './types';
import { apiFailureFrom } from '../apiFailure';

export const BUCKET = 'quiz-extraction-uploads';
export const MAX_SOURCE_BYTES = 12 * 1024 * 1024;

export const supportedMimeTypes = new Set([
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-excel',
  'application/vnd.ms-powerpoint',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'text/plain',
  'text/markdown',
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/gif',
  'image/avif',
]);

export function apiUrl(env: ExtractionJobEnv, path: string): string {
  return `${env.SUPABASE_URL.replace(/\/$/, '')}${path}`;
}

export function databaseHeaders(env: ExtractionJobEnv, authHeader: string, extra: HeadersInit = {}): HeadersInit {
  return {
    apikey: env.SUPABASE_ANON_KEY,
    Authorization: authHeader,
    ...extra,
  };
}

/**
 * The credential the worker uses for its own PostgREST calls about an extraction job.
 *
 * The caller was authenticated a step earlier (a Supabase JWT, or a Firebase ID token that the
 * mobile bridge verified), and that is where their identity comes from. Their token is not a
 * credential for PostgREST: a Firebase token is not a Supabase JWT, so forwarding it made the
 * first job lookup answer 401 and the whole file import fail on every phone. The worker's own
 * service credential is the right one here, and every query it makes with it names the resolved
 * user id, so one account can only ever reach its own rows.
 *
 * Null when the worker has no service credential: extraction then cannot run, and the route says
 * so instead of falling back to a token that was never valid for the database.
 */
export function serviceAuthHeader(env: ExtractionJobEnv): string | null {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  return key ? `Bearer ${key}` : null;
}

export function encodeStoragePath(path: string): string {
  return path.split('/').map(segment => encodeURIComponent(segment)).join('/');
}

/**
 * Hardened OWASP path traversal defense for Supabase storage paths.
 * Rejects:
 * - non-string paths or userIds
 * - lengths outside 3..512
 * - null-bytes (\0, %00)
 * - carriage returns (\r), newlines (\n), tabs (\t)
 * - backslashes (\)
 * - URL-encoded path traversals (%2e, %2f, %5c)
 * - paths with fewer than 3 segments
 * - paths where the first segment does not strictly match the authenticated userId
 * - segments containing characters outside [a-zA-Z0-9_\-\.] or equal to '.' or '..'
 */
export function isSafeStoragePath(path: string, userId: string): boolean {
  if (typeof path !== 'string' || typeof userId !== 'string' || !userId) return false;
  if (path.length < 3 || path.length > 512) return false;
  if (/[\0\r\n\t]/.test(path) || path.includes('\\')) return false;
  if (/%00|%2e|%2f|%5c/i.test(path)) return false;

  const segments = path.split('/');
  if (segments.length < 3 || segments[0] !== userId) return false;
  return segments.every(s => /^[a-zA-Z0-9_\-\.]+$/.test(s) && s !== '.' && s !== '..');
}

export function isValidIdempotencyKey(value: string): boolean {
  return typeof value === 'string' && /^[a-zA-Z0-9_-]{16,128}$/.test(value);
}

export function validateCreateExtractionJobInput(input: CreateExtractionJobInput, userId: string): string | null {
  if (!input || typeof input !== 'object') return 'Invalid input.';
  if (!isValidIdempotencyKey(input.idempotencyKey)) return 'Invalid idempotency key.';
  if (!isSafeStoragePath(input.fileStoragePath, userId)) return 'Invalid file storage path.';
  if (!supportedMimeTypes.has(input.mimeType)) return 'Unsupported file type.';
  if (input.extractionMode !== 'literal' && input.extractionMode !== 'generate') return 'Invalid extraction mode.';
  if (input.customInstruction && input.customInstruction.length > 2000) return 'Custom instruction is too long.';
  if (input.requestedQuestionCount != null && (!Number.isInteger(input.requestedQuestionCount) || input.requestedQuestionCount < 1 || input.requestedQuestionCount > 500)) return 'Invalid question count.';
  return null;
}

export async function downloadSourceFile(
  env: ExtractionJobEnv,
  authHeader: string,
  path: string,
  userId?: string,
): Promise<Uint8Array> {
  if (userId && !isSafeStoragePath(path, userId)) {
    throw new Error('Invalid file storage path.');
  }
  // The worker's own service credential reads the temp upload; the
  // caller's token may be a Firebase ID token, which Supabase storage
  // rejects — ownership was already checked against userId above.
  const response = await fetch(apiUrl(env, `/storage/v1/object/authenticated/${BUCKET}/${encodeStoragePath(path)}`), {
    headers: databaseHeaders(env, serviceAuthHeader(env) || authHeader),
  });
  if (!response.ok) throw new Error(response.status === 404 ? 'Source upload is no longer available.' : `Source download failed: ${response.status}`);
  const arrayBuffer = await response.arrayBuffer();
  if (!arrayBuffer.byteLength || arrayBuffer.byteLength > MAX_SOURCE_BYTES) throw new Error('Source file exceeds the processing limit.');
  return new Uint8Array(arrayBuffer);
}

export async function deleteSourceFile(env: ExtractionJobEnv, authHeader: string, path: string): Promise<void> {
  try {
    const response = await fetch(apiUrl(env, `/storage/v1/object/${BUCKET}/${encodeStoragePath(path)}`), {
      method: 'DELETE',
      headers: databaseHeaders(env, serviceAuthHeader(env) || authHeader),
    });
    // A refused delete used to look exactly like a successful one, which is how sources piled up.
    if (!response.ok && response.status !== 404) {
      console.error('Extraction source cleanup failed.', { path, status: response.status });
    }
  } catch (error) {
    console.error('Extraction source cleanup failed.', { path, error });
  }
}

/** Sources older than this are swept even if their job never reached the delete above. */
/**
 * How long an extraction upload is kept, in the one place the number lives.
 *
 * Owner's order (2026-12-28): an uploaded file stays at most three hours, then it is deleted
 * completely. The sweeper (quarter-hour cron) and the "your file expired" message both read this
 * constant: a retention window that exists as two literals drifts, and the drift is a member
 * reading a promise the sweeper does not keep. A finished job deletes its source immediately;
 * this window is only the backstop for abandoned/stuck jobs.
 *
 * Cosmo chat files share this bucket under the `deferred/` prefix and live
 * under a different promise (three days, cosmoRetention.ts). This sweep is
 * the create-flow promise only and must never reach into `deferred/`:
 * without the exemption below it deleted a member's Cosmo file at three
 * hours, two days and twenty-one hours before the agent was done with it.
 */
export const EXTRACTION_UPLOAD_RETENTION_HOURS = 3;
const STALE_UPLOAD_MS = EXTRACTION_UPLOAD_RETENTION_HOURS * 60 * 60 * 1000;

/**
 * Deletes extraction uploads that outlived their job. deleteSourceFile only runs when a job finishes,
 * and a job that is abandoned mid-flight never finishes, so those files stay forever. This sweep is
 * the backstop: anything in the bucket older than the retention window goes, whether or not a job owns it.
 */
export async function deleteStaleExtractionUploads(env: ExtractionJobEnv): Promise<number> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return 0;
  const headers = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
  const cutoff = Date.now() - STALE_UPLOAD_MS;
  type Entry = { name: string; id: string | null; created_at?: string };
  const list = async (prefix: string): Promise<Entry[]> => {
    const response = await fetch(apiUrl(env, `/storage/v1/object/list/${BUCKET}`), {
      method: 'POST',
      headers,
      body: JSON.stringify({ prefix, limit: 1000, sortBy: { column: 'name', order: 'asc' } }),
    });
    if (!response.ok) throw new Error(await apiFailureFrom('list failed', response));
    return await response.json() as Entry[];
  };
  const stale: string[] = [];
  const top = await list('');
  for (const folder of top.slice(0, 500)) {
    // Cosmo chat files (three-day retention) are not creation uploads.
    if (folder.name === 'deferred') continue;
    if (folder.id) {
      if (folder.created_at && Date.parse(folder.created_at) < cutoff) stale.push(folder.name);
      continue;
    }
    // <uid>/<jobId>/<file>: walk one more level so the age of the file itself decides.
    for (const jobFolder of await list(folder.name)) {
      if (jobFolder.id) {
        if (jobFolder.created_at && Date.parse(jobFolder.created_at) < cutoff) {
          stale.push(`${folder.name}/${jobFolder.name}`);
        }
        continue;
      }
      for (const file of await list(`${folder.name}/${jobFolder.name}`)) {
        if (file.id && file.created_at && Date.parse(file.created_at) < cutoff) {
          stale.push(`${folder.name}/${jobFolder.name}/${file.name}`);
        }
      }
    }
  }
  for (let i = 0; i < stale.length; i += 100) {
    const response = await fetch(apiUrl(env, `/storage/v1/object/${BUCKET}`), {
      method: 'DELETE',
      headers,
      body: JSON.stringify({ prefixes: stale.slice(i, i + 100) }),
    });
    if (!response.ok) throw new Error(await apiFailureFrom('delete failed', response));
  }
  return stale.length;
}
