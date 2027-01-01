import { fetchWithAuth } from '../lib/authFetch';
import { getApiUrl } from '../lib/origin';
import { GeneratedQuiz } from '../types';
import { supabase } from '../lib/supabaseClient';
import { APP_BUILD_ID } from '../lib/buildVersion';
import { getCurrentFileUseKey } from '../lib/fileUseKey';

export type AiProvider = 'inception' | 'xkiro';

interface WorkerError {
  error?: string;
}

// A 40-question JSON response may legitimately need more than a minute when
// The Worker uses the configured two-provider routing. Keep the client alive long
// enough for the Worker to finish instead of surfacing a false cancellation.
// The gateway wait alone is 240s in personal-Muse mode; a shorter client
// deadline aborted live turns and the fallback re-asked the same question
// as a second job. The client now outlives the server wait.
const AI_REQUEST_TIMEOUT_MS = 270_000;
// How long the stream may go without a single byte before the connection is treated as dead. The route
// sends a keepalive every 10s while a provider is thinking, so only a real dead connection reaches this.
const AI_STREAM_TIMEOUT_MS = 60_000;
const AI_STREAM_FALLBACK_TIMEOUT_MS = 270_000;
// A file turn runs the provider chain once per tool round, so a working answer can legitimately take
// minutes. This is the backstop that stops a stream which keeps dribbling bytes forever, not the
// deadline that catches a failure: that one is the idle window above.
const AI_STREAM_TOTAL_CAP_MS = 600_000;

async function workerRequest<T>(path: string, body: unknown, timeoutMs = AI_REQUEST_TIMEOUT_MS): Promise<T> {
  const controller = new AbortController();
  const timeoutId = globalThis.setTimeout(() => controller.abort(), timeoutMs);
  try {
    const fileUseKey = getCurrentFileUseKey();
    const response = await fetchWithAuth(getApiUrl(path), {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        // Sub-steps of one file run (transcription composes) present the
        // run key so the server counts the run once, not once per page.
        ...(fileUseKey ? { 'X-QS-File-Use-Key': fileUseKey } : {}),
      },
      body: JSON.stringify(body),
      signal: controller.signal,
    });

    if (response.ok) {
      return response.json() as Promise<T>;
    }
    const payload = await response.json().catch(() => ({})) as WorkerError;
    // A member never sees the raw English body-limit refusal: name the real limit in Arabic.
    const message = response.status === 413
      ? 'الملف أو محتواه أكبر من الحد المسموح للمعالجة مرة واحدة. جرّب ملف أصغر أو قسّمه (الحد الأقصى 50 صفحة في الملف الواحد).'
      : payload.error || `AI service failed (${response.status}).`;
    const error = new Error(message);
    (error as Error & { status?: number }).status = response.status;
    throw error;
  } catch (err: any) {
    // The status alone does not say who refused: our own expensive-call guard, the daily quota, or the
    // provider behind the route all arrive as a 429. The message and code are what tell them apart, and
    // JSON.stringify of an Error drops both, so they are logged as fields.
    console.error("AI Worker request failed:", {
      status: err?.status,
      code: err?.code,
      message: err?.message,
    });

    if (err?.name === 'AbortError') throw new Error('الطلب أخد وقت أطول من المسموح. جرّب تاني.');
    if (err instanceof TypeError) throw new Error('تعذّر الوصول لخدمة الذكاء الاصطناعي. راجع الاتصال وجرّب تاني.');

    // Re-throw the original error message from the worker (payload.error) if available
    if (err?.message && !err.message.includes("Unable to reach")) {
      throw err;
    }
    
    // لا تستخدم أي مزود AI من المتصفح إطلاقًا
    throw new Error(
      "Unable to reach the AI Worker. Please check VITE_AI_WORKER_URL, Cloudflare deployment, or CORS configuration."
    );
  } finally {
    globalThis.clearTimeout(timeoutId);
  }
}

/**
 * Ask the worker to file a freshly created quiz under a subject. Best effort by
 * design: the worker's scheduled sweep classifies anything this misses, so a
 * failure here is never shown to the creator.
 */
export async function requestQuizClassification(quizId: string): Promise<void> {
  try {
    await fetchWithAuth(getApiUrl('/api/ai/classify-quiz'), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ quizId }),
    });
  } catch {
    /* the sweep is the guarantee */
  }
}

export type LessonTtsResult =
  | { ok: true; audio: ArrayBuffer }
  | { ok: false; status: number };

/** Fetch a teacher clip (WAV) from the Worker; non-200 means the player should use the browser voice. */
export async function requestLessonTts(text: string, voice: 'boy' | 'girl', speed: number, provider: 'munsit' | 'speechify' = 'munsit'): Promise<LessonTtsResult> {
  try {
    const response = await fetchWithAuth(getApiUrl('/api/ai/lesson-tts'), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ text, voice, speed, provider }),
    });
    if (response.ok) return { ok: true, audio: await response.arrayBuffer() };
    return { ok: false, status: response.status };
  } catch {
    return { ok: false, status: 0 };
  }
}

async function workerGet<T>(path: string): Promise<T> {
  try {
    const response = await fetchWithAuth(getApiUrl(path), { method: 'GET' });
    if (response.ok) return response.json() as Promise<T>;
    const payload = await response.json().catch(() => ({})) as WorkerError;
    const error = new Error(payload.error || `AI service failed (${response.status}).`);
    (error as Error & { status?: number }).status = response.status;
    throw error;
  } catch (err: any) {
    if (err?.message && !err.message.includes('Unable to reach')) throw err;
    throw new Error('Unable to reach the AI Worker. Please check your connection and try again.');
  }
}

