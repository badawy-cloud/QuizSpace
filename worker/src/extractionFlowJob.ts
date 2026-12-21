/**
 * Job rows for the create-page flow.
 *
 * The create page does its extraction as one long client-side sequence: it uploads the file, calls
 * /api/ai/cosmo-ocr for the pages, then /api/ai/generate-from-transcription for the questions. None
 * of those calls created a job row, so a run had no server-side state: the progress panel promised
 * "progress is saved, come back from the processing centre" while there was nothing to come back to,
 * and a failure had nowhere to put its reason.
 *
 * These helpers write a job row underneath that flow without changing what the client sends or gets
 * back. The row is keyed by the transcription digest, so a retry of the same content lands on the
 * same row instead of piling up new ones, and it is marked origin='create_flow' so the daily cap
 * keeps charging the run once (its own generation log row) rather than twice.
 */
import type { Env } from './platform';

export type FlowJobEnv = Pick<Env, 'SUPABASE_URL' | 'SUPABASE_ANON_KEY' | 'SUPABASE_SERVICE_ROLE_KEY'>;

export interface FlowJobInput {
  transcriptSha256: string;
  pageCount: number;
  sourceFileName?: string | null;
  requestedQuestionCount?: number | null;
  /**
   * One id for the whole create-page run. A scan is read a page at a time, and the page digest used
   * to be the row's identity: pages whose text hashed alike collided on the unique key and the
   * second write was refused, so a run of eleven pages could leave two rows or none. With a run id
   * every page lands on the same row, which is also the row a person can see in the processing
   * centre.
   */
  runId?: string | null;
  /** Which page of the run this call is, and how many there are, so only the last one closes it. */
  runIndex?: number | null;
  runTotal?: number | null;
}

function baseUrl(env: FlowJobEnv): string {
  return env.SUPABASE_URL.replace(/\/$/, '');
}

function headers(env: FlowJobEnv, authHeader: string): Record<string, string> {
  const bearer = env.SUPABASE_SERVICE_ROLE_KEY ? `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}` : authHeader;
  return {
    'Content-Type': 'application/json',
    apikey: env.SUPABASE_SERVICE_ROLE_KEY || env.SUPABASE_ANON_KEY,
    Authorization: bearer,
  };
}

function flowKey(input: FlowJobInput): string {
  return input.runId ? `flow:run:${input.runId}` : `flow:${input.transcriptSha256}`;
}

/**
 * Write one job row, with the run's own identity fields, and whatever state the caller has.
 *
 * Returns null instead of throwing: a bookkeeping row must never be able to fail the extraction it
 * describes. A refusal is logged with the body Supabase sent back, because a silent null here is how
 * a clean run came to leave nothing behind and nobody could say why.
 */
