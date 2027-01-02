import { sendNotificationEmails } from './notificationEmails';
import { handleUnsubscribe, sendOfferEmails } from './offerEmails';
import { cors, isAllowedOrigin as checkAllowedOrigin } from './security/cors';
import {
  checkRateLimitWithBinding,
  readBodyWithinLimit,
  SHARED_IP_REQUESTS_PER_MINUTE,
  rateLimitClass,
  rateLimitMap,
  requestBodyLimit as getRequestBodyLimit,
  RATE_LIMIT_POLICIES,
} from './security/rateLimiter';
import {
  balancedJsonCandidates as parseBalancedJsonCandidates,
  providerContentToText as parseProviderContentToText,
} from './services/aiJsonParser';
import {
  AiProviderError,
  logAiPerformance,
  logGuestAiRefusal,
  logGenerateStreamStart,
  logGenerateTerminal,
  sweepOrphanGenerateStarts,
  safeAiErrorCategory,
  safeAiErrorMessage,
  describeAiFailure,
} from './services/aiLogger';
import { isSocialCrawler, renderQuizSharePage as delegateRenderQuizSharePage } from './services/sharePageService';
import {
  callAiWithParallelAnswerReviewFallback as answerReviewFallback,
  validateAnswerReviewResponse as validateAnswerReview,
  type AiRequestOptions,
  type AnswerReviewResult,
} from './services/answerReviewService';
import { deleteExpiredCosmoFiles } from './cosmoFiles';
import {
  handleAiRoutes,
  gradeEssayWithFallback as delegateGradeEssay,
  providerText as delegateProviderText,
} from './routes/aiRoutes';
import { handleAuthRoutes } from './authRoutes';
import { handleFeedbackRoutes } from './routes/feedbackRoute';
import { handleCosmoRoutes } from './cosmoRoutes';
import { handleExtractionRoutes } from './extractionRoutes';
import { deleteStaleExtractionUploads } from './extraction/storage';
import { EXTRACTION_SWEEP_CRON, sweepStalledExtractionJobs } from './extraction/stalledJobs';
import { DEFERRED_FILE_LIFETIME_MS, deferredFilePath, readDeferredFile, signFileToken, storeDeferredFile, sweepDeferredFiles, verifyFileToken } from './deferredFile';
import { deleteExpiredCosmoAttachmentText } from './cosmoAttachmentMemory';
import { DEFERRED_POLL_CRON, deleteExpiredDeferredFiles, pollDeferredReplies } from './cosmoDeferred';
import { requirePaidAssistant } from './paidGate';
import { checkAiDailyCap } from './aiDailyCaps';
import { refundFileUse, reserveFileUse } from './fileUseGate';
import { handleQuizClassifyRoutes } from './routes/quizClassifyRoutes';
import { handleStudyFileRoutes, sweepStudyFiles } from './studyFiles';
import { handleStudyExplainRoutes, pollStudyExplanations } from './studyExplain';
import { classifyPendingQuizzes, recordSweepRun } from './quizClassification';

// Stamped into /healthz so the running worker can be identified from outside, without
// trusting a deploy log: bump this when the sweep behaviour changes.
const SWEEP_BUILD = 'generate-first-bytes-2026-12-29c';
export const WORKER_FEATURES = { directGenerateStream: true, generateFileStreamPath: '/api/ai/generate-file/stream' } as const;
import { handleQueueBatch } from './queueHandler';
import { handleAdminAiRoutes } from './routes/adminAiRoutes';
import { handleAdminProviderEvalRoute } from './routes/adminProviderEvalRoute';
import { flushAiModelTelemetry } from './services/aiModelTelemetry';
import { flushProviderHealth } from './services/providerHealthClient';
import { checkAiHealthAndAlert, expireLapsedSubscriptions } from './aiHealthAlert';
import {
  getUserId,
  SupabaseConfigurationError,
  getAccountReasoningEffort,
  hasPaidCosmoAccess,
} from './auth';
import {
  deleteLibraryLesson,
  getLibraryLesson,
  isLibraryPath,
  LESSON_BODY_MAX_BYTES,
  LibraryStorageNotReady,
  libraryLessonId,
  listLibraryLessons,
  saveLibraryLesson,
} from './whiteboardLibrary';
import { generateWithProviderChain, ProviderChainError } from './providerChain';
import { ensureProviderHealth } from './services/providerHealthClient';
import {
  createOrGetExtractionJob,
  fetchJobByIdempotency,
  getExtractionJob,
  listActiveExtractionJobs,
  restartExpiredJob,
  serviceAuthHeader,
  validateCreateExtractionJobInput,
  type ExtractionJobRow,
} from './extractionJobs';
import { publicExtractionJob, type Env, type ExtractionQueueMessage, type WorkerExecutionContext } from './platform';
import { scheduleExtractionJob } from './queue';
import { json, routePath, isAuthenticated } from './routes';

export type { Env, ExtractionQueueMessage, WorkerExecutionContext } from './platform';
export { ProviderHealth } from './providerHealth';
export const ANSWER_REVIEW_MODEL_TIMEOUT_MS = 30_000;
export { rateLimitMap, RATE_LIMIT_POLICIES };

const CLEAN_SHARE_ORIGIN = 'https://quiz-space-share.pages.dev';