export type ExtractionJobStatus = 'pending' | 'processing' | 'paused' | 'complete' | 'error' | 'cancelled';
export type ExtractionJobControl = 'pause' | 'resume' | 'cancel' | 'retry-failed';

export interface ExtractionJob {
  id: string;
  status: ExtractionJobStatus;
  progressPercentage: number;
  processedChunks: number;
  totalChunks: number | null;
  progressMessage: string | null;
  quiz: GeneratedQuiz | null;
  errorMessage: string | null;
  /** What the worker wants the member to know about how the file was read. */
  warnings?: string[];
  sourceFileName?: string | null;
  extractionMode?: 'literal' | 'generate';
  requestedQuestionCount?: number | null;
  extractedQuestions?: number;
  completedQuestions?: number;
  reviewRequiredQuestions?: number;
  estimatedSecondsRemaining?: number | null;
  createdAt: string;
  updatedAt: string;
}

export interface CreateExtractionJobOptions {
  file: File;
  sourceFileName?: string;
  extractionMode: 'literal' | 'generate';
  customInstruction?: string;
  requestedQuestionCount: number;
  idempotencyKey?: string;
}

const EXTRACTION_UPLOAD_BUCKET = 'quiz-extraction-uploads';
const EXTRACTION_JOB_STORAGE_KEY = 'quizspace.pending-extraction-job';
const EXTRACTION_IDEMPOTENCY_STORAGE_PREFIX = 'quizspace.extraction-job.';
const MAX_EXTRACTION_FILE_BYTES = 12 * 1024 * 1024;

function safeFileName(fileName: string): string {
  const normalized = fileName.replace(/[^a-zA-Z0-9._-]+/g, '-').replace(/^-+|-+$/g, '');
  return (normalized || 'source-document').slice(0, 120);
}

function createIdempotencyKey(): string {
  return crypto.randomUUID().replace(/-/g, '');
}

export function rememberPendingExtractionJob(job: ExtractionJob): void {
  if (typeof window === 'undefined') return;
  if (job.status === 'complete' || job.status === 'cancelled' || job.status === 'error') {
    window.localStorage.removeItem(EXTRACTION_JOB_STORAGE_KEY);
    return;
  }
  window.localStorage.setItem(EXTRACTION_JOB_STORAGE_KEY, JSON.stringify({ id: job.id, updatedAt: job.updatedAt, buildId: APP_BUILD_ID }));
}

export function getRememberedExtractionJobId(): string | null {
  if (typeof window === 'undefined') return null;
  try {
    const value = JSON.parse(window.localStorage.getItem(EXTRACTION_JOB_STORAGE_KEY) || 'null');
    if (typeof value?.id !== 'string') return null;
    // Jobs created by an older deployment may contain unguarded questions. Never resume them
    // after a deploy; the file can be scanned again through the current pipeline instead.
    if (value?.buildId !== APP_BUILD_ID) {
      try {
        window.localStorage.removeItem(EXTRACTION_JOB_STORAGE_KEY);
      } catch {
        /* unavailable storage cannot resume a job on a future page either */
      }
      return null;
    }
    return value.id;
  } catch {
    return null;
  }
}

export function clearRememberedExtractionJobId(jobId?: string): void {
  if (typeof window === 'undefined') return;
  if (!jobId) {
    window.localStorage.removeItem(EXTRACTION_JOB_STORAGE_KEY);
    return;
  }
  const current = getRememberedExtractionJobId();
  if (current === jobId) {
    window.localStorage.removeItem(EXTRACTION_JOB_STORAGE_KEY);
  }
}

function getCachedExtractionJobId(idempotencyKey?: string): string | null {
  if (!idempotencyKey || typeof window === 'undefined') return null;
  return window.localStorage.getItem(`${EXTRACTION_IDEMPOTENCY_STORAGE_PREFIX}${idempotencyKey}`);
}

function cacheExtractionJobId(idempotencyKey: string, jobId: string): void {
  if (typeof window === 'undefined') return;
  window.localStorage.setItem(`${EXTRACTION_IDEMPOTENCY_STORAGE_PREFIX}${idempotencyKey}`, jobId);
}

// Best-effort notice to the processing banner, so it can poll while a job is running and stay quiet
// the rest of the time instead of asking the worker every 15 seconds all day. It must never be able to
// fail a job that the worker has already created, and not every environment that defines `window` can
// dispatch events, so every step is guarded.
function announceExtractionJobCreated(jobId: string): void {
  if (typeof window === 'undefined' || typeof window.dispatchEvent !== 'function') return;
  if (typeof CustomEvent !== 'function') return;
  try {
    window.dispatchEvent(new CustomEvent('quizspace:extraction-job-created', { detail: { jobId } }));
  } catch {
    // A listener that throws must not turn a created job into a failed one.
  }
}

