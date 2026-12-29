import {
  controlExtractionJob,
  createOrGetExtractionJob,
  fetchJobByIdempotency,
  getExtractionJob,
  listActiveExtractionJobs,
  processExtractionJob,
  restartExpiredJob,
  validateCreateExtractionJobInput,
  type ExtractionJobControl,
} from './extractionJobs';
import { serviceAuthHeader } from './extraction/storage';
import { claimTask, finishTask, taskIdempotencyKey } from './taskLedger';
import { scheduleExtractionJob } from './queue';
import { publicExtractionJob, type Env } from './platform';
import { checkAiDailyCap } from './aiDailyCaps';
import { json, isAuthenticated, type RouteContext, type RouteResult, routePath } from './routes';

const JOB_ID = '[0-9a-f-]{36}';
function isExtractionPath(path: string): boolean {
  return path === '/api/ai/extraction-jobs'
    || new RegExp(`^/api/ai/extraction-jobs/${JOB_ID}$`, 'i').test(path)
    || new RegExp(`^/api/ai/extraction-jobs/${JOB_ID}/(pause|resume|cancel|retry-failed)$`, 'i').test(path);
}
export function isExtractionJobRequest(request: Request): boolean {
  return isExtractionPath(routePath(request));
}

const controls = new Set<ExtractionJobControl>(['pause', 'resume', 'cancel', 'retry-failed']);

function startPendingExtraction(context: RouteContext, dbAuthHeader: string, jobId: string, taskId?: string): void {
  if (!context.executionCtx) return;
  context.executionCtx.waitUntil((async () => {
    try {
      await processExtractionJob(context.env, dbAuthHeader, jobId, async (parentJobId, chunkIds) => {
        await Promise.all(chunkIds.map(chunkId => context.env.EXTRACTION_JOBS.send({
          jobId: parentJobId,
          chunkId,
          ...(taskId ? { taskId } : {}),
          ...(context.env.SUPABASE_SERVICE_ROLE_KEY ? {} : { authHeader: dbAuthHeader }),
        })));
      });
      if (taskId) {
        const completedJob = await getExtractionJob(context.env, dbAuthHeader, jobId);
        if (completedJob?.status === 'complete') {
          await finishTask(context.env, dbAuthHeader, taskId, 'succeeded');
        } else if (completedJob?.status === 'error') {
          await finishTask(context.env, dbAuthHeader, taskId, 'failed', completedJob.error_message || 'Extraction job failed.');
        }
      }
    } catch (error) {
      console.error('Inline extraction fallback failed; queue retry remains available.', { jobId, error });
    }
  })());
}