async function insertFlowJob(
  env: FlowJobEnv,
  authHeader: string,
  userId: string,
  input: FlowJobInput,
  state: Record<string, unknown>,
): Promise<string | null> {
  if (!env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  try {
    const created = await fetch(`${baseUrl(env)}/rest/v1/extraction_jobs`, {
      method: 'POST',
      headers: { ...headers(env, authHeader), Prefer: 'return=representation' },
      body: JSON.stringify({
        user_id: userId,
        idempotency_key: flowKey(input),
        origin: 'create_flow',
        // These columns are NOT NULL on the table. A create-page run has no stored file path of its
        // own (the client uploads it and never tells this route), so the row records the run's
        // identity instead of pretending to point at an object that may already be deleted.
        file_storage_path: `create-flow/${input.transcriptSha256}`,
        file_mime_type: 'application/octet-stream',
        extraction_mode: 'literal',
        source_file_name: input.sourceFileName?.trim().slice(0, 255) || null,
        requested_question_count: input.requestedQuestionCount || null,
        ...state,
      }),
    });
    if (!created.ok) {
      const detail = await created.text().catch(() => '');
      console.warn('Create-flow job row was refused', { status: created.status, detail: detail.slice(0, 300) });
      return null;
    }
    const rows = await created.json() as Array<{ id?: string }>;
    return rows?.[0]?.id || null;
  } catch (error) {
    console.warn('Create-flow job row could not be written', error);
    return null;
  }
}

/**
 * Create or adopt the job row for this run. Never throws: a bookkeeping row must not be able to
 * fail the extraction it is describing, so a refusal here only costs the row.
 */
export async function startFlowJob(
  env: FlowJobEnv,
  authHeader: string,
  userId: string,
  input: FlowJobInput,
): Promise<string | null> {
  if (!env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  const key = encodeURIComponent(flowKey(input));
  try {
    // One row per transcription batch, keyed by the transcription digest. Grouping several batches
    // into one "run" row was tried and dropped: the client sends no run id, so the only way to
    // group is a time window, and a failure in a later file would then mark an earlier, successful
    // run as failed. A row per batch is honest about what each call produced.
    const existing = await fetch(
      `${baseUrl(env)}/rest/v1/extraction_jobs?user_id=eq.${encodeURIComponent(userId)}&idempotency_key=eq.${key}&select=id`,
      { headers: headers(env, authHeader) },
    );
    if (existing.ok) {
      const rows = await existing.json() as Array<{ id?: string }>;
      const found = rows?.[0]?.id;
      if (found) {
        await fetch(`${baseUrl(env)}/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(found)}`, {
          method: 'PATCH',
          headers: headers(env, authHeader),
          body: JSON.stringify({
            status: 'processing',
            progress_percentage: 5,
            progress_message: 'جارٍ استخراج الأسئلة من الملف.',
            error_message: null,
            completed_at: null,
          }),
        });
        return found;
      }
    }
    return await insertFlowJob(env, authHeader, userId, input, {
      status: 'processing',
      progress_percentage: 5,
      progress_message: 'جارٍ استخراج الأسئلة من الملف.',
    });
  } catch (error) {
    console.warn('Create-flow job row could not be written', error);
    return null;
  }
}

/**
 * The response a previous run produced for exactly this content, if there is one. The transcription
 * digest is the fingerprint: same document text in, same questions out, no second composition.
 */
export async function readFlowCache(
  env: FlowJobEnv,
  authHeader: string,
  userId: string,
  transcriptSha256: string,
): Promise<unknown | null> {
  if (!env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  try {
    const response = await fetch(
      `${baseUrl(env)}/rest/v1/extraction_jobs?user_id=eq.${encodeURIComponent(userId)}&idempotency_key=eq.${encodeURIComponent(`flow:${transcriptSha256}`)}&status=eq.complete&select=*&limit=1`,
      { headers: headers(env, authHeader) },
    );
    if (!response.ok) {
      console.warn('Create-flow cache read refused', { status: response.status });
      return null;
    }
    const rows = await response.json() as Array<{ cached_response?: unknown }>;
    const cached = rows?.[0]?.cached_response;
    return cached && typeof cached === 'object' ? cached : null;
  } catch (error) {
    console.warn('Create-flow cache could not be read', error);
    return null;
  }
}

/**
 * Write the run's progress to its row while it runs.
 *
 * The row used to be created at the start and touched again only when the run finished, so a long
 * scan showed 5% for its whole life: the page had nothing to show, and from outside a slow run and
 * a hung one looked exactly the same. This writes the part count after every part. Bookkeeping must
 * never fail the run it describes, so a refusal here only costs the update.
 */
export async function reportFlowJobProgress(
  env: FlowJobEnv,
  authHeader: string,
  jobId: string | null,
  progress: { processed: number; total: number; message?: string },
): Promise<void> {
  if (!jobId || !progress.total) return;
  const percentage = Math.max(5, Math.min(95, 5 + Math.round((progress.processed / progress.total) * 90)));
  try {
    const response = await fetch(`${baseUrl(env)}/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}`, {
      method: 'PATCH',
      headers: headers(env, authHeader),
      body: JSON.stringify({
        progress_percentage: percentage,
        progress_message: (progress.message || `تم تحليل ${progress.processed} من ${progress.total} أجزاء.`).slice(0, 200),
        processed_chunks: progress.processed,
        total_chunks: progress.total,
      }),
    });
    if (!response.ok) console.warn('Create-flow progress update refused', { status: response.status });
  } catch (error) {
    console.warn('Create-flow progress update failed', error);
  }
}

export async function finishFlowJob(
  env: FlowJobEnv,
  authHeader: string,
  jobId: string | null,
  outcome: { status: 'complete' | 'error'; questions?: unknown[]; error?: string; questionCount?: number; response?: unknown },
  input?: FlowJobInput | null,
  userId?: string,
): Promise<void> {
  // Only the last page of a run closes its row. A page that finishes early leaves the row open and
  // carries its questions and counters forward, so the processing centre shows one run in progress
  // rather than a run that flickers complete after every page.
  const runTotal = Number(input?.runTotal || 0);
  const runIndex = Number(input?.runIndex || 0);
  const isFinalPage = !runTotal || !runIndex || runIndex >= runTotal;
  if (!jobId) {
    // No row was created when the run started - a refusal, a lost write, or a deploy that predates
    // the row. The run still happened, so its row is written now with everything it produced:
    // without this a clean run could leave nothing behind, and the processing centre showed nothing
    // while the extraction was measurable nowhere but the browser tab that made it.
    if (!input || !userId) return;
    await insertFlowJob(env, authHeader, userId, input, outcome.status === 'complete'
      ? {
        status: 'complete',
        progress_percentage: 100,
        progress_message: 'تم استخراج الأسئلة.',
        completed_at: new Date().toISOString(),
        questions_json: outcome.questions || [],
        ...(outcome.response ? { cached_response: outcome.response } : {}),
        error_message: null,
      }
      : {
        status: 'error',
        progress_percentage: 100,
        progress_message: 'تعذر إكمال استخراج الأسئلة.',
        completed_at: new Date().toISOString(),
        error_message: (outcome.error || 'Extraction failed.').slice(0, 1000),
      });
    return;
  }
  try {
    let questions = outcome.questions || [];
    if (outcome.status === 'complete') {
      // The run can arrive in more than one batch; keep every batch's questions on the one row so
      // the stored job matches what the reader actually received.
      try {
        const current = await fetch(
          `${baseUrl(env)}/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}&select=questions_json`,
          { headers: headers(env, authHeader) },
        );
        if (current.ok) {
          const rows = await current.json() as Array<{ questions_json?: unknown[] }>;
          const previous = Array.isArray(rows?.[0]?.questions_json) ? rows[0].questions_json as any[] : [];
          if (previous.length) {
            const seen = new Set(previous.map(row => String(row?.text || '')));
            questions = [...previous, ...questions.filter(row => !seen.has(String((row as any)?.text || '')))];
          }
        }
      } catch { /* merging is a nicety; the row still records this batch */ }
    }
    const body: Record<string, unknown> = (outcome.status === 'complete' && !isFinalPage)
      ? {
        status: 'processing',
        progress_percentage: Math.max(5, Math.min(95, Math.round((runIndex / runTotal) * 100))),
        progress_message: `تم تحليل ${runIndex} من ${runTotal} صفحات.`,
        questions_json: questions,
        ...(outcome.response ? { cached_response: outcome.response } : {}),
        error_message: null,
      }
      : outcome.status === 'complete'
      ? {
        status: 'complete',
        progress_percentage: 100,
        progress_message: 'تم استخراج الأسئلة.',
        completed_at: new Date().toISOString(),
        questions_json: questions,
        // The whole response the client received, so a repeat upload of the same content can be
        // answered with the same body instead of spending another composition.
        ...(outcome.response ? { cached_response: outcome.response } : {}),
        error_message: null,
      }
      : {
        status: 'error',
        progress_percentage: 100,
        progress_message: 'تعذر إكمال استخراج الأسئلة.',
        completed_at: new Date().toISOString(),
        error_message: (outcome.error || 'Extraction failed.').slice(0, 1000),
      };
    const response = await fetch(`${baseUrl(env)}/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}`, {
      method: 'PATCH',
      headers: headers(env, authHeader),
      body: JSON.stringify(body),
    });
    if (!response.ok) console.warn('Create-flow job row could not be updated', { status: response.status });
  } catch (error) {
    console.warn('Create-flow job row could not be updated', error);
  }
}