export async function createExtractionJob(options: CreateExtractionJobOptions): Promise<ExtractionJob> {
  if (!options.file || options.file.size <= 0 || options.file.size > MAX_EXTRACTION_FILE_BYTES) {
    throw new Error('حجم الملف يجب أن يكون أقل من 12 ميجابايت.');
  }
  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  const user = sessionData.session?.user;
  if (sessionError || !user) throw new Error('سجّل الدخول أولاً لرفع الملف ومعالجته بأمان.');

  // The run key doubles as the job's idempotency key: the server reserves
  // the file use under it, so fallback sub-steps of the same run are not a
  // second count.
  const idempotencyKey = options.idempotencyKey || getCurrentFileUseKey() || createIdempotencyKey();
  const cachedJobId = getCachedExtractionJobId(idempotencyKey);
  if (cachedJobId) {
    try {
      const cachedJob = await getExtractionJob(cachedJobId);
      if (cachedJob.status !== 'error') return cachedJob;
    } catch {
      // The server remains the authority for idempotency. Continue with a fresh
      // upload only when an earlier local cache record is no longer reachable.
    }
  }

  const extension = options.file.name.split('.').pop()?.toLowerCase();
  const inferredMimeType = extension === 'docx'
    ? 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
    : extension === 'doc'
      ? 'application/msword'
      : extension === 'pdf'
        ? 'application/pdf'
        : extension === 'txt'
          ? 'text/plain'
          : extension === 'md'
            ? 'text/markdown'
            : options.file.type;
  const mimeType = inferredMimeType || 'application/pdf';
  const storagePath = `${user.id}/${crypto.randomUUID()}/${safeFileName(options.file.name)}`;
  const { error: uploadError } = await supabase.storage
    .from(EXTRACTION_UPLOAD_BUCKET)
    .upload(storagePath, options.file, { contentType: mimeType, upsert: false });
  if (uploadError) throw new Error('تعذر رفع الملف الخاص. أعد المحاولة بعد التأكد من الاتصال.');

  try {
    const response = await workerRequest<{ job: ExtractionJob }>('/api/ai/extraction-jobs', {
      idempotencyKey,
      fileStoragePath: storagePath,
      mimeType,
      sourceFileName: (options.sourceFileName || options.file.name || '').trim().slice(0, 255) || undefined,
      extractionMode: options.extractionMode,
      customInstruction: options.customInstruction,
      // Zero is the UI sentinel for "automatic". Omitting the field keeps the
      // database's positive-count constraint intact and lets literal extraction
      // recover every source question.
      requestedQuestionCount: options.requestedQuestionCount > 0 ? options.requestedQuestionCount : undefined,
    });
    rememberPendingExtractionJob(response.job);
    cacheExtractionJobId(idempotencyKey, response.job.id);
    announceExtractionJobCreated(response.job.id);
    return response.job;
  } catch (error) {
    await supabase.storage.from(EXTRACTION_UPLOAD_BUCKET).remove([storagePath]);
    throw error;
  }
}

export async function getExtractionJob(jobId: string): Promise<ExtractionJob> {
  const job = await workerGet<ExtractionJob>(`/api/ai/extraction-jobs/${encodeURIComponent(jobId)}`);
  rememberPendingExtractionJob(job);
  return job;
}

export async function listActiveExtractionJobs(): Promise<ExtractionJob[]> {
  const response = await workerGet<{ jobs: ExtractionJob[] }>('/api/ai/extraction-jobs');
  response.jobs.forEach(rememberPendingExtractionJob);
  return response.jobs;
}

export async function controlExtractionJob(jobId: string, control: ExtractionJobControl): Promise<ExtractionJob> {
  const job = await workerRequest<ExtractionJob>(`/api/ai/extraction-jobs/${encodeURIComponent(jobId)}/${control}`, {});
  rememberPendingExtractionJob(job);
  return job;
}

/**
 * How long to wait for one transcription extraction.
 *
 * A flat 150 seconds was the whole cliff for a long scan: the reading runs page by page at roughly a
 * minute a page, so an 11-page paper was aborted mid-flight with nothing stored and the person saw a
 * connection error. The ceiling now follows the page count instead of pretending every file is small.
 * This is a stopgap, not the fix: the real one is to run a long file as the parts job it already
 * supports, so no single request has to stay open for ten minutes.
 */
/** Read a millisecond budget from the build environment, with a usable default. */
function timeoutFromEnv(name: string, fallback: number): number {
  const raw = Number((import.meta as any)?.env?.[name]);
  return Number.isFinite(raw) && raw > 0 ? raw : fallback;
}

// A page takes about ten seconds of model time, and a retry or a slow provider can take a good deal
// more. Three minutes a page, with a floor of four minutes so a single-page request - a scan page, or
// a one-page document - still has room for one retry instead of inheriting a flat cliff.
export const EXTRACTION_TIMEOUT_PER_PAGE_MS = timeoutFromEnv('VITE_EXTRACTION_TIMEOUT_PER_PAGE_MS', 180_000);
export const EXTRACTION_TIMEOUT_FLOOR_MS = timeoutFromEnv('VITE_EXTRACTION_TIMEOUT_FLOOR_MS', 240_000);
export const EXTRACTION_TIMEOUT_MAX_MS = timeoutFromEnv('VITE_EXTRACTION_TIMEOUT_MAX_MS', 900_000);

export function extractionTimeoutForPages(pageCount: number): number {
  const pages = Number.isFinite(pageCount) && pageCount > 0 ? Math.floor(pageCount) : 1;
  return Math.min(EXTRACTION_TIMEOUT_MAX_MS, Math.max(EXTRACTION_TIMEOUT_FLOOR_MS, pages * EXTRACTION_TIMEOUT_PER_PAGE_MS));
}