export async function handleExtractionRoutes(context: RouteContext): Promise<RouteResult> {
  const path = routePath(context.request);
  if (!isExtractionPath(path)) return null;
  if (!isAuthenticated(context.userId)) return json({ error: 'Authentication required' }, 401, context.headers);

  // The caller's identity is settled above: a Supabase JWT, or a Firebase ID token the mobile
  // bridge verified. Their token is not a database credential (PostgREST refuses a Firebase
  // token), so the worker's own credential does the database work and every query below names
  // the resolved user id. Nothing here trusts a user id from the request body.
  const dbAuthHeader = serviceAuthHeader(context.env);
  if (!dbAuthHeader) return json({ error: 'Extraction storage is not configured.' }, 503, context.headers);

  if (context.request.method === 'GET') {
    if (path === '/api/ai/extraction-jobs') {
      const jobs = await listActiveExtractionJobs(context.env, dbAuthHeader, context.userId);
      return json({ jobs: jobs.map(publicExtractionJob) }, 200, context.headers);
    }
    const jobId = path.split('/')[4] || '';
    let job = await getExtractionJob(context.env, dbAuthHeader, jobId, context.userId);
    if (!job) return json({ error: 'Extraction job not found' }, 404, context.headers);
    // Resume must revive, not just report: a job whose worker died (lease
    // expired at 95%) showed the member nothing on resume because GET never
    // restarted it. Revive + reschedule here, same as the create path.
    job = await restartExpiredJob(context.env, dbAuthHeader, job);
    if (job.status === 'pending') {
      const scheduled = await scheduleExtractionJob(context.env, dbAuthHeader, job.id);
      if (!scheduled) startPendingExtraction(context, dbAuthHeader, job.id);
    }
    return json(publicExtractionJob(job), 200, context.headers);
  }

  const segments = path.split('/');
  if (segments.length === 6 && context.request.method === 'POST') {
    const jobId = segments[4] || '';
    const control = segments[5] as ExtractionJobControl;
    if (!controls.has(control)) return json({ error: 'Unsupported job control' }, 400, context.headers);
    const job = await controlExtractionJob(context.env, dbAuthHeader, jobId, control, context.userId);
    if (!job) return json({ error: 'Extraction job not found' }, 404, context.headers);
    if (job.status === 'pending') {
      const scheduled = await scheduleExtractionJob(context.env, dbAuthHeader, job.id);
      if (!scheduled) startPendingExtraction(context, dbAuthHeader, job.id);
    }
    return json(publicExtractionJob(job), 200, context.headers);
  }

  if (context.request.method !== 'POST' || path !== '/api/ai/extraction-jobs') {
    return json({ error: 'Method not allowed' }, 405, context.headers);
  }
  const parsedBody = await context.request.json().catch(() => null) as unknown;
  if (!parsedBody || typeof parsedBody !== 'object' || Array.isArray(parsedBody)) {
    return json({ error: 'Invalid JSON request.' }, 400, context.headers);
  }
  const body = parsedBody as Record<string, unknown>;
  const extractionMode = body.extractionMode === 'generate' ? 'generate' as const : 'literal' as const;
  const input = {
    idempotencyKey: typeof body.idempotencyKey === 'string' ? body.idempotencyKey : '',
    fileStoragePath: typeof body.fileStoragePath === 'string' ? body.fileStoragePath : '',
    mimeType: typeof body.mimeType === 'string' ? body.mimeType : '',
    sourceFileName: typeof body.sourceFileName === 'string' ? body.sourceFileName.slice(0, 255) : undefined,
    extractionMode,
    customInstruction: typeof body.customInstruction === 'string' ? body.customInstruction : undefined,
    requestedQuestionCount: extractionMode === 'generate' && Number.isInteger(body.requestedQuestionCount) && Number(body.requestedQuestionCount) > 0 ? Number(body.requestedQuestionCount) : undefined,
  };
  const validationError = validateCreateExtractionJobInput(input, context.userId);
  if (validationError) return json({ error: 'Invalid extraction job request' }, 400, context.headers);

  // A job counts against the same daily generation allowance as /generate, from the moment it is
  // created. An idempotent re-create of a job that already exists is not new spend (it was
  // counted when first created), so it is answered before the cap check; a genuinely new job
  // over the cap, or one whose counter cannot be read, is refused before any model work starts.
  const existingJob = await fetchJobByIdempotency(context.env, dbAuthHeader, context.userId, input.idempotencyKey);
  if (!existingJob) {
    const extractionQuota = await checkAiDailyCap(context.env, context.userId, 'generation', { failClosed: true });
    if (!extractionQuota.ok) {
      return json(
        { error: extractionQuota.message, code: extractionQuota.code },
        extractionQuota.status ?? 429,
        context.headers,
      );
    }
  }

  let job = await createOrGetExtractionJob(context.env, dbAuthHeader, context.userId, input);
  let taskId: string | undefined;
  try {
    const task = await claimTask(context.env, dbAuthHeader, {
      taskType: 'extraction',
      idempotencyKey: taskIdempotencyKey('extraction', input.idempotencyKey),
      userId: context.userId,
      maxAttempts: 3,
    });
    taskId = task?.id;
  } catch (error) {
    console.error('Task ledger claim failed; extraction job remains available', error);
  }
  job = await restartExpiredJob(context.env, dbAuthHeader, job);
  if (job.status === 'pending') {
    const scheduled = await scheduleExtractionJob(context.env, dbAuthHeader, job.id, taskId);
    if (!scheduled) startPendingExtraction(context, dbAuthHeader, job.id, taskId);
  }
  return json({ job: publicExtractionJob(job) }, 202, context.headers);
}
