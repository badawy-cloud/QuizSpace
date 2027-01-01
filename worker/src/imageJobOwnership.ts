/**
 * Cosmo image-job ownership (2027-01-01).
 *
 * The provider job id is not a capability: before this, POST
 * /api/ai/image/job trusted the client's jobId + keyIndex, so any signed-in
 * member who learned another member's job id could poll it and receive that
 * member's image. Now the worker records (job_id, user_id, key_index) in
 * public.cosmo_image_jobs at submit time — both submit paths, the direct
 * route and the Cosmo generate_image tool — and the poll checks the record:
 * unknown job, another member's job, and an expired record all answer the
 * same generic not-found, and the stored key_index is authoritative (the
 * client's copy is ignored). The table holds no prompt and no image bytes.
 *
 * Fail closed: if the ownership record cannot be written, the submit is
 * refused rather than handing out a job nobody can prove they own; if the
 * record cannot be read, the poll is refused rather than trusting the id.
 */
import type { Env } from './platform';

export const IMAGE_JOB_TTL_MS = 3 * 24 * 60 * 60 * 1000;
/** Incognito image jobs: ownership metadata only, gone within the hour. */
export const IMAGE_JOB_NO_STORE_TTL_MS = 60 * 60 * 1000;

type FetchFn = typeof fetch;

function serviceHeaders(env: Env): Record<string, string> | null {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  return { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
}

function baseUrl(env: Env): string {
  return env.SUPABASE_URL.replace(/\/$/, '');
}

/** Record who owns a freshly submitted provider job. Throws when it cannot. */
export async function recordImageJob(
  env: Env,
  input: { userId: string; jobId: string; keyIndex: number; noStore?: boolean },
  fetchFn: FetchFn = fetch,
  now: () => number = Date.now,
): Promise<void> {
  const headers = serviceHeaders(env);
  if (!headers) throw new Error('image job ownership store is not configured');
  const ttl = input.noStore ? IMAGE_JOB_NO_STORE_TTL_MS : IMAGE_JOB_TTL_MS;
  // Opportunistic sweep: expired ownership rows die on the next submit, so
  // no cron has to know this table exists. Best-effort; never blocks submit.
  await fetchFn(
    `${baseUrl(env)}/rest/v1/cosmo_image_jobs?expires_at=lt.${encodeURIComponent(new Date(now()).toISOString())}`,
    { method: 'DELETE', headers },
  ).catch(() => null);
  const inserted = await fetchFn(`${baseUrl(env)}/rest/v1/cosmo_image_jobs`, {
    method: 'POST',
    headers: { ...headers, Prefer: 'return=minimal' },
    body: JSON.stringify({
      job_id: input.jobId,
      user_id: input.userId,
      key_index: input.keyIndex,
      expires_at: new Date(now() + ttl).toISOString(),
    }),
  });
  if (!inserted.ok) {
    throw new Error(`image job ownership record failed (${inserted.status})`);
  }
}

/**
 * The key index to poll with, when `userId` owns `jobId` and the record is
 * live; null for unknown, foreign, or expired jobs alike (no existence leak).
 */
export async function ownedImageJobKeyIndex(
  env: Env,
  input: { userId: string; jobId: string },
  fetchFn: FetchFn = fetch,
  now: () => number = Date.now,
): Promise<number | null> {
  const headers = serviceHeaders(env);
  if (!headers) return null;
  const query = `${baseUrl(env)}/rest/v1/cosmo_image_jobs`
    + `?job_id=eq.${encodeURIComponent(input.jobId)}`
    + `&user_id=eq.${encodeURIComponent(input.userId)}`
    + `&expires_at=gt.${encodeURIComponent(new Date(now()).toISOString())}`
    + '&select=key_index&limit=1';
  const response = await fetchFn(query, { headers }).catch(() => null);
  if (!response || !response.ok) return null;
  const rows = (await response.json().catch(() => null)) as Array<{ key_index?: unknown }> | null;
  const keyIndex = Array.isArray(rows) ? Number(rows[0]?.key_index) : NaN;
  return Number.isInteger(keyIndex) && keyIndex >= 1 ? keyIndex : null;
}