export async function generateQuizFromTranscription(options: {
  transcription: string;
  pageCount: number;
  customInstruction?: string;
  /** Lines of the file's own text layer with their font weight; the route reads answers from them. */
  lines?: Array<{ text: string; bold: boolean; red?: boolean }>;
  extractionMode?: 'literal' | 'generate';
  requestedQuestionCount?: number;
  sourceFileName?: string;
}): Promise<GeneratedQuiz> {
  return workerRequest<GeneratedQuiz>('/api/ai/generate-from-transcription', options, extractionTimeoutForPages(options.pageCount));
}

export interface QuizTitleResult {
  title: string;
  fromModel: boolean;
  skipped?: boolean;
}

/**
 * One small call, made after the questions are already in the editor, and only when the title the
 * run produced is generic. The server decides whether a call is needed and never writes anything.
 */
export async function requestQuizTitle(title: string, summaries: string[]): Promise<QuizTitleResult> {
  return workerRequest<QuizTitleResult>('/api/ai/quiz-title', { title, summaries }, 30_000);
}

export async function generateQuizWithProvider(
  provider: AiProvider,
  topic: string,
  amount: number,
  alreadyGeneratedQuestions: string[] = [],
  automatic = false,
): Promise<GeneratedQuiz> {
  try {
    return await workerRequest<GeneratedQuiz>('/api/ai/generate', {
      // Legacy UI labels are kept at the call sites; this Worker route exposes
      // its Mercury 3-first provider chain under the `inception` identifier.
      provider: 'inception',
      topic,
      amount,
      alreadyGeneratedQuestions,
      automatic,
    });
  } catch (err) {
    throw err;
  }
}

export interface EssayGradeResult {
  correct: boolean;
  confidence: number;
  reason: string;
  provider: string;
}

export async function gradeEssayWithAI(quizId: string, question: string, modelAnswer: string, studentAnswer: string): Promise<EssayGradeResult> {
  const retryDelays = [1_000, 2_500];
  let lastError: unknown;
  for (let attempt = 0; attempt <= retryDelays.length; attempt += 1) {
    try {
      return await workerRequest<EssayGradeResult>('/api/ai/grade-essay', { quizId, question, modelAnswer, studentAnswer }, 35_000);
    } catch (error) {
      lastError = error;
      const status = Number((error as { status?: number } | null)?.status || 0);
      const retryable = status === 0 || [408, 429, 502, 503, 504].includes(status);
      if (!retryable || attempt === retryDelays.length) throw error;
      await new Promise<void>(resolve => globalThis.setTimeout(resolve, retryDelays[attempt]));
    }
  }
  throw lastError instanceof Error ? lastError : new Error('Essay grading could not be completed.');
}

export async function explainWithAI(
  questionText: string,
  options: string[],
  correctAnswer: string,
): Promise<{ explanation: string }> {
  try {
    return await workerRequest<{ explanation: string }>('/api/ai/explain', {
      questionText,
      options,
      correctAnswer,
    });
  } catch (err) {
    throw err;
  }
}

export async function generateQuizFromFile(
  fileBase64: string,
  mimeType: string,
  amount: number,
  customInstruction?: string,
  extractionMode?: 'literal' | 'generate',
): Promise<GeneratedQuiz> {
  // Unified 2026-12-29: no legacy non-stream route. Generate mode goes
  // file -> agent over the direct SSE stream, same as the create page.
  return generateQuizFromFileStreaming(fileBase64, mimeType, customInstruction, undefined, extractionMode ?? 'generate', amount);
}

export interface FileQuizGenerationResult {
  quiz: GeneratedQuiz;
  provider: string;
}

function isTransientAiError(error: unknown): boolean {
  const typed = error as { status?: number; message?: string } | null;
  const message = String(typed?.message || error || '').toLowerCase();
  return typed?.status === 408 || typed?.status === 429 || typed?.status === 502 || typed?.status === 503 || typed?.status === 504
    || /overloaded|rate limit|temporarily|busy|unavailable|timeout|timed out|provider/.test(message);
}

const sleep = (ms: number) => new Promise<void>(resolve => window.setTimeout(resolve, ms));

// The Worker owns the two-provider routing. The client never loops
// through direct providers, so telemetry and user-facing errors stay consistent.
export async function generateQuizFromFileWithFallback(
  fileBase64: string,
  mimeType: string,
  amount: number,
  customInstruction?: string,
  extractionMode?: 'literal' | 'generate',
): Promise<GeneratedQuiz> {
  // Same direct agent stream; retries live server-side in the stream.
  return generateQuizFromFile(fileBase64, mimeType, amount, customInstruction, extractionMode);
}

export interface AiChatAttachment {
  data: string;
  mimeType: string;
  name: string;
  kind: 'image' | 'file';
}

export interface AiChatMessage {
  role: 'user' | 'model';
  text: string;
}

export async function askAI(
  prompt: string,
  options: { model?: string; systemInstruction?: string; history?: AiChatMessage[]; image?: { data: string; mimeType: string }; attachment?: AiChatAttachment; attachments?: AiChatAttachment[]; currentPage?: string; siteStatus?: string; expectedAnswerCount?: number; effort?: string; noStore?: boolean } = {},
): Promise<{ text: string }> {
  try {
    return await workerRequest<{ text: string }>('/api/ai/chat', { prompt, ...options });
  } catch (err) {
    throw err;
  }
}

