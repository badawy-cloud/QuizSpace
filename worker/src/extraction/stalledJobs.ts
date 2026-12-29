import type { Env } from '../platform';
import { apiFailureFrom } from '../apiFailure';
import { apiUrl, databaseHeaders, serviceAuthHeader } from './storage';
import { enqueueExtractionJob } from '../queue';

/**
 * The sweep that makes "the operation keeps running" true without a client.
 *
 * A job is created, then queued, and a queue consumer does the reading. Nothing about that needs a
 * browser: closing the tab or the app does not stop the work. What DID need a browser was recovery. A
 * job whose queue message died after its two retries, or whose worker was killed mid-run, went back to
 * nobody - the only thing that revived it was a client read (`restartExpiredJob` on a GET), so a member
 * who closed the app and did not come back left a row in `processing` for ever, and the questions they
 * paid to extract were never read by anyone.
 *
 * This sweep is the owner of that recovery. Two classes, and nothing else:
 *   - `pending` and older than a grace window: its enqueue was lost, or the queue is behind.
 *   - `processing` whose lease has expired: the worker that held it is gone. A live worker renews its
 *     lease on a heartbeat, so a job that is genuinely being read is never touched here.
 *
 * Two sweeps cannot fight over the same job: each revival is a conditional update (the same condition
 * the query used, in the PATCH), so exactly one of them gets a row back and only that one enqueues. The
 * update also moves `updated_at` forward, which takes the job out of the grace window for the next run.
 * A duplicate queue message would be harmless anyway - a consumer claims a job by flipping it out of
 * `pending` with a conditional update, so the second one finds nothing to claim.
 */

/** The trigger this sweep runs on, so the scheduled handler can tell the two ticks apart. */
export const EXTRACTION_SWEEP_CRON = '*/5 * * * *';

/** How long a pending job may sit before the sweep assumes its queue message was lost. */
export const STALLED_JOB_PENDING_GRACE_MS = 2 * 60 * 1000;
/** One sweep's ceiling: a backlog drains over a few runs instead of stampeding the queue. */
export const STALLED_JOB_SWEEP_LIMIT = 20;

export interface StalledJobSweepResult {
  /** Jobs the query offered as stalled. */
  candidates: number;
  /** Jobs this sweep actually took and re-queued. */
  requeued: number;
}

export async function sweepStalledExtractionJobs(env: Env): Promise<StalledJobSweepResult> {
  const authHeader = serviceAuthHeader(env);
  if (!authHeader) {
    // Without the worker's own credential there is nothing to read and nothing to fix. Say so once;
    // the next run tries again.
    console.error('Extraction sweep skipped: SUPABASE_SERVICE_ROLE_KEY is not configured.');
    return { candidates: 0, requeued: 0 };
  }
  const now = new Date().toISOString();
  const staleBefore = new Date(Date.now() - STALLED_JOB_PENDING_GRACE_MS).toISOString();
  // Two plain queries rather than one nested filter: PostgREST's grammar inside a logical group is easy
  // to get wrong, and a filter it rejects fails the whole sweep silently. A processing job is taken when
  // its lease has expired OR it has none at all - `lt` never matches NULL, and a worker that died between
  // clearing the lease and writing the next state leaves exactly that, `processing` and untouched for ever.
  const generateDeadlineBefore = new Date(Date.now() - 12 * 60 * 1000).toISOString();
  const classes = [
    `status=eq.pending&updated_at=lt.${encodeURIComponent(staleBefore)}`,
    `status=eq.processing&updated_at=lt.${encodeURIComponent(staleBefore)}&or=(processing_lease_expires_at.lt.${encodeURIComponent(now)},processing_lease_expires_at.is.null)`,
    // A generate job past its hard deadline is ended even if its lease
    // heartbeat is still renewing: heartbeat proves a worker exists, not
    // that the job is advancing (the stuck-at-70% failure).
    `status=eq.processing&extraction_mode=eq.generate&created_at=lt.${encodeURIComponent(generateDeadlineBefore)}`,
  ];
  const candidates: Array<{ id: string; status: string; user_id: string; extraction_mode?: string; created_at?: string; requested_question_count?: number; condition: string }> = [];
  for (const filter of classes) {
    const response = await fetch(
      apiUrl(env, `/rest/v1/extraction_jobs?${filter}&select=id,status,user_id,extraction_mode,created_at,requested_question_count&order=updated_at.asc&limit=${STALLED_JOB_SWEEP_LIMIT}`),
      { headers: databaseHeaders(env, authHeader) },
    );
    if (!response.ok) throw new Error(await apiFailureFrom('Stalled extraction job read failed', response));
    const rows = await response.json() as Array<{ id: string; status: string; user_id: string; extraction_mode?: string; created_at?: string; requested_question_count?: number }>;
    for (const row of rows) if (!candidates.some(c => c.id === row.id)) candidates.push({ ...row, condition: filter });
  }
  if (!candidates.length) return { candidates: 0, requeued: 0 };

  let requeued = 0;
  for (const job of candidates) {
    // Per-job deadline: a generation job older than 10 minutes is ended
    // honestly (refunded) instead of reviving/restating forever at 10%.
    const generateLimitMs = (job.requested_question_count || 20) <= 5 ? 3 * 60 * 1000
      : (job.requested_question_count || 20) <= 20 ? 6 * 60 * 1000 : 12 * 60 * 1000;
    if (job.extraction_mode === 'generate' && job.created_at
      && Date.now() - Date.parse(job.created_at) > generateLimitMs) {
      await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(job.id)}&${job.condition}`), {
        method: 'PATCH',
        headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=minimal' }),
        body: JSON.stringify({
          status: 'error',
          progress_message: 'توليد الأسئلة من الملف خد وقت أطول من المسموح فوقفناه بدل ما يفضل معلّق. جرّب تاني، ولو الملف كبير قسّمه أو قلّل العدد. مفيش حاجة اتخصمت منك.',
          error_message: 'توليد الأسئلة من الملف خد وقت أطول من المسموح فوقفناه بدل ما يفضل معلّق. جرّب تاني، ولو الملف كبير قسّمه أو قلّل العدد. مفيش حاجة اتخصمت منك.',
          processing_token: null,
          processing_lease_expires_at: null,
        }),
      }).catch(() => undefined);
      continue;
    }
    // The same condition the query used, now as the thing that decides who wins: a job whose lease was
    // renewed, or whose enqueue landed a moment ago, no longer matches and is left alone.
    const revive = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(job.id)}&${job.condition}`), {
      method: 'PATCH',
      headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
      body: JSON.stringify({
        status: 'pending',
        processing_token: null,
        processing_lease_expires_at: null,
        ...(job.status === 'processing'
          ? { progress_message: 'استؤنفت مهمة الاستخراج بعد انقطاع قصير.' }
          : {}),
      }),
    });
    if (!revive.ok) {
      console.error('Stalled extraction job revival failed.', { jobId: job.id, status: revive.status });
      continue;
    }
    const revived = await revive.json() as unknown[];
    if (!revived.length) continue;
    try {
      await enqueueExtractionJob(env, authHeader, job.id);
      requeued += 1;
    } catch (error) {
      // The row is pending again, so the next sweep finds it. Nothing is lost but five minutes.
      console.error('Stalled extraction job could not be queued.', { jobId: job.id, error });
    }
  }
  if (requeued) console.info('Extraction sweep revived stalled jobs.', { candidates: candidates.length, requeued });
  return { candidates: candidates.length, requeued };
}