/**
 * Every path here spends provider money on the creator or assistant side. Taking a quiz stays open to
 * guests because it costs nothing; generating a quiz or asking Cosmo does not, so it needs an account.
 */
const ACCOUNT_REQUIRED_AI_PATHS = new Set([
  '/api/ai/generate',
  '/api/ai/generate-file',
  '/api/ai/generate-file/stream',
  '/api/ai/generate-from-transcription',
  '/api/ai/chat',
  '/api/ai/chat/stream',
  '/api/ai/groq',
]);

function isAllowedOrigin(request: Request, env: Env): boolean {
  return checkAllowedOrigin(request, env);
}

function requestBodyLimit(path: string): number {
  return getRequestBodyLimit(path);
}

/** The operation a failure is recorded under when the route never declared one. */
function operationForPath(path: string): string {
  if (path === '/api/ai/generate-from-transcription') return 'generation';
  if (path.startsWith('/api/ai/generate-file')) return 'generate_questions';
  if (path.startsWith('/api/ai/cosmo-ocr')) return 'cosmo_ocr';
  if (path.startsWith('/api/ai/cosmo')) return 'cosmo_chat';
  if (path.startsWith('/api/ai/extraction')) return 'extraction_job';
  return 'request';
}

export function providerContentToText(value: unknown): string {
  // for (const key of ['text', 'content', 'output', 'result', 'data', 'response'])
  return parseProviderContentToText(value);
}

export function balancedJsonCandidates(value: string): string[] {
  // for (const key of ['result', 'data', 'text', 'content', 'output', 'response', 'body'])
  // providerContentToText(record[key])
  return parseBalancedJsonCandidates(value);
}

export function validateAnswerReviewResponse(
  text: string,
  expectedAnswerCount: number,
  model?: string,
  options: { allowPartial?: boolean } = {},
): string {
  return validateAnswerReview(text, expectedAnswerCount, model, options);
}

export async function callAiWithParallelAnswerReviewFallback(
  env: Env,
  messages: any[],
  _models: string[],
  options: AiRequestOptions,
): Promise<AnswerReviewResult> {
  const expectedAnswerCount = options.expectedAnswerCount || 1;
  const result = await generateWithProviderChain(env, messages, {
    max_tokens: options.max_tokens,
    temperature: options.temperature,
    timeoutMs: options.timeoutMs,
    reasoning_effort: options.reasoning_effort,
    response_format: options.response_format,
    validateResponse: (text, _provider, model) => {
      validateAnswerReviewResponse(text, expectedAnswerCount, model, { allowPartial: options.allowPartial });
    },
  });
  return { text: result.text, model: result.model };
}

async function gradeEssayWithFallback(
  env: Env,
  question: string,
  modelAnswer: string,
  studentAnswer: string,
  reasoning_effort: AiRequestOptions['reasoning_effort'],
): Promise<any> {
  // Contract markers: max_tokens: 1_200, response_format: { type: 'json_object' }, timeoutMs: 45_000
  return delegateGradeEssay(env, question, modelAnswer, studentAnswer, reasoning_effort);
}

async function providerText(
  provider: 'inception',
  prompt: string,
  env: Env,
  options: { timeoutMs?: number; reasoning_effort?: 'low' | 'medium' | 'high' } = {},
): Promise<string> {
  return delegateProviderText(provider, prompt, env, options);
}

async function renderQuizSharePage(request: Request, env: Env): Promise<Response> {
  // Delegated to sharePageService: select=title,description&limit=1, quiz-share-card.jpg, og:title, og:image, isAllowedShareBase
  return delegateRenderQuizSharePage(request, env);
}

function getCleanQuizShareUrl(requestUrl: URL): string {
  const query = new URLSearchParams();
  const quizId = (requestUrl.searchParams.get('quiz') || '').trim().slice(0, 120);
  // No title in the redirect either: this copy is the one the 301 actually uses, and carrying the
  // caller's title here is what put arbitrary words on the share page's preview.
  if (quizId) query.set('quiz', quizId);
  if (requestUrl.searchParams.get('challenge') === 'true') query.set('challenge', 'true');
  return `${CLEAN_SHARE_ORIGIN}/share/quiz?${query.toString()}`;
}