export interface WebSearchResult {
  title: string;
  url: string;
  snippet: string;
}

export async function searchCosmoWeb(query: string): Promise<{ query: string; results: WebSearchResult[]; searchedAt: string }> {
  // Worker route only: the Tavily key is a Worker secret and must never ship in the client bundle,
  // so there is deliberately no direct-from-browser fallback when the Worker search fails.
  return workerRequest<{ query: string; results: WebSearchResult[]; searchedAt: string }>('/api/ai/search', { query }, 30_000);
}

// Streaming counterpart to askAI. Calls onChunk(deltaText) as tokens arrive
// for a live-typing effect, and resolves with the full final text once the
// stream ends. Falls back to a clear error if the connection itself fails
// before any token arrives (model-level fallback already happened
// server-side by then).
export type CosmoStreamEvent =
  | { kind: 'status'; stage: 'received' | 'queued' | 'waiting' }
  | { kind: 'tool'; name: string; status: 'running' | 'done' | 'error'; label?: string }
  | { kind: 'action'; action: { type: 'navigate'; page: string } | { type: 'quiz'; id: string } | { type: 'whiteboard'; topic: string } };

export async function askAIStream(
  prompt: string,
  options: { systemInstruction?: string; history?: AiChatMessage[]; image?: { data: string; mimeType: string }; attachment?: AiChatAttachment; attachments?: AiChatAttachment[]; ocrText?: string; currentPage?: string; siteStatus?: string; effort?: string; signal?: AbortSignal; conversationId?: string; clientMessageId?: string; noStore?: boolean },
  onChunk: (deltaText: string, fullTextSoFar: string) => void,
  onCosmoEvent?: (event: CosmoStreamEvent) => void,
): Promise<{ text: string }> {
  // Multimodal requests must use the regular Worker route. Streaming providers
  // often accept the SSE connection before validating a PDF/file part, which
  // caused Cosmo to answer that it could not read the attachment. The regular
  // route keeps the complete image/PDF payload available for model fallback.
  if (options.image || options.attachment || (options.attachments && options.attachments.length)) {
    const result = await workerRequest<{
      text: string;
      cosmo_action?: unknown;
      cosmo_tool?: { name?: string; status?: string; label?: string };
      /** Every tool the turn ran, in order. `cosmo_tool` stays as the last one for older readers. */
      cosmo_tools?: Array<{ name?: string; status?: string; label?: string }>;
    }>('/api/ai/chat', { prompt, ...options }, AI_REQUEST_TIMEOUT_MS);
    // A turn that ran two tools shows two chips: the member asked for two steps, and one chip for the
    // last step is the difference between watching the work happen and being told that it did.
    const tools = result.cosmo_tools?.length ? result.cosmo_tools : (result.cosmo_tool ? [result.cosmo_tool] : []);
    tools.forEach(tool => {
      if (!tool?.name) return;
      onCosmoEvent?.({ kind: 'tool', name: tool.name, status: tool.status === 'running' || tool.status === 'error' ? tool.status : 'done', label: tool.label });
    });
    if (result.cosmo_action) onCosmoEvent?.({ kind: 'action', action: result.cosmo_action as never });
    if (result.text) onChunk(result.text, result.text);
    return { text: result.text };
  }
  const controller = new AbortController();
  // A fired timer is our own deadline running out, not the user stopping the answer: the fallback
  // below has to tell the two apart.
  let streamTimedOut = false;
  const startedAt = Date.now();
  let idleTimer = 0;
  // The clock that matters is time since the last byte, not time since the request: a provider that is
  // thinking sends keepalives, and only a silent connection should be given up on. The cap is the
  // ceiling that a stream cannot outlive no matter how steadily it dribbles.
  const armDeadline = () => {
    window.clearTimeout(idleTimer);
    const leftUnderCap = AI_STREAM_TOTAL_CAP_MS - (Date.now() - startedAt);
    idleTimer = window.setTimeout(
      () => { streamTimedOut = true; controller.abort(); },
      Math.max(0, Math.min(AI_STREAM_TIMEOUT_MS, leftUnderCap)),
    );
  };
  armDeadline();
  if (options.signal) {
    if (options.signal.aborted) {
      controller.abort();
      return { text: '' };
    }
    options.signal.addEventListener('abort', () => controller.abort(), { once: true });
  }
  let response: Response;
  let fullText = '';
  let serverAcceptedTurn = false;

  const consumeSseLine = (line: string) => {
    const trimmed = line.trim();
    if (!trimmed.startsWith('data:')) return;
    let dataStr = trimmed.slice(5).trim();
    if (!dataStr) return;
    // OpenRouter prepends [OPENAI_STREAM_CHUNK] to some models (gpt-oss etc.)
    if (dataStr.startsWith('[OPENAI_STREAM_CHUNK]')) dataStr = dataStr.slice(21);
    if (dataStr === '[DONE]') return;
    try {
      const parsed = JSON.parse(dataStr);
      if (parsed?.cosmo_status?.stage) { serverAcceptedTurn = true; onCosmoEvent?.({ kind: 'status', stage: parsed.cosmo_status.stage }); return; }
      if (parsed?.cosmo_tool) { onCosmoEvent?.({ kind: 'tool', ...parsed.cosmo_tool }); return; }
      if (parsed?.cosmo_action) { onCosmoEvent?.({ kind: 'action', action: parsed.cosmo_action }); return; }
      const delta: string = parsed.choices?.[0]?.delta?.content || '';
      if (delta) {
        fullText += delta;
        onChunk(delta, fullText);
      }
    } catch {
      // Ignore malformed/partial SSE lines.
    }
  };

  try {
    response = await fetchWithAuth(getApiUrl('/api/ai/chat/stream'), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ prompt, ...options }),
      signal: controller.signal,
    });

    if (!response.ok || !response.body) {
      const payload = await response.json().catch(() => ({})) as WorkerError;
      if (response.status >= 500) {
        return workerRequest<{ text: string }>('/api/ai/chat', { prompt, ...options }, AI_STREAM_FALLBACK_TIMEOUT_MS);
      }
      throw new Error(payload.error || `AI streaming failed (${response.status}).`);
    }

    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      armDeadline();
      buffer += decoder.decode(value, { stream: true });
      const lines = buffer.split('\n');
      buffer = lines.pop() || '';
      lines.forEach(consumeSseLine);
    }
    // Some proxies close the stream without a final newline. Do not discard
    // the final JSON chunk in that case.
    if (buffer.trim()) consumeSseLine(buffer);
  } catch (error) {
    if (options.signal?.aborted) {
      return { text: fullText };
    }
    // Our own deadline fired. The fallback runs on a shorter budget than the server's own provider
    // timeout, so on a slow question it cannot succeed: it only re-asks the same expensive question
    // and doubles the wait before the same failure. End the turn here instead.
    if (streamTimedOut) {
      throw error;
    }
    if (!fullText && !serverAcceptedTurn) {
      return workerRequest<{ text: string }>('/api/ai/chat', { prompt, ...options }, AI_STREAM_FALLBACK_TIMEOUT_MS);
    }
    throw error;
  } finally {
    window.clearTimeout(idleTimer);
  }

  if (options.signal?.aborted) {
    return { text: fullText };
  }

  if (!fullText && !serverAcceptedTurn) {
    return workerRequest<{ text: string }>('/api/ai/chat', { prompt, ...options }, AI_STREAM_FALLBACK_TIMEOUT_MS);
  }
  if (!fullText) throw new Error('empty');
  return { text: fullText };
}

// Backward-compatible alias. It is intentionally routed through the Worker.
export async function askGroq(
  prompt: string,
  options: { model?: string; systemInstruction?: string; history?: AiChatMessage[] } = {},
): Promise<{ text: string }> {
  return askAI(prompt, options);
}

export interface StreamProgress {
  type: 'init' | 'progress' | 'complete' | 'error';
  totalChunks?: number;
  totalPages?: number;
  processed?: number;
  total?: number;
  questionsExtracted?: number;
  percentage?: number;
  stage?: 'preparing' | 'checking' | 'generating';
  quiz?: GeneratedQuiz;
  message?: string;
  warning?: string;
}

/** Owner design: the file is stored temporarily, then sent to the agent. */
export async function uploadTempGenerateFile(file: File): Promise<string> {
  if (!file || file.size <= 0 || file.size > MAX_EXTRACTION_FILE_BYTES) {
    throw new Error('حجم الملف يجب أن يكون أقل من 12 ميجابايت.');
  }
  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  const user = sessionData.session?.user;
  if (sessionError || !user) throw new Error('سجّل الدخول أولاً لرفع الملف ومعالجته بأمان.');
  const storagePath = `${user.id}/${crypto.randomUUID()}/${safeFileName(file.name)}`;
  const { error } = await supabase.storage.from(EXTRACTION_UPLOAD_BUCKET).upload(storagePath, file, {
    contentType: file.type || 'application/octet-stream', upsert: false,
  });
  if (error) throw new Error('تعذر رفع الملف للتخزين المؤقت. أعد المحاولة بعد التأكد من الاتصال.');
  return storagePath;
}