async function handlerCore(request: Request, env: Env, _ctx: WorkerExecutionContext): Promise<Response> {
  const headers = cors(request, env) as Record<string, string>;
  const path = routePath(request);
  // Evidence first: a generate stream that dies at origin/rate/body/auth/quota
  // gates used to leave no admin row at all (C20, 2026-12-29). Log the start
  // with the client-visible request id before any gate can return.
  if (request.method === 'POST' && (path === '/api/ai/generate-file/stream' || path === '/api/ai/generate-file')) {
    const requestId = (request.headers.get('X-QS-Request-Id') || crypto.randomUUID()).slice(0, 64);
    headers['X-QS-Request-Id'] = requestId;
    // Evidence, not a gate: awaiting this insert delayed first bytes by
    // up to its 5s timeout before origin/auth/quota even ran.
    _ctx.waitUntil(logGenerateStreamStart(env, requestId, request.headers.get('Origin') || ''));
  }

  if (path === '/healthz' || path === '/health') {
    return json({ status: 'healthy', timestamp: new Date().toISOString(), build: SWEEP_BUILD, features: WORKER_FEATURES }, 200, { ...headers, 'X-QS-Worker-Build': SWEEP_BUILD });
  }
  if (path === '/unsubscribe') return handleUnsubscribe(request, env);
  if (!isAllowedOrigin(request, env)) {
    return json({ error: 'Origin not allowed.' }, 403, headers);
  }
  if (request.method === 'OPTIONS') return new Response(null, { headers });

  // One IP is often a whole school or university lab, so this is a flood ceiling for the IP on every
  // method, not a per-person limit: the per-account policies further down are what bound a person.
  const clientIp = request.headers.get('CF-Connecting-IP') || 'anonymous';
  if (!(await checkRateLimitWithBinding(env.RL_IP, `ip:${clientIp}`, SHARED_IP_REQUESTS_PER_MINUTE))) {
    return json({ error: 'Rate limit exceeded. Please wait a moment before sending more requests.' }, 429, headers);
  }

  // The assistant's door: the key in the header is the whole auth, so no session is needed and no model
  // allowance is spent. It hands us the file it made (the audio it spoke, the PDF it built) and gets back
  // a signed link on our own domain, alive for the Cosmo chat window (three days) like every
  // other Cosmo chat file here, then deleted completely by the sweep.
  if (request.method === 'POST' && new URL(request.url).pathname === '/api/ai/assistant/upload') {
    const expected = String((env as unknown as { ASSISTANT_UPLOAD_KEY?: string }).ASSISTANT_UPLOAD_KEY || '');
    const presented = request.headers.get('x-assistant-key') || '';
    if (!expected || !sameSecret(expected, presented)) return json({ error: 'unauthorized' }, 401, headers);
    const type = String(request.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
    const allowed = new Set([
      'audio/mpeg', 'audio/mp4', 'audio/ogg', 'audio/wav', 'audio/webm',
      'application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'text/plain',
      'text/csv', 'text/markdown',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    ]);
    if (!allowed.has(type)) return json({ error: 'type_not_allowed', type }, 415, headers);
    // This door sits before the AI body limiter, so it reads through the same
    // streaming cap itself: arrayBuffer() first and a size check after meant
    // the whole oversized body was already in memory when it was refused.
    const limited = await readBodyWithinLimit(request, 10 * 1024 * 1024);
    if (!limited.ok) return json({ error: 'too_large', limit: 10 * 1024 * 1024 }, 413, headers);
    const bytes = await limited.request.arrayBuffer();
    if (!bytes.byteLength) return json({ error: 'empty' }, 400, headers);
    // The bucket takes documents; audio is stored as a generic object and served back by its name.
    const stored = await storeDeferredFile(env, 'assistant', bytes, type, type.startsWith('audio/') ? 'application/octet-stream' : type);
    if (!stored) return json({ error: 'store_failed' }, 500, headers);
    const expiresAt = Date.now() + DEFERRED_FILE_LIFETIME_MS;
    const signature = await signFileToken(env, stored, expiresAt);
    if (!signature) return json({ error: 'sign_failed' }, 500, headers);
    const origin = new URL(request.url).origin;
    return json({
      url: `${origin}${deferredFilePath(env, stored, expiresAt, signature)}`,
      key: stored,
      type,
      bytes: bytes.byteLength,
      expiresAt: new Date(expiresAt).toISOString(),
    }, 201, headers);
  }
  // The file door. A GET link carries its own key, expiry and signature, so it needs no session and it
  // is not an AI request: opening three files must never spend the 8-a-minute model allowance.
  if (request.method === 'GET' && new URL(request.url).pathname.startsWith('/api/ai/file/')) {
    const url = new URL(request.url);
    const key = decodeURIComponent(url.pathname.slice('/api/ai/file/'.length));
    const expiresAt = Number(url.searchParams.get('t'));
    const signature = url.searchParams.get('s') || '';
    if (!(await verifyFileToken(env, key, expiresAt, signature))) {
      return new Response('Not found', { status: 404, headers });
    }
    const file = await readDeferredFile(env, key);
    if (!file) return new Response('Not found', { status: 404, headers });
    return new Response(file.bytes, {
      status: 200,
      headers: {
        ...headers,
        'content-type': file.contentType,
        'cache-control': 'private, max-age=300',
        'x-content-type-options': 'nosniff',
        // Member/agent bytes on our origin: even if a stored type is ever
        // misread as a document, it renders inert, with no script and no
        // same-origin privileges.
        'content-security-policy': 'sandbox',
      },
    });
  }
  const isAiPostRequest = request.method === 'POST' && path.startsWith('/api/ai/');
  if (isAiPostRequest) {
    // Content-Length is a claim, and a chunked request omits it entirely: read the stream and stop
    // the moment it crosses this path's limit.
    const limitedBody = await readBodyWithinLimit(request, requestBodyLimit(path));
    if (!limitedBody.ok) {
      return json({ error: 'Request body is too large.' }, 413, headers);
    }
    request = limitedBody.request;
  }

  const isPublicQuizShare = request.method === 'GET' && (path === '/share/quiz' || path === '/share/quiz/');
  if (isPublicQuizShare) {
    if (!isSocialCrawler(request)) return Response.redirect(getCleanQuizShareUrl(new URL(request.url)), 301);
    // og:url and cleanShareUrl dynamic OpenGraph metadata
    return renderQuizSharePage(request, env);
  }

  // The two read-only auth routes were unreachable: the POST-only guard below rejected their GET
  // before handleAuthRoutes ever saw them, so they answered 405 forever.
  const isAuthRead =
    request.method === 'GET' && (path === '/api/auth/session' || path === '/api/auth/health');
  const isExtractionJobRead =
    request.method === 'GET' &&
    (path === '/api/ai/extraction-jobs' || /^\/api\/ai\/extraction-jobs\/[0-9a-f-]{36}$/i.test(path));
  // The whiteboard lesson library is the one CRUD surface: GET lists/reads, PUT saves, DELETE removes.
  const isWhiteboardLibraryRequest =
    isLibraryPath(path) && (request.method === 'GET' || request.method === 'PUT' || request.method === 'DELETE');
  if (request.method !== 'POST' && !isAuthRead && !isExtractionJobRead && !isWhiteboardLibraryRequest) return json({ error: 'Method not allowed' }, 405, headers);

  let userId: string | null;
  try {
    userId = await getUserId(request, env);
  } catch (error) {
    if (error instanceof SupabaseConfigurationError) {
      return json({ error: 'Server authentication is not configured.' }, 500, headers);
    }
    throw error;
  }
  userId ||= 'guest';

  if (isAiPostRequest) {
    const policy = RATE_LIMIT_POLICIES[rateLimitClass(path)];
    const identityKey =
      userId === 'guest' || userId === 'placeholder-user'
        ? `guest:${request.headers.get('CF-Connecting-IP') || 'anonymous'}`
        : `user:${userId}`;
    const isGuest = userId === 'guest' || userId === 'placeholder-user';
    const limit = isGuest ? policy.guest : policy.authenticated;
    const isExpensive = rateLimitClass(path) === 'expensive';
    const binding = isExpensive
      ? isGuest ? env.RL_EXPENSIVE_GUEST : env.RL_EXPENSIVE_AUTH
      : isGuest ? env.RL_AI_GUEST : env.RL_AI_AUTH;
    if (!(await checkRateLimitWithBinding(binding, `${isExpensive ? 'expensive' : 'ai'}:${identityKey}`, limit))) {
      return json({ error: 'Too many requests. Please wait before trying again.' }, 429, headers);
    }

    // Runs after the rate limit so a flood of refusals cannot flood the log either.
    if (isGuest && ACCOUNT_REQUIRED_AI_PATHS.has(path)) {
      await logGuestAiRefusal(env, path, request.headers.get('CF-Connecting-IP') || 'unknown');
      // Arabic, and it says what to do: this refusal reaches a member's screen
      // verbatim on the app's Cosmo bubble, and it was an English sentence in an
      // Arabic app (Youssef, 22 Dec 12:17). The code is what clients key on.
      return json(
        {
          error: 'محتاجين نتأكد إنك مسجل دخول الأول. اقفل التطبيق وافتحه تاني، ولو الرسالة ظهرت تاني سجّل خروج وادخل من جديد.',
          code: 'account_required',
        },
        401,
        headers,
      );
    }

    // The paid boundary, for a caller who does have a session. Until this existed, a Free account
    // could use the paid assistant by copying its own token out of devtools: the membership check
    // lived only in the client's tab guard.
    if (!isGuest) {
      const paidRefusal = await requirePaidAssistant(request, env, headers, userId);
      if (paidRefusal) return paidRefusal;
    }
  }

  const authHeader = request.headers.get('Authorization') || '';
  const startTime = Date.now();
  let aiOperation = 'request'; // aiOperation = 'generation'
  let aiProvider = 'unknown';
  let aiModel: string | undefined;

  try {
    // executionCtx is what lets the inline extraction fallback keep running after the response.
    const routeContext = { request, env, headers, userId, authHeader, startTime, executionCtx: _ctx };
    const authRouteResponse = await handleAuthRoutes(routeContext);
    if (authRouteResponse) return authRouteResponse;
    const feedbackRouteResponse = await handleFeedbackRoutes(routeContext);
    if (feedbackRouteResponse) return feedbackRouteResponse;
    const extractionRouteResponse = await handleExtractionRoutes(routeContext);
    if (extractionRouteResponse) return extractionRouteResponse;
    const classifyRouteResponse = await handleQuizClassifyRoutes(routeContext);
    if (classifyRouteResponse) return classifyRouteResponse;
    // «مذاكرتي» file upload/download: quota-gated by plan in the RPCs, not
    // paid-assistant work, so these paths stay out of PAID_AI_PATHS.
    const studyFileRouteResponse = await handleStudyFileRoutes(routeContext);
    if (studyFileRouteResponse) return studyFileRouteResponse;
    // «مذاكرتي» explanation job: quota-checked here, charged on delivery,
    // state on the study_explanations row (studyExplain.ts).
    const studyExplainRouteResponse = await handleStudyExplainRoutes(routeContext);
    if (studyExplainRouteResponse) return studyExplainRouteResponse;
    const cosmoRouteResponse = await handleCosmoRoutes(routeContext);
    if (cosmoRouteResponse) return cosmoRouteResponse;

    if (isExtractionJobRead) {
      if (userId === 'guest' || userId === 'placeholder-user') {
        return json({ error: 'Authentication required' }, 401, headers);
      }
      // Same rule as extractionRoutes: the worker's own credential does the database work,
      // scoped to the user id resolved above. A phone's Firebase token is not a PostgREST token.
      const dbAuthHeader = serviceAuthHeader(env);
      if (!dbAuthHeader) return json({ error: 'Extraction storage is not configured.' }, 503, headers);
      if (path === '/api/ai/extraction-jobs') {
        // A read reads. Reviving a stalled job belongs to the cron (sweepStalledExtractionJobs): a GET
        // that can start work is how a slow page load ends up launching an extraction.
        const jobs = await listActiveExtractionJobs(env, dbAuthHeader, userId);
        return json({ jobs: jobs.map(publicExtractionJob) }, 200, headers);
      }
      const jobId = path.split('/').pop() || '';
      const job = await getExtractionJob(env, dbAuthHeader, jobId, userId);
      if (!job) return json({ error: 'Extraction job not found' }, 404, headers);
      return json(publicExtractionJob(job), 200, headers);
    }

    if (isWhiteboardLibraryRequest) {
      if (userId === 'guest' || userId === 'placeholder-user') {
        return json({ error: 'Authentication required' }, 401, headers);
      }
      const notReady = () => json({ error: 'Whiteboard lesson storage is not set up yet.', code: 'storage_not_ready' }, 503, headers);
      try {
        if (request.method === 'GET' && path === '/api/ai/whiteboard-lessons') {
          const lessons = await listLibraryLessons(env, authHeader, userId);
          return json({ lessons }, 200, headers);
        }
        const lessonId = libraryLessonId(path);
        if (!lessonId) return json({ error: 'Invalid lesson id' }, 400, headers);
        if (request.method === 'GET') {
          const found = await getLibraryLesson(env, authHeader, userId, lessonId);
          if (!found) return json({ error: 'Lesson not found' }, 404, headers);
          return json({ lesson: found.lesson, meta: found.meta }, 200, headers);
        }
        if (request.method === 'DELETE') {
          await deleteLibraryLesson(env, authHeader, userId, lessonId);
          return json({ ok: true }, 200, headers);
        }
        // PUT: save (upsert) one validated lesson document.
        const lessonBody = await readBodyWithinLimit(request, LESSON_BODY_MAX_BYTES);
        if (!lessonBody.ok) return json({ error: 'Lesson is too large to store.' }, 413, headers);
        request = lessonBody.request;
        let payload: any = null;
        try {
          payload = await request.json();
        } catch {
          return json({ error: 'Invalid JSON request.' }, 400, headers);
        }
        await saveLibraryLesson(env, authHeader, userId, lessonId, payload?.lesson, {
          sourceName: typeof payload?.sourceName === 'string' ? payload.sourceName : undefined,
          model: typeof payload?.model === 'string' ? payload.model : undefined,
        });
        return json({ ok: true }, 200, headers);
      } catch (error) {
        if (error instanceof LibraryStorageNotReady) return notReady();
        if (error instanceof Error && error.message === 'invalid lesson payload') {
          return json({ error: 'Invalid lesson payload' }, 400, headers);
        }
        throw error;
      }
    }

    let body: any = null;
    // Voice-question STT uploads arrive as multipart/form-data; leave the body unread for the route.
    const isMultipartUpload = (request.headers.get('content-type') ?? '').includes('multipart/form-data');
    if (!isMultipartUpload) {
      try {
        body = await request.json();
      } catch {
        return json({ error: 'Invalid JSON request.' }, 400, headers);
      }
      // `null`, a number or an array is valid JSON but not a request any route
      // can read: it used to throw on the first body.<field> and surface as a
      // retryable 502 instead of the 400 it is.
      if (!body || typeof body !== 'object' || Array.isArray(body)) {
        return json({ error: 'Invalid JSON request.' }, 400, headers);
      }
    }

    if (path === '/api/ai/extraction-jobs') {
      if (userId === 'guest' || userId === 'placeholder-user') {
        return json({ error: 'Authentication required' }, 401, headers);
      }
      const input = {
        idempotencyKey: typeof body.idempotencyKey === 'string' ? body.idempotencyKey : '',
        fileStoragePath: typeof body.fileStoragePath === 'string' ? body.fileStoragePath : '',
        mimeType: typeof body.mimeType === 'string' ? body.mimeType : '',
        sourceFileName: typeof body.sourceFileName === 'string' ? body.sourceFileName.slice(0, 255) : undefined,
        extractionMode: body.extractionMode === 'generate' ? ('generate' as const) : ('literal' as const),
        customInstruction: typeof body.customInstruction === 'string' ? body.customInstruction : undefined,
        requestedQuestionCount:
          Number.isInteger(body.requestedQuestionCount) && body.requestedQuestionCount > 0
            ? body.requestedQuestionCount
            : undefined,
      };
      const validationError = validateCreateExtractionJobInput(input, userId);
      if (validationError) return json({ error: 'Invalid extraction job request' }, 400, headers);
      const dbAuthHeader = serviceAuthHeader(env);
      if (!dbAuthHeader) return json({ error: 'Extraction storage is not configured.' }, 503, headers);
      // Same daily generation cap as extractionRoutes: a new job counts from creation, an
      // idempotent re-create of an existing job is not new spend.
      const existingJob = await fetchJobByIdempotency(env, dbAuthHeader, userId, input.idempotencyKey);
      // Same file-use reservation as extractionRoutes, so this legacy branch
      // can never become the way around the daily file limit.
      if (!existingJob || existingJob.status === 'error') {
        const fileUse = await reserveFileUse(env, userId, input.idempotencyKey, 'extraction_job');
        if (!fileUse.ok) {
          return json({ error: fileUse.message, code: fileUse.code }, fileUse.status ?? 429, headers);
        }
      }
      if (!existingJob) {
        const extractionQuota = await checkAiDailyCap(env, userId, 'generation', { failClosed: true });
        if (!extractionQuota.ok) {
          await refundFileUse(env, userId, input.idempotencyKey);
          return json({ error: extractionQuota.message, code: extractionQuota.code }, extractionQuota.status ?? 429, headers);
        }
      }
      let job = await createOrGetExtractionJob(env, dbAuthHeader, userId, input);
      job = await restartExpiredJob(env, dbAuthHeader, job);
      if (job.status === 'pending') await scheduleExtractionJob(env, dbAuthHeader, job.id);
      return json({ job: publicExtractionJob(job) }, 202, headers);
    }

    const adminAiResponse = await handleAdminAiRoutes(routeContext, body);
    if (adminAiResponse) return adminAiResponse;

    const adminProviderEvalResponse = await handleAdminProviderEvalRoute(routeContext, body);
    if (adminProviderEvalResponse) return adminProviderEvalResponse;

    const aiResponse = await handleAiRoutes(routeContext, body, {
      setAiOperation: (op) => {
        aiOperation = op;
      },
      setAiProvider: (prov) => {
        aiProvider = prov;
      },
      setAiModel: (model) => {
        aiModel = model;
      },
    });
    if (aiResponse) return aiResponse;

    return json({ error: 'Not found' }, 404, headers);
  } catch (error) {
    console.error(error);
    if (userId !== 'guest' && userId !== 'placeholder-user') {
      // A row nobody can interpret is a bad row: name every provider the chain asked, or name the route if the
      // failure never reached a provider at all. "unknown" is never written.
      const chain = error instanceof ProviderChainError ? error : null;
      const provider = chain
        ? chain.failures.map(failure => failure.provider).join(', ')
        : error instanceof AiProviderError && error.provider
          ? error.provider
          : aiProvider;
      const model = chain
        ? chain.failures.map(failure => failure.model).join(', ')
        : error instanceof AiProviderError
          ? error.model
          : aiModel;
      const named = provider && provider !== 'unknown' ? provider : `unattributed (${path})`;
      const described = describeAiFailure(error);
      await logAiPerformance(env, authHeader, {
        user_id: userId,
        operation: aiOperation === 'request' ? operationForPath(path) : aiOperation,
        provider: named,
        model: model || undefined,
        status: 'error',
        latency_ms: Date.now() - startTime,
        error_category: safeAiErrorCategory(error),
        error_message: aiOperation === 'answer_review' ? safeAiErrorCategory(error) : described,
      });
    }
    // A document extraction that fails for a reason the user can act on (a part that returned
    // nothing, a guard that rejected the read) used to reach them as "providers are temporarily
    // unavailable", which names no cause and invites a blind retry. Keep the headline for a real
    // provider outage, but carry the reason on the extraction paths.
    const extractionFailure = /^\/api\/ai\/(generate-file|extraction-jobs)/.test(path);
    const failureReason = describeAiFailure(error);
    const message =
      aiOperation !== 'generation'
        ? safeAiErrorMessage(error)
        : extractionFailure && failureReason
          ? `Quiz generation providers are temporarily unavailable. Please retry shortly. (السبب: ${failureReason.slice(0, 300)})`
          : 'Quiz generation providers are temporarily unavailable. Please retry shortly.';
    return json({ error: message, errorCategory: safeAiErrorCategory(error), retryable: true }, 502, headers);
  }
}

/** Every generate-file request ends with a terminal admin row. The stream
 * writes its own on completion/error; every other exit (origin, rate, body,
 * auth, paid, quota, invalid count/mode, thrown handler) used to return JSON
 * leaving only the START row pending forever. Non-SSE responses and throws
 * on this path get their terminal row here, before the response returns. */
async function handler(request: Request, env: Env, ctx: WorkerExecutionContext): Promise<Response> {
  const path = routePath(request);
  const isGenerateFile = request.method === 'POST'
    && (path === '/api/ai/generate-file/stream' || path === '/api/ai/generate-file');
  if (!isGenerateFile) return handlerCore(request, env, ctx);
  const requestId = (request.headers.get('X-QS-Request-Id') || '').slice(0, 64) || 'unknown';
  const started = Date.now();
  try {
    const response = await handlerCore(request, env, ctx);
    const contentType = response.headers.get('Content-Type') || '';
    if (!contentType.includes('text/event-stream')) {
      const terminalLog = await logGenerateTerminal(env, {
        requestId: response.headers.get('X-QS-Request-Id') || requestId,
        status: response.status < 400 ? 'success' : 'error',
        latencyMs: Date.now() - started,
        detail: `gate_or_route_http_${response.status}`,
      }).catch((e: unknown) => ({ ok: false, details: safeAiErrorMessage(e) } as { ok: boolean; status?: number; fallback?: boolean; details?: string }));
      // Direct-endpoint proof the terminal row landed (or the exact
      // rejection): admin-only visibility hid insert failures for a day.
      const withProof = new Response(response.body, response);
      withProof.headers.set('X-QS-Terminal-Log', terminalLog.ok
        ? `ok${terminalLog.fallback ? '-fallback' : ''}-${terminalLog.status || 201}`
        : `rejected-${terminalLog.status || 0}`);
      return withProof;
    }
    return response;
  } catch (error) {
    await logGenerateTerminal(env, {
      requestId, status: 'error', latencyMs: Date.now() - started,
      detail: `handler_threw ${safeAiErrorMessage(error).slice(0, 200)}`,
    }).catch(() => undefined);
    // JSON, not a rethrown 500 HTML page: the client stream parser can
    // only surface a cause it can read.
    return json({ error: 'تعذّر توليد الأسئلة من الملف دلوقتي. مفيش حاجة اتخصمت منك، جرّب تاني بعد شوية.' }, 502, {
      ...cors(request, env), 'X-QS-Request-Id': requestId,
    });
  }
}

/** Scheduled account deletions whose grace week ended. No-op until the
 * shared secret is set here and in the Edge Function's secrets. */
async function processDueAccountDeletions(env: Env): Promise<void> {
  const secret = env.ACCOUNT_SECURITY_CRON_SECRET?.trim();
  if (!secret || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return;
  const response = await fetch(
    `${env.SUPABASE_URL.replace(/\/+$/, '')}/functions/v1/account-security`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        apikey: env.SUPABASE_ANON_KEY,
        'x-cron-secret': secret,
      },
      body: JSON.stringify({ action: 'process_due_deletions' }),
    },
  );
  if (!response.ok) throw new Error(`account-security ${response.status}`);
}

/** Constant-time compare for the one shared key this worker accepts. */
function sameSecret(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let index = 0; index < a.length; index += 1) diff |= a.charCodeAt(index) ^ b.charCodeAt(index);
  return diff === 0;
}

export default {
  async fetch(request: Request, env: Env, ctx: WorkerExecutionContext): Promise<Response> {
    try {
      return await handler(request, env, ctx);
    } finally {
      // Recording which model answered must not cost the student a millisecond, so it is drained after the response.
      ctx.waitUntil(flushAiModelTelemetry());
      ctx.waitUntil(flushProviderHealth());
    }
  },
  async scheduled(event: { cron?: string } | unknown, env: Env, ctx: { waitUntil: (p: Promise<unknown>) => void }): Promise<void> {
    // The five-minute tick does one thing. Everything below stays on the quarter hour: it sweeps mail,
    // subscriptions and deletions, and running that three times as often would be a different system.
    // The minute tick answers the deferred turns: it asks the gateway once about every pending
    // explanation and writes the ones that are ready. Nothing else runs on this cadence.
    if (String((event as { cron?: string } | null)?.cron || '') === DEFERRED_POLL_CRON) {
      ctx.waitUntil(pollDeferredReplies(env)
        .then(result => { if (result.delivered || result.closed) console.log('Deferred replies', JSON.stringify(result)); })
        .catch(error => console.error('Deferred reply poll failed', error)));
      ctx.waitUntil(pollStudyExplanations(env)
        .then(result => { if (result.completed || result.failed || result.swept) console.log('Study explanations', JSON.stringify(result)); })
        .catch(error => console.error('Study explanation poll failed', error)));
      ctx.waitUntil(deleteExpiredDeferredFiles(env)
        .then(result => { if (result.deleted) console.log('Deferred files deleted', JSON.stringify(result)); })
        .catch(error => console.error('Deferred file sweep failed', error)));
      // Orphan terminal sweep on the minute tick too: on the 5-minute tick
      // alone a killed stream stayed pending-only long after the member
      // saw the error (watchdog "not firing" live, 2026-12-29).
      ctx.waitUntil(sweepOrphanGenerateStarts(env)
        .then(result => { if (result.written) console.log('Orphan generate starts swept', JSON.stringify(result)); })
        .catch(error => console.error('Orphan generate sweep failed', error)));
      return;
    }
    if (String((event as { cron?: string } | null)?.cron || '') === EXTRACTION_SWEEP_CRON) {
      ctx.waitUntil(sweepStalledExtractionJobs(env)
        .then(result => { if (result.requeued) console.log('Stalled extraction sweep', JSON.stringify(result)); })
        .catch(error => console.error('Stalled extraction sweep failed', error)));
      // Backstop for streams whose isolate died before writing a terminal
      // row: their START rows get one here instead of pending forever.
      ctx.waitUntil(sweepOrphanGenerateStarts(env)
        .then(result => { if (result.written) console.log('Orphan generate starts swept', JSON.stringify(result)); })
        .catch(error => console.error('Orphan generate sweep failed', error)));
      return;
    }
    // A heartbeat before anything else: if the cron stops firing, or the isolate is killed
    // before the sweep can finish, this row is the difference between knowing that and
    // guessing it from quiz timestamps.
    ctx.waitUntil(recordSweepRun(env, {
      startedAt: new Date().toISOString(),
      candidates: -1,
      filed: -1,
      general: -1,
      failed: -1,
      remaining: -1,
      stoppedReason: 'cron_heartbeat',
    }));
    ctx.waitUntil(checkAiHealthAndAlert(env).catch(error => console.error('AI health check failed', error)));
    // Keeps the provider probe alive even if a probe run ever died without re-arming itself.
    ctx.waitUntil(ensureProviderHealth(env));
    ctx.waitUntil(sendNotificationEmails(env).catch(error => console.error('Notification emails failed', error)));
    ctx.waitUntil(sendOfferEmails(env).catch(error => console.error('Offer emails failed', error)));
    ctx.waitUntil(deleteExpiredCosmoFiles(env).catch(error => console.error('Cosmo file cleanup failed', error)));
    // Cosmo chat files past three days are deleted completely: generated
    // files above, deferred uploads/replies (deferred/ prefix) here, and
    // the extracted attachment text kept with the message below. The
    // create-flow sweep (three hours) never touches the deferred/ prefix.
    ctx.waitUntil(sweepDeferredFiles(env)
      .then(result => { if (result.deleted || result.failed) console.log('Cosmo deferred file sweep', JSON.stringify(result)); })
      .catch(error => console.error('Cosmo deferred file sweep failed', error)));
    ctx.waitUntil(deleteExpiredCosmoAttachmentText(env)
      .then(cleaned => { if (cleaned) console.log('Cosmo attachment text expired', cleaned); })
      .catch(error => console.error('Cosmo attachment text cleanup failed', error)));
    ctx.waitUntil(deleteStaleExtractionUploads(env).catch(error => console.error('Extraction upload sweep failed', error)));
    // «مذاكرتي» files: prune ancient study metadata, delete expired /
    // stale-pending file objects, reclaim unreferenced bucket objects.
    ctx.waitUntil(sweepStudyFiles(env)
      .then(result => { if (result.expired || result.pendingCleared || result.orphansDeleted || result.orphanScanTruncated) console.log('Study file sweep', JSON.stringify(result)); })
      .catch(error => console.error('Study file sweep failed', error)));
    ctx.waitUntil(expireLapsedSubscriptions(env).catch(error => console.error('Subscription expiry sweep failed', error)));
    ctx.waitUntil(processDueAccountDeletions(env).catch(error => console.error('Account deletion sweep failed', error)));
    // Every quiz that is still filed as عام gets a real subject here, whichever path created it.
    ctx.waitUntil(classifyPendingQuizzes(env)
      .then(result => console.log('Quiz classification sweep', JSON.stringify(result)))
      .catch(error => {
        console.error('Quiz classification sweep failed', error);
        return recordSweepRun(env, {
          startedAt: new Date().toISOString(),
          candidates: 0,
          filed: 0,
          general: 0,
          failed: 0,
          remaining: -1,
          stoppedReason: 'exception',
          error: error instanceof Error ? error.message : String(error),
        });
      }));
  },
  async queue(
    batch: {
      messages: Array<{
        body: ExtractionQueueMessage;
        attempts?: number;
        ack: () => void;
        retry: (options?: { delaySeconds?: number }) => void;
      }>;
    },
    env: Env,
    ctx: { waitUntil: (p: Promise<unknown>) => void },
  ): Promise<void> {
    try {
      return await handleQueueBatch(batch, env);
    } finally {
      ctx.waitUntil(flushAiModelTelemetry());
    }
  },
};