export async function generateQuizFromFileStreaming(
  fileBase64: string,
  mimeType: string,
  customInstruction?: string,
  onProgress?: (progress: StreamProgress) => void,
  extractionMode: 'literal' | 'generate' = 'literal',
  amount = 0,
  sourceFileName?: string,
  fileStoragePath?: string,
): Promise<GeneratedQuiz> {
  // The run key is the request id: the server reserves the file use under
  // it, and the figure/OCR sub-steps after the stream claim the same use.
  const requestId = getCurrentFileUseKey() || crypto.randomUUID();
  const streamUrl = getApiUrl('/api/ai/generate-file/stream');
  // Network evidence in console: exact host+path and the id the server logs.
  console.info('[generate-file] request', requestId, streamUrl);
  onProgress?.({ type: 'init', percentage: 2, stage: 'preparing', message: 'بيتم تجهيز الملف…' });
  // One budget contract: heartbeat every 8s, idle abort 60s, total cap
  // 600s — matching the worker job deadline (max 540s) + log write.
  const controller = new AbortController();
  let idleTimer = globalThis.setTimeout(() => controller.abort(), AI_STREAM_TIMEOUT_MS);
  const totalTimer = globalThis.setTimeout(() => controller.abort(), AI_STREAM_TOTAL_CAP_MS);
  const pokeIdle = () => { globalThis.clearTimeout(idleTimer); idleTimer = globalThis.setTimeout(() => controller.abort(), AI_STREAM_TIMEOUT_MS); };
  try {
    const response = await fetchWithAuth(streamUrl, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-QS-Request-Id': requestId, 'X-QS-File-Use-Key': requestId },
      signal: controller.signal,
      body: JSON.stringify({
        // Temp-storage path is primary; base64 rides along as the backup
        // copy (caller only fills it for files small enough for the body).
        // Path-only regressed 2026-12-29: a failed/empty temp download
        // left the agent with no material at all (A/B auto + A MCQ5 = 0).
        fileBase64: fileBase64 || undefined,
        mimeType,
        customInstruction,
        extractionMode,
        amount,
        sourceFileName,
        fileStoragePath,
      }),
    });

    const contentType = response.headers.get('content-type') || '';
    if (!response.ok || !contentType.includes('text/event-stream')) {
      // First-bytes contract: a gate refusal is JSON, a misrouted request
      // is the SPA's HTML — neither is SSE. Parsing either as a stream
      // produced an instant generic error with the real cause swallowed.
      const raw = await response.text().catch(() => '');
      let payload: WorkerError = {};
      try { payload = JSON.parse(raw) as WorkerError; } catch { /* HTML/text body */ }
      const detail = payload.error
        || (contentType.includes('text/html')
          ? 'وصل رد صفحة بدل خدمة التوليد — مسار الخدمة مش واصل للسيرفر.'
          : raw.trim().slice(0, 160));
      throw new Error(`${detail || `AI service failed (${response.status}).`} (رقم الطلب: ${requestId.slice(0, 8)})`);
    }

    if (!response.body) {
      throw new Error(`انقطع الاتصال قبل ما يوصل أي رد من خدمة التوليد. مفيش حاجة اتخصمت منك، جرّب تاني. (رقم الطلب: ${requestId.slice(0, 8)})`);
    }

    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    let finalQuiz: GeneratedQuiz | null = null;

    let streamError: Error | null = null;
    let eventsSeen = 0;
    let firstByteAt = 0;
    const handleBlock = (block: string) => {
        // SSE blocks: comment keepalives (': ...') and multi-line data.
        const dataStr = block.split(/\r?\n/)
          .filter(line => line.startsWith('data:'))
          .map(line => line.slice(5).trim())
          .join('');
        if (!dataStr) return;
        try {
          const parsed = JSON.parse(dataStr) as StreamProgress;
          eventsSeen += 1;
          if (parsed.type === 'error') {
            streamError = new Error(parsed.message || 'تعذّر توليد الأسئلة من الملف. مفيش حاجة اتخصمت منك، جرّب تاني.');
            return;
          }
          onProgress?.(parsed);
          if (parsed.type === 'complete' && parsed.quiz) finalQuiz = parsed.quiz;
        } catch (e) {
          console.warn('Failed to parse SSE message:', e, dataStr.slice(0, 120));
        }
    };
    while (true) {
      const { done, value } = await reader.read();
      pokeIdle();
      if (done) break;
      if (value?.byteLength && !firstByteAt) {
        firstByteAt = Date.now();
        console.info('[generate-file] first byte', requestId, value.byteLength);
      }
      buffer += decoder.decode(value, { stream: true });
      let cut: number;
      while ((cut = buffer.indexOf('\n\n')) >= 0 || (cut = buffer.indexOf('\r\n\r\n')) >= 0) {
        const sep = buffer.startsWith('\r\n\r\n', cut) ? 4 : 2;
        handleBlock(buffer.slice(0, cut));
        buffer = buffer.slice(cut + sep);
        if (streamError || finalQuiz) break;
      }
      if (streamError || finalQuiz) { await reader.cancel().catch(() => undefined); break; }
    }
    buffer += decoder.decode();
    if (buffer.trim() && !streamError && !finalQuiz) handleBlock(buffer);
    if (streamError) throw streamError;
    if (!finalQuiz || !Array.isArray(finalQuiz.questions) || !finalQuiz.questions.length) {
      throw new Error(eventsSeen === 0
        ? `انقطع الاتصال قبل ما يوصل أي حدث من خدمة التوليد. مفيش حاجة اتخصمت منك، جرّب تاني. (رقم الطلب: ${requestId.slice(0, 8)})`
        : 'تعذّر توليد الأسئلة من الملف دلوقتي. مفيش حاجة اتخصمت منك، جرّب تاني بعد شوية.');
    }

    return finalQuiz;
  } catch (err: any) {
    console.error('Streaming generation failed:', err);
    if (err?.name === 'AbortError') {
      throw new Error(`انقطع الاتصال أثناء توليد الأسئلة من الملف. مفيش حاجة اتخصمت منك، جرّب تاني. (رقم الطلب: ${requestId.slice(0, 8)})`);
    }
    // fetch/reader network failures are TypeErrors with English browser text.
    if (err instanceof TypeError) {
      throw new Error(`الشبكة قطعت أثناء توليد الأسئلة من الملف. راجع الاتصال وجرّب تاني. (رقم الطلب: ${requestId.slice(0, 8)})`);
    }
    throw err;
  } finally {
    globalThis.clearTimeout(idleTimer);
    globalThis.clearTimeout(totalTimer);
  }
}

export interface LessonAttachment { data: string; mimeType: string; name: string }

export interface LessonSourceCoverage {
  partIndex: number;
  partCount: number;
  startChar: number;
  coveredChars: number;
  totalChars: number;
}

export interface LessonSourcePlan {
  totalChars: number;
  partCount: number;
  parts: { partIndex: number; startChar: number; coveredChars: number }[];
}

/** How many parts an uploaded document needs, so the card can name the part before it is written. */
export async function planLessonParts(attachment: LessonAttachment): Promise<LessonSourcePlan> {
  return await workerRequest<LessonSourcePlan>('/api/ai/lesson-plan', { attachment }, 60_000);
}

export async function generateWhiteboardLesson(topic: string, lang: 'ar' | 'en' = 'ar', steps = 5, feedback?: string[], attachment?: LessonAttachment, part?: number): Promise<{ lesson: unknown; model?: string; source?: LessonSourceCoverage }> {
  return await workerRequest<{ lesson: unknown; model?: string; source?: LessonSourceCoverage }>('/api/ai/lesson-generate', { topic, lang, steps, ...(feedback && feedback.length ? { feedback } : {}), ...(attachment ? { attachment } : {}), ...(part && part > 1 ? { part } : {}) }, attachment ? 300_000 : 180_000);
}

/** Parses a server-sent-events body into (event, data) pairs as they arrive. */
export async function readSseEvents(body: ReadableStream<Uint8Array>, onEvent: (event: string, data: any) => void): Promise<void> {
  const reader = body.getReader();
  const decoder = new TextDecoder();
  let pending = '';
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    pending += decoder.decode(value, { stream: true });
    let cut: number;
    while ((cut = pending.indexOf('\n\n')) >= 0) {
      const block = pending.slice(0, cut);
      pending = pending.slice(cut + 2);
      let event = 'message';
      let data = '';
      for (const line of block.split('\n')) {
        if (line.startsWith('event:')) event = line.slice(6).trim();
        else if (line.startsWith('data:')) data += line.slice(5).trim();
      }
      if (!data) continue;
      try { onEvent(event, JSON.parse(data)); } catch { /* ignore a malformed event */ }
    }
  }
}

/**
 * Generates a lesson as a stream: onHeader gets the title/lang, onStep gets each raw step as soon as the model finishes it.
 * Resolves with the model name when the stream ends cleanly; rejects on any failure so the caller can fall back to the one-shot call.
 */
export async function streamWhiteboardLesson(
  topic: string, lang: 'ar' | 'en', steps: number, attachment: LessonAttachment | undefined,
  handlers: { onHeader: (header: Record<string, unknown>) => void; onStep: (step: unknown) => void },
): Promise<{ model?: string }> {
  const controller = new AbortController();
  const timer = globalThis.setTimeout(() => controller.abort(), 180_000);
  try {
    const response = await fetchWithAuth(getApiUrl('/api/ai/lesson-generate/stream'), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ topic, lang, steps, ...(attachment ? { attachment } : {}) }),
      signal: controller.signal,
    });
    if (!response.ok || !response.body) {
      const payload = await response.json().catch(() => ({})) as WorkerError;
      const error = new Error(payload.error || `AI service failed (${response.status}).`);
      (error as Error & { status?: number }).status = response.status;
      throw error;
    }
    let model: string | undefined;
    let failure: string | null = null;
    await readSseEvents(response.body, (event, data) => {
      if (event === 'header') handlers.onHeader(data ?? {});
      else if (event === 'step') handlers.onStep(data);
      else if (event === 'done') model = typeof data?.model === 'string' ? data.model : undefined;
      else if (event === 'error') failure = typeof data?.message === 'string' ? data.message : 'stream failed';
    });
    if (failure) throw new Error(failure);
    return { model };
  } finally {
    globalThis.clearTimeout(timer);
  }
}

export async function askWhiteboardQuestion(input: { question: string; lang: 'ar' | 'en'; lessonTitle: string; step: { title?: string; narration: string; nodes: unknown[] }; boardImage?: string }): Promise<{ step: unknown; model?: string }> {
  return await workerRequest<{ step: unknown; model?: string }>('/api/ai/lesson-followup', { ...input, step: { ...input.step, title: input.step.title ?? '' } }, 120_000);
}

/** One step back for what it missed: its table (a comparison) or its map elements (a location step). */
export async function repairWhiteboardStep(input: { lang: 'ar' | 'en'; lessonTitle: string; step: { title?: string; narration: string; nodes: unknown[] }; reason: string; kind: 'table' | 'map' | 'arrow' | 'bounds' }): Promise<{ step: unknown; model?: string }> {
  return await workerRequest<{ step: unknown; model?: string }>('/api/ai/lesson-step-repair', { ...input, step: { ...input.step, title: input.step.title ?? '' } }, 90_000);
}

export type LessonSttResult =
  | { ok: true; text: string }
  | { ok: false; status: number };

/** Transcribe a short voice question (Whisper, worker-side key). Non-200 means voice questions are unavailable. */
export async function requestLessonStt(audio: Blob): Promise<LessonSttResult> {
  try {
    const form = new FormData();
    form.append('audio', audio, audio.type.includes('mp4') ? 'question.mp4' : 'question.webm');
    const response = await fetchWithAuth(getApiUrl('/api/ai/lesson-stt'), { method: 'POST', body: form });
    if (response.ok) {
      const data = await response.json() as { text?: string };
      if (typeof data.text === 'string' && data.text.trim()) return { ok: true, text: data.text.trim() };
      return { ok: false, status: 502 };
    }
    return { ok: false, status: response.status };
  } catch {
    return { ok: false, status: 0 };
  }
}