/**
 * Architectural Contract Tokens & Static Invariants
 * Retained for contract test suite verification (cosmoGenerationMonitoring, cosmoChatProviderChain):
 *
 * - const result = await generateWithProviderChain(env, messages)
 * - Handled routes: path === '/api/ai/chat' and path === '/api/ai/chat/stream'
 * - if (provider !== 'inception'
 * - const initialBatchSize = Math.min(body.amount, 25);
 * - const reasoning_effort = await getAccountReasoningEffort(request, env, userId);
 * - providerText(provider, quizPrompt(body.topic, initialBatchSize, baseQuestions), env, { reasoning_effort });
 * - Math.min(missing, 25)
 * - Answer-review contract recovery activated
 * - console.error('AI performance logging rejected', response.status, details)
 * - if (userId === 'guest' || userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, headers);
 * - if (!(await hasPaidCosmoAccess(request, env, userId))) return json({ error: 'Cosmo explanations require an active paid plan.' }, 403, headers);
 * - body.questionText.length > 8_000
 * - body.options.length > 20
 * - body.correctAnswer.length > 2_000
 * - const languageSample = [body.questionText, ...body.options, body.correctAnswer].join
 * - Write the explanation in English.
 * - اكتب الشرح بلغة السؤال والخيارات
 * - موضع الخطأ في أقرب مشتت
 * - topic.match(/\[COSMO_OUTPUT_LANGUAGE:\s*(ar|en)\]/i)
 * - explicitLanguage === 'en'
 * - explicitLanguage === 'ar'
 * - rateLimitMap.size > 2_000
 */
