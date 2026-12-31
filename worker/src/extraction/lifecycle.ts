import { PDFDocument } from 'pdf-lib';
import type {
  CreateExtractionJobInput,
  ExtractionJobChunkRow,
  ExtractionJobControl,
  ExtractionJobEnv,
  ExtractionJobRow,
} from './types';
import { documentVisionPrompt, extractionPrompt, parseAllowedQuestionTypes } from './prompts';
import { FileJobError, fileJobErrorMessage, generationFailedError, unreadableFileError, type FileJobMode } from './fileJobErrors';
import { inspectExtraction } from './suspicion';
import { providerCompleter, runPagePass, splitPages, unreadablePaperMessage } from './pagePass';
import { persistCosmoQuizForJob } from '../cosmoQuizPersist';
import { hasProviderKeys } from '../providerKeys';
import type { Env } from '../platform';
import {
  deriveQuizTitle,
  normalizeQuestions,
  questionFingerprint,
  sourceFileBaseName,
} from './schemas';
import {
  apiUrl,
  databaseHeaders,
  deleteSourceFile,
  downloadSourceFile,
  EXTRACTION_UPLOAD_RETENTION_HOURS,
  isSafeStoragePath,
} from './storage';
import {
  base64FromBytes,
  buildVisionChunkRanges,
  getScannedPdfPageCount,
  selectVisionChunkPlan,
  visionChunkRetryDelaySeconds,
  MAX_VISION_CHUNK_DELIVERY_ATTEMPTS,
  VISION_CHUNK_PAGE_COUNT,
} from './visionChunking';
import {
  AI_VISION_FALLBACKS,
  callAiWithFallback,
  extractJobQuiz,
  generateQuestionsFromText,
  parseJson,
} from './aiPipeline';
import { PDF_TEXT_LAYER_REJECTED, PdfTextLayerRejectedError, extractPdfTextContent } from '../documentExtraction';
import { directGenerateFromFile } from './directGenerate';
import { personalMuseFileMode } from '../personalFileGate';
import { logAiPerformance } from '../services/aiLogger';
import { refundFileUse } from '../fileUseGate';
import { apiFailureFrom, formatApiFailure, readApiFailureDetail } from '../apiFailure';

export const LEASE_MS = 5 * 60 * 1000;

/**
 * True when the text is already a sentence written for a person.
 *
 * The extraction path builds real reasons ("we split the file into one part and the model returned
 * no question", "the reading of some parts did not finish"). cleanMessage used to replace every one
 * of them with the same canned line, so the reason existed only in a log nobody reads. A sentence
 * with Arabic letters in it, short enough to be a sentence and free of credentials or URLs, is the
 * reason itself and is passed through; everything else still gets a canned line.
 */
function isUserFacingDiagnosis(text: string): boolean {
  const trimmed = text.trim();
  if (!trimmed || trimmed.length > 400) return false;
  const letters = trimmed.match(/[\u0600-\u06FF]/g)?.length ?? 0;
  if (letters < 8) return false;
  if (/bearer\s|api[_-]?key|https?:\/\/|sk-[a-z0-9]/i.test(trimmed)) return false;
  return true;
}

export function cleanMessage(value: unknown, mode: FileJobMode = 'literal'): string {
  const text = value instanceof Error ? value.message : String(value || '');
  // The browser draws the pages when a PDF's own layer cannot be read, so this one has to reach the
  // client intact rather than be flattened into a generic failure sentence.
  if (text.startsWith(PDF_TEXT_LAYER_REJECTED)) return text.trim();
  // The door decides the sentence: unreadable file, no material, provider
  // refusal and generation-not-completing are different truths, and none of
  // them is "the file had no clear questions" — generation never needed any.
  const byKind = fileJobErrorMessage(value, mode);
  if (byKind) return byKind;
  if (/no extractable text|no valid questions|did not contain any valid/i.test(text)) {
    return 'لم يتم العثور على أسئلة واضحة في الملف المرفوع.';
  }
  if (/protected|password/i.test(text)) {
    return 'الملف محمي أو لا يمكن قراءته. أزل كلمة المرور ثم أعد المحاولة.';
  }
  if (isUserFacingDiagnosis(text)) return text.trim();
  return mode === 'generate'
    ? 'تعذر إكمال توليد الأسئلة من الملف. تأكد من أن الملف سليم ثم أعد المحاولة. مفيش حاجة اتخصمت منك.'
    : 'تعذر إكمال استخراج الأسئلة من الملف. تأكد من أن الملف سليم ثم أعد المحاولة.';
}

/**
 * Admin-only diagnostics. Keep provider/status details, but never persist
 * common personal or credential-like values in the monitoring table.
 */
export function technicalErrorMessage(value: unknown): string {
  const text = value instanceof Error ? value.message : String(value || '');
  const redacted = text
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '[email]')
    .replace(/Bearer\s+[^\s"']+/gi, 'Bearer [token]')
    .replace(/\b[0-9a-f]{8}-[0-9a-f-]{27,}\b/gi, '[id]')
    .replace(/(?:https?:\/\/|\/)[^\s"']+\.(?:pdf|docx?|xlsx?|pptx?|png|jpe?g|webp)(?:\?[^\s"']*)?/gi, '[file]')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 480);
  return redacted || 'Unknown extraction error';
}

export async function createOrGetExtractionJob(
  env: ExtractionJobEnv,
  authHeader: string,
  userId: string,
  input: CreateExtractionJobInput,
): Promise<ExtractionJobRow> {
  const existingResponse = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?user_id=eq.${encodeURIComponent(userId)}&idempotency_key=eq.${encodeURIComponent(input.idempotencyKey)}&select=*`), {
    headers: databaseHeaders(env, authHeader),
  });
  if (!existingResponse.ok) throw new Error(await apiFailureFrom('Job lookup failed', existingResponse));
  const existingRows = await existingResponse.json() as ExtractionJobRow[];
  if (existingRows[0]) return existingRows[0];

  const createResponse = await fetch(apiUrl(env, '/rest/v1/extraction_jobs'), {
    method: 'POST',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
    body: JSON.stringify({
      user_id: userId,
      idempotency_key: input.idempotencyKey,
      file_storage_path: input.fileStoragePath,
      file_mime_type: input.mimeType,
      extraction_mode: input.extractionMode,
      source_file_name: input.sourceFileName?.trim().slice(0, 255) || null,
      custom_instruction: input.customInstruction?.trim() || null,
      requested_question_count: input.requestedQuestionCount || null,
      progress_message: 'تم استلام الملف وتجهيز مهمة الاستخراج.',
    }),
  });
  if (createResponse.ok) {
    const rows = await createResponse.json() as ExtractionJobRow[];
    if (rows[0]) return rows[0];
  }
  // A 409 from PostgREST is the constraint-violation class, not a synonym for "a duplicate job". Only
  // 23505 on the unique key can mean a row with this idempotency key already exists; 23503 (a foreign
  // key that refuses the member), a check violation or anything unrecognised is a failure, and
  // re-fetching for it found nothing and reported "409" as if a row were there.
  const creation = await readApiFailureDetail(createResponse);
  if (creation.status === 409 && creation.code === '23505') {
    const raced = await fetchJobByIdempotency(env, authHeader, userId, input.idempotencyKey);
    if (raced) return raced;
    throw new Error(formatApiFailure('Job creation reported a duplicate but no job with that idempotency key exists', creation));
  }
  throw new Error(formatApiFailure('Job creation failed', creation));
}

export async function fetchJobByIdempotency(env: ExtractionJobEnv, authHeader: string, userId: string, key: string): Promise<ExtractionJobRow | null> {
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?user_id=eq.${encodeURIComponent(userId)}&idempotency_key=eq.${encodeURIComponent(key)}&select=*`), {
    headers: databaseHeaders(env, authHeader),
  });
  if (!response.ok) return null;
  const rows = await response.json() as ExtractionJobRow[];
  return rows[0] || null;
}

export async function claimPendingJob(env: ExtractionJobEnv, authHeader: string, jobId: string, userId?: string): Promise<{ job: ExtractionJobRow; token: string } | null> {
  const token = crypto.randomUUID();
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}${userScope(userId)}&status=eq.pending`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
    body: JSON.stringify({
      status: 'processing',
      processing_token: token,
      processing_started_at: new Date().toISOString(),
      processing_lease_expires_at: new Date(Date.now() + LEASE_MS).toISOString(),
      progress_percentage: 1,
      progress_message: 'جارٍ تجهيز الملف للاستخراج.',
      error_message: null,
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Job claim failed', response));
  const rows = await response.json() as ExtractionJobRow[];
  return rows[0] ? { job: rows[0], token } : null;
}

export async function restartExpiredJob(env: ExtractionJobEnv, authHeader: string, job: ExtractionJobRow): Promise<ExtractionJobRow> {
  const leaseExpiry = job.processing_lease_expires_at ? new Date(job.processing_lease_expires_at).getTime() : 0;
  if (job.status !== 'processing' || Number.isNaN(leaseExpiry) || leaseExpiry > Date.now()) return job;
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(job.id)}&user_id=eq.${encodeURIComponent(job.user_id)}&status=eq.processing&processing_lease_expires_at=lt.${encodeURIComponent(new Date().toISOString())}`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
    body: JSON.stringify({
      status: 'pending',
      processing_token: null,
      processing_lease_expires_at: null,
      progress_message: 'استؤنفت مهمة الاستخراج بعد انقطاع قصير.',
    }),
  });
  if (!response.ok) return job;
  const rows = await response.json() as ExtractionJobRow[];
  return rows[0] || job;
}

/** `userScope` is how a call that carries the worker's own credential stays inside one account. */
function userScope(userId?: string): string {
  return userId ? `&user_id=eq.${encodeURIComponent(userId)}` : '';
}

export async function fetchJob(env: ExtractionJobEnv, authHeader: string, jobId: string, userId?: string): Promise<ExtractionJobRow | null> {
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}${userScope(userId)}&select=*`), {
    headers: databaseHeaders(env, authHeader),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Job read failed', response));
  const rows = await response.json() as ExtractionJobRow[];
  return rows[0] || null;
}

export async function fetchJobChunks(env: ExtractionJobEnv, authHeader: string, jobId: string): Promise<ExtractionJobChunkRow[]> {
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_job_chunks?parent_job_id=eq.${encodeURIComponent(jobId)}&order=chunk_index.asc&select=*`), {
    headers: databaseHeaders(env, authHeader),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Chunk read failed', response));
  return response.json() as Promise<ExtractionJobChunkRow[]>;
}

export async function updateClaimedJob(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  token: string,
  payload: Record<string, unknown>,
): Promise<boolean> {
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}&processing_token=eq.${encodeURIComponent(token)}`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
    body: JSON.stringify({
      ...payload,
      processing_lease_expires_at: payload.status === 'complete' || payload.status === 'error'
        ? null
        : new Date(Date.now() + LEASE_MS).toISOString(),
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Job update failed', response));
  // A token mismatch (lease swept/revived under us) patches zero rows and
  // PostgREST still answers 200. Returning true there silently discarded
  // finished results and deleted the source file. Zero rows = lease lost.
  const rows = await response.json().catch(() => []) as unknown[];
  return Array.isArray(rows) && rows.length > 0;
}

/**
 * Heartbeat progress for a generate job. 55% is exactly "reading done,
 * agent segment 0/N" — with no segment completing, the bar sat at 55 for
 * the whole agent call (minutes on TF/essay retries) and read as stuck.
 * The heartbeat now walks the bar toward 94% by elapsed budget; real
 * segment completions still jump it forward and never move it backward.
 */
export function generateHeartbeatPercentage(
  lastPercentage: number,
  stage: 'reading' | 'agent',
  elapsedMs: number,
  budgetMs: number,
): number {
  const floor = stage === 'agent' ? 55 : 10;
  const ceiling = stage === 'agent' ? 94 : 54;
  const byElapsed = floor + Math.round((ceiling - floor) * Math.min(1, Math.max(0, elapsedMs / Math.max(budgetMs, 1))));
  return Math.max(lastPercentage, Math.min(ceiling, byElapsed));
}

/** Outer wall for one direct generate job, above its internal deadline. */
export function generateJobBudgetMs(requestedCount: number | null | undefined): number {
  const count = Number(requestedCount) > 0 ? Number(requestedCount) : 20;
  return count <= 5 ? 170_000 : count <= 20 ? 340_000 : 600_000;
}

export function startJobLeaseHeartbeat(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  token: string,
): () => void {
  const interval = setInterval(() => {
    void updateClaimedJob(env, authHeader, jobId, token, {}).catch((error) => {
      console.warn('Extraction job lease heartbeat failed.', { jobId, error });
    });
  }, Math.min(60_000, Math.floor(LEASE_MS / 3)));
  return () => clearInterval(interval);
}

export async function createVisionChunks(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  pageCount: number,
  pageCountPerChunk = VISION_CHUNK_PAGE_COUNT,
): Promise<ExtractionJobChunkRow[]> {
  const chunks = buildVisionChunkRanges(pageCount, pageCountPerChunk).map(({ chunkIndex, pageStart, pageEnd }) => ({
    parent_job_id: jobId,
    chunk_index: chunkIndex,
    page_start: pageStart,
    page_end: pageEnd,
  }));
  if (!chunks.length) throw new Error('The PDF did not contain any pages.');
  const response = await fetch(apiUrl(env, '/rest/v1/extraction_job_chunks'), {
    method: 'POST',
    headers: databaseHeaders(env, authHeader, {
      'Content-Type': 'application/json',
      Prefer: 'resolution=ignore-duplicates,return=representation',
    }),
    body: JSON.stringify(chunks),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Chunk creation failed', response));
  const created = await response.json() as ExtractionJobChunkRow[];
  return created.length ? created : fetchJobChunks(env, authHeader, jobId);
}

export async function restartExpiredVisionChunks(env: ExtractionJobEnv, authHeader: string, jobId: string): Promise<void> {
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_job_chunks?parent_job_id=eq.${encodeURIComponent(jobId)}&status=eq.processing&processing_lease_expires_at=lt.${encodeURIComponent(new Date().toISOString())}`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=minimal' }),
    body: JSON.stringify({
      status: 'pending',
      processing_token: null,
      processing_lease_expires_at: null,
      error_message: null,
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Expired chunk recovery failed', response));
}

/**
 * Says plainly how many questions the source held and how many were collapsed, so a bank that
 * contained a repeated question reports "94 found, 93 kept, 1 duplicate" instead of quietly
 * reporting 93 as if that were everything the file had.
 */
export function extractionCountSuffix(result: {
  questions: any[];
  sourceQuestionCount?: number;
  duplicateQuestions?: string[];
}): string {
  const kept = result.questions.length;
  const read = Number.isFinite(Number(result.sourceQuestionCount)) ? Number(result.sourceQuestionCount) : kept;
  const duplicates = Array.isArray(result.duplicateQuestions) ? result.duplicateQuestions.filter(Boolean) : [];
  if (duplicates.length) {
    const sample = duplicates.slice(0, 2).map(text => `«${String(text).slice(0, 70)}»`).join('، ');
    return ` الملف تضمّن ${read} سؤالاً؛ حُفظ ${kept} وأُسقط ${duplicates.length} سؤالاً مكرراً حرفياً: ${sample}.`;
  }
  if (read > kept) return ` الملف تضمّن ${read} سؤالاً؛ ${read - kept} لم يُضمَّن في النتيجة.`;
  return '';
}

export async function logExtractionPerformance(
  env: ExtractionJobEnv,
  authHeader: string,
  job: ExtractionJobRow,
  provider: string,
  status: 'success' | 'error',
  latencyMs: number,
  chunks?: number,
  errorMessage?: unknown,
): Promise<void> {
  try {
    await fetch(apiUrl(env, '/rest/v1/ai_performance_logs'), {
      method: 'POST',
      headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json' }),
      body: JSON.stringify({
        user_id: job.user_id,
        operation: 'extraction_job',
        provider,
        chunk_count: chunks,
        status,
        latency_ms: latencyMs,
        error_message: status === 'error' ? technicalErrorMessage(errorMessage) : null,
      }),
    });
  } catch (error) {
    console.warn('Extraction job telemetry write failed.', error);
  }
}

export async function claimPendingChunk(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  chunkId: string,
): Promise<{ chunk: ExtractionJobChunkRow; token: string } | null> {
  const token = crypto.randomUUID();
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_job_chunks?id=eq.${encodeURIComponent(chunkId)}&parent_job_id=eq.${encodeURIComponent(jobId)}&status=eq.pending`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
    body: JSON.stringify({
      status: 'processing',
      processing_token: token,
      processing_lease_expires_at: new Date(Date.now() + LEASE_MS).toISOString(),
      error_message: null,
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Chunk claim failed', response));
  const rows = await response.json() as ExtractionJobChunkRow[];
  return rows[0] ? { chunk: rows[0], token } : null;
}

export async function updateClaimedChunk(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  chunkId: string,
  token: string,
  payload: Record<string, unknown>,
): Promise<boolean> {
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_job_chunks?id=eq.${encodeURIComponent(chunkId)}&parent_job_id=eq.${encodeURIComponent(jobId)}&processing_token=eq.${encodeURIComponent(token)}`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=minimal' }),
    body: JSON.stringify({
      ...payload,
      processing_lease_expires_at: payload.status === 'complete' || payload.status === 'error' || payload.status === 'pending'
        ? null
        : new Date(Date.now() + LEASE_MS).toISOString(),
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Chunk update failed', response));
  return true;
}

export async function reconcileVisionParentJob(
  env: ExtractionJobEnv,
  authHeader: string,
  parent: ExtractionJobRow,
  parentToken: string,
  startedAt: number,
): Promise<void> {
  const chunks = await fetchJobChunks(env, authHeader, parent.id);
  const completed = chunks.filter(chunk => chunk.status === 'complete');
  const failed = chunks.filter(chunk => chunk.status === 'error');
  const total = chunks.length;
  if (!total) throw new Error('No persisted PDF chunks were found.');

  if (failed.length) {
    await updateClaimedJob(env, authHeader, parent.id, parentToken, {
      status: 'error',
      processed_chunks: completed.length,
      total_chunks: total,
      progress_percentage: Math.max(8, Math.round(5 + (completed.length / total) * 90)),
      progress_message: parent.extraction_mode === 'generate'
        ? 'تعذر توليد الأسئلة من أحد أجزاء الملف الممسوح.'
        : 'تعذر استخراج أحد أجزاء الملف الممسوح.',
      error_message: cleanMessage(failed[0].error_message, parent.extraction_mode),
      processing_token: null,
      processing_lease_expires_at: null,
    });
    await logExtractionPerformance(env, authHeader, parent, 'xkiro', 'error', Date.now() - startedAt, total, failed[0].error_message);
    // A failed job costs the member nothing: give the file use back.
    await refundFileUse(env as unknown as Env, parent.user_id, parent.idempotency_key);
    return;
  }

  if (completed.length < total) {
    const allowedTypes = parseAllowedQuestionTypes(parent.custom_instruction);
    const partialQuestions = normalizeQuestions(completed.flatMap(chunk => normalizeQuestions(chunk.questions_json, allowedTypes)), allowedTypes);
    const extractedCount = partialQuestions.length;
    const percentage = Math.max(8, Math.min(95, Math.round(5 + (completed.length / total) * 90)));
    await updateClaimedJob(env, authHeader, parent.id, parentToken, {
      processed_chunks: completed.length,
      total_chunks: total,
      progress_percentage: percentage,
      progress_message: `معالجة الجزء ${completed.length}/${total} واستخراج ${extractedCount} سؤالاً.`,
      questions_json: partialQuestions,
    });
    return;
  }

  const allowedTypes = parseAllowedQuestionTypes(parent.custom_instruction);
  let questions = normalizeQuestions(completed.flatMap(chunk => normalizeQuestions(chunk.questions_json, allowedTypes)), allowedTypes);
  let generatedTitle = '';
  let generatedDescription = '';
  let generatedProvider = '';
  if (parent.extraction_mode === 'generate') {
    const transcriptions = completed
      .flatMap(chunk => (Array.isArray(chunk.questions_json) ? chunk.questions_json : []))
      .map((row: any) => String(row?.__transcription || '').trim())
      .filter(Boolean);
    if (transcriptions.length) {
      const generated = await generateQuestionsFromText(
        transcriptions.join('\n\n'),
        parent,
        env,
        async () => undefined,
      );
      questions = generated.questions;
      generatedTitle = generated.title || '';
      generatedDescription = generated.description || '';
      generatedProvider = generated.provider || '';
    } else if (parent.requested_question_count) {
      // Legacy chunks that already generated per chunk: exact count still holds.
      questions = questions.slice(0, parent.requested_question_count);
    }
    questions = questions.map((question: any, index: number) => ({
      ...question,
      number: index + 1,
      answerSource: question.answerSource || 'generated',
      reviewRequired: question.reviewRequired === true,
    }));
  }
  // Generation ending with nothing is a failure, not an answer: the material
  // was there to write from, so the job errors (and is refunded) with the
  // generation sentence instead of completing empty as if the file simply
  // held no questions to read.
  if (!questions.length && parent.extraction_mode === 'generate') {
    await updateClaimedJob(env, authHeader, parent.id, parentToken, {
      status: 'error',
      processed_chunks: total,
      total_chunks: total,
      progress_percentage: 100,
      progress_message: 'توليد الأسئلة من الملف ما كملش.',
      error_message: cleanMessage(generationFailedError('scanned chunks produced no generated questions'), 'generate'),
      processing_token: null,
      processing_lease_expires_at: null,
    });
    await logExtractionPerformance(env, authHeader, parent, 'xkiro', 'error', Date.now() - startedAt, total, 'generation produced no questions');
    await refundFileUse(env as unknown as Env, parent.user_id, parent.idempotency_key);
    return;
  }
  // A paper with no questions in it is a real answer, not a failure: a member who uploads a sheet of
  // notes should be told the file holds no questions, not shown a broken-service message. The job
  // completes with nothing in it and says so.
  if (!questions.length) {
    await updateClaimedJob(env, authHeader, parent.id, parentToken, {
      status: 'complete',
      processed_chunks: total,
      total_chunks: total,
      progress_percentage: 100,
      progress_message: 'الملف مفيهوش أسئلة.',
      error_message: null,
      warnings: ['الملف مفيهوش أسئلة واضحة، فمفيش حاجة اتحولت لاختبار.'],
      completed_at: new Date().toISOString(),
      processing_token: null,
      processing_lease_expires_at: null,
    });
    await logExtractionPerformance(env, authHeader, parent, 'xkiro', 'success', Date.now() - startedAt, total);
    return;
  }

  const providers = [...new Set([...completed.map(chunk => chunk.provider).filter(Boolean), generatedProvider].filter(Boolean))].join(', ') || 'xkiro';
  const isGenerate = parent.extraction_mode === 'generate';
  // The verdict rides on the job so a suspicious extraction is countable, and so the page-level pass
  // has one place to hang off when it lands. It judges an extraction against
  // the paper's own question markers; generated questions are new by design
  // and their count answers to the request, not to the paper, so generation
  // is never put through it.
  const verdict = isGenerate
    ? null
    : inspectExtraction(
        questions as Array<{ text?: unknown; correctAnswer?: unknown; correctIndex?: unknown }>,
        completed.map(chunk => String((chunk as { source_text?: unknown }).source_text || '')).join('\n'),
      );
  const quizDescription = isGenerate
    ? (generatedDescription || `أسئلة جديدة مولدة من محتوى ${sourceFileBaseName(parent.source_file_name) || 'الملف الممسوح ضوئيًا'}.`)
    : `أسئلة مستخرجة من محتوى ${sourceFileBaseName(parent.source_file_name) || 'الملف الممسوح ضوئيًا'}.`;
  await updateClaimedJob(env, authHeader, parent.id, parentToken, {
    status: 'complete',
    progress_percentage: 100,
    processed_chunks: total,
    total_chunks: total,
    progress_message: isGenerate
      ? `اكتمل توليد ${questions.length} سؤالاً جديداً من مادة الملف.`
      : `اكتمل الاستخراج: ${questions.length} سؤالاً جاهزاً للمراجعة.`,
    questions_json: questions,
    quiz_title: generatedTitle || deriveQuizTitle(parent.source_file_name),
    quiz_description: quizDescription,
    provider: providers,
    warnings: verdict?.suspicious
      ? [`مراجعة مطلوبة: ${verdict.reasons.join('، ')} (${verdict.extracted} سؤال، ${verdict.markers} علامة في الورقة).`]
      : null,
    completed_at: new Date().toISOString(),
    processing_token: null,
    processing_lease_expires_at: null,
  });
  await logExtractionPerformance(env, authHeader, parent, providers, 'success', Date.now() - startedAt, total);
  await persistCosmoQuizForJob(env as unknown as Env, {
    ...parent,
    questions_json: questions,
    quiz_title: generatedTitle || deriveQuizTitle(parent.source_file_name),
    quiz_description: quizDescription,
  });
  if (isSafeStoragePath(parent.file_storage_path, parent.user_id)) {
    await deleteSourceFile(env, authHeader, parent.file_storage_path);
  }
}

export async function controlExtractionJob(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  control: ExtractionJobControl,
  userId?: string,
): Promise<ExtractionJobRow | null> {
  const job = await fetchJob(env, authHeader, jobId, userId);
  if (!job) return null;
  if (control === 'pause' && !['pending', 'processing'].includes(job.status)) return job;
  if (control === 'resume' && !['paused', 'error'].includes(job.status)) return job;
  if (control === 'cancel' && ['complete', 'cancelled'].includes(job.status)) return job;
  if (control === 'retry-failed' && job.status !== 'error') return job;

  if (control === 'retry-failed') {
    const resetChunks = await fetch(apiUrl(env, `/rest/v1/extraction_job_chunks?parent_job_id=eq.${encodeURIComponent(jobId)}&status=eq.error`), {
      method: 'PATCH',
      headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json' }),
      body: JSON.stringify({ status: 'pending', processing_token: null, processing_lease_expires_at: null, error_message: null }),
    });
    if (!resetChunks.ok) throw new Error(await apiFailureFrom('Failed chunks reset failed', resetChunks));
  }

  const nextStatus = control === 'pause' ? 'paused' : control === 'cancel' ? 'cancelled' : 'pending';
  const message = control === 'pause'
    ? 'تم إيقاف المهمة مؤقتاً بناءً على طلبك.'
    : control === 'cancel'
      ? 'تم إلغاء مهمة الاستخراج بناءً على طلبك.'
      : control === 'retry-failed'
        ? 'تمت إعادة الأجزاء الفاشلة إلى قائمة الانتظار.'
        : 'تم استئناف مهمة الاستخراج.';
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?id=eq.${encodeURIComponent(jobId)}${userScope(userId)}`), {
    method: 'PATCH',
    headers: databaseHeaders(env, authHeader, { 'Content-Type': 'application/json', Prefer: 'return=representation' }),
    body: JSON.stringify({
      status: nextStatus,
      processing_token: null,
      processing_lease_expires_at: null,
      error_message: control === 'retry-failed' || control === 'resume' ? null : job.error_message,
      progress_message: message,
    }),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Job control failed', response));
  const rows = await response.json() as ExtractionJobRow[];
  return rows[0] || job;
}

export async function processExtractionJob(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  enqueueVisionChunks: (jobId: string, chunkIds: string[]) => Promise<void>,
): Promise<void> {
  const claimed = await claimPendingJob(env, authHeader, jobId);
  if (!claimed) return;
  const { job, token } = claimed;
  const startedAt = Date.now();
  const stopLeaseHeartbeat = startJobLeaseHeartbeat(env, authHeader, job.id, token);
  let provider = 'ai-provider';
  let chunks = 0;
  try {
    if (!isSafeStoragePath(job.file_storage_path, job.user_id)) {
      throw new Error('Invalid file storage path.');
    }
    const source = await downloadSourceFile(env, authHeader, job.file_storage_path, job.user_id);
    await updateClaimedJob(env, authHeader, job.id, token, {
      progress_percentage: 5,
      progress_message: `تم فتح ${job.source_file_name || 'المصدر'}، جارٍ فحص النوع واللغة والأدوات المناسبة للقراءة.`,
    });
    // Direct generate-from-file agent job (2026-12-29): generation never
    // enters the legacy extraction pipeline (vision chunks -> reconcile ->
    // section composer -> grounding/type filters). One agent job receives
    // the file material + exact count/types and returns exactly N.
    if ((job.extraction_mode as string) === 'generate') {
      await updateClaimedJob(env, authHeader, job.id, token, {
        progress_percentage: 10,
        progress_message: 'جارٍ قراءة الملف وإرساله للايجنت لتوليد الأسئلة بالعدد والنوع المحددين...',
      });
      // Progress heartbeat: while the agent works, the member sees the bar
      // and elapsed time moving instead of a silent 55% for minutes. The
      // heartbeat also proves the lease is still ours; a lost lease is
      // recorded and stops this run from saving over the revived job.
      const heartbeatStarted = Date.now();
      const budgetMs = generateJobBudgetMs(job.requested_question_count);
      let stage: 'reading' | 'agent' = 'reading';
      let lastPercentage = 10;
      let leaseLost = false;
      const heartbeat = setInterval(() => {
        const elapsedMs = Date.now() - heartbeatStarted;
        const percentage = generateHeartbeatPercentage(lastPercentage, stage, elapsedMs, budgetMs);
        lastPercentage = percentage;
        void updateClaimedJob(env, authHeader, job.id, token, {
          progress_percentage: percentage,
          progress_message: stage === 'agent'
            ? `الايجنت شغال على توليد الأسئلة من الملف... (${Math.round(elapsedMs / 1000)} ثانية)`
            : `جارٍ قراءة الملف قبل إرساله للايجنت... (${Math.round(elapsedMs / 1000)} ثانية)`,
        }).then(saved => { if (!saved) leaseLost = true; }).catch(() => undefined);
      }, 10_000);
      let direct;
      try {
        // Outer wall: internal provider/gateway deadlines should end the
        // job first, but a hung await must never hold the row at 55% until
        // the 5-minute sweep notices. Timing out here persists an honest
        // error + admin log row instead of a silent stall.
        let budgetTimer: ReturnType<typeof setTimeout> | undefined;
        const budgetExceeded = new Promise<never>((_resolve, reject) => {
          budgetTimer = setTimeout(() => reject(new Error(
            `generate job exceeded ${Math.round(budgetMs / 1000)}s budget at stage=${stage} progress=${lastPercentage}%`,
          )), budgetMs);
        });
        try {
          direct = await Promise.race([
            directGenerateFromFile(source, job, env, async (done, total, _q, phase) => {
              const agentPhase = phase === 'agent';
              stage = agentPhase ? 'agent' : 'reading';
              const percentage = agentPhase
                ? Math.round(55 + (done / Math.max(total, 1)) * 40)
                : Math.max(10, Math.min(55, Math.round(10 + (done / Math.max(total, 1)) * 45)));
              lastPercentage = Math.max(lastPercentage, percentage);
              const saved = await updateClaimedJob(env, authHeader, job.id, token, {
                processed_chunks: done,
                total_chunks: total,
                // Reading occupies 10-55%, the agent 55-95%.
                progress_percentage: lastPercentage,
                progress_message: agentPhase
                  ? `الايجنت بيولّد الأسئلة من الملف (${done}/${total} جزء خلص)...`
                  : `جارٍ قراءة صفحات الملف (${done}/${total}) قبل إرسالها للايجنت...`,
              });
              if (!saved) throw new Error('generate job lease lost during progress update');
            }),
            budgetExceeded,
          ]);
        } finally { if (budgetTimer) clearTimeout(budgetTimer); }
      } finally { clearInterval(heartbeat); }
      if (leaseLost) throw new Error('generate job lease lost before result persistence');
      provider = direct.provider;
      chunks = direct.chunks || 1;
      const resultSaved = await updateClaimedJob(env, authHeader, job.id, token, {
        status: 'complete',
        progress_percentage: 100,
        processed_chunks: 1,
        total_chunks: 1,
        progress_message: `اكتمل توليد ${direct.questions.length} سؤالاً جديداً عند الايجنت من مادة الملف.`,
        questions_json: direct.questions,
        quiz_title: direct.title,
        quiz_description: direct.description,
        provider: direct.provider,
        warnings: null,
        completed_at: new Date().toISOString(),
        processing_token: null,
        processing_lease_expires_at: null,
      });
      if (!resultSaved) {
        // Zero rows patched: the lease was swept/revived while the agent
        // ran. Do not log success, persist a quiz, or delete the source —
        // the revived job still needs the file.
        throw new Error('generate result persistence lost the job lease (0 rows updated)');
      }
      await logAiPerformance(env as any, authHeader, {
        user_id: job.user_id, operation: 'generate_questions',
        provider: 'cosmo-gateway', model: 'agent-pool',
        status: 'success', latency_ms: Date.now() - startedAt,
        chunk_count: direct.chunks || 1,
        total_pages: direct.timings?.pages || undefined,
        transcript_chars: direct.timings?.materialChars || undefined,
        kept: direct.questions.length,
        error_message: direct.timings
          ? `stage=complete readMs=${direct.timings.readMs} ocrMs=${direct.timings.ocrMs} agentMs=${direct.timings.agentMs} totalMs=${direct.timings.totalMs}`
          : undefined,
      });
      await persistCosmoQuizForJob(env as unknown as Env, {
        ...job, questions_json: direct.questions,
        quiz_title: direct.title, quiz_description: direct.description,
      });
      if (isSafeStoragePath(job.file_storage_path, job.user_id)) {
        await deleteSourceFile(env, authHeader, job.file_storage_path);
      }
      return;
    }
    const scannedPageCount = await getScannedPdfPageCount(source, job);
    if (scannedPageCount) {
      await restartExpiredVisionChunks(env, authHeader, job.id);
      const existingChunks = await fetchJobChunks(env, authHeader, job.id);
      const plan = selectVisionChunkPlan(scannedPageCount, source.byteLength, hasProviderKeys(env, 'xkiro'));
      const visionChunks = existingChunks.length
        ? existingChunks
        : await createVisionChunks(env, authHeader, job.id, scannedPageCount, plan.pageCountPerChunk);
      const pendingChunkIds = visionChunks.filter(chunk => chunk.status === 'pending').map(chunk => chunk.id);
      await updateClaimedJob(env, authHeader, job.id, token, {
        processed_chunks: visionChunks.filter(chunk => chunk.status === 'complete').length,
        total_chunks: visionChunks.length,
        progress_percentage: 5,
        progress_message: `تم اكتشاف PDF مصور؛ جرى تجهيز ${visionChunks.length} أجزاء لتحليل الصفحات والصور والرسوم (${plan.pageCountPerChunk} صفحات للجزء).`,
      });
      if (pendingChunkIds.length) await enqueueVisionChunks(job.id, pendingChunkIds);
      return;
    }
    await updateClaimedJob(env, authHeader, job.id, token, {
      progress_percentage: 8,
      progress_message: (job.extraction_mode as string) === 'generate'
        ? 'تم فحص المصدر؛ جارٍ قراءة النص والجداول والرسوم ثم بناء أسئلة من كل جزء.'
        : 'تم فحص المصدر؛ جارٍ قراءة النص والأسئلة والجداول كما وردت في الملف.',
    });
    const runExtraction = () => extractJobQuiz(source, job, env, async (processed, total, questionCount) => {
      chunks = total;
      const percentage = Math.max(8, Math.min(95, Math.round(5 + (processed / Math.max(total, 1)) * 90)));
      await updateClaimedJob(env, authHeader, job.id, token, {
        processed_chunks: processed,
        total_chunks: total,
        progress_percentage: percentage,
        progress_message: (job.extraction_mode as string) === 'generate'
          ? `قراءة وتحليل الجزء ${processed}/${total} من المصدر ثم بناء ${questionCount} سؤالاً موثقاً منه.`
          : `قراءة الجزء ${processed}/${total} واستخراج ${questionCount} سؤالاً كما ورد في المصدر.`,
      });
    });
    // One provider call can fail while the next one succeeds seconds later. Retry once before the job
    // goes to error, and say so on the job.
    let result: Awaited<ReturnType<typeof runExtraction>>;
    try {
      result = await runExtraction();
    } catch (firstError) {
      // Not a provider hiccup: retrying reads the same unusable layer a second time and spends the
      // user's quota to learn nothing. The same holds for a file that cannot
      // be read, material too thin to write from, and a provider refusal:
      // the second attempt meets the same wall.
      if (firstError instanceof PdfTextLayerRejectedError) throw firstError;
      if (firstError instanceof FileJobError) throw firstError;
      console.warn('Extraction attempt 1 failed; retrying once.', { jobId: job.id, firstError });
      await updateClaimedJob(env, authHeader, job.id, token, {
        progress_message: 'تعذّرت المحاولة الأولى، جارٍ إعادة المحاولة تلقائيًا (المحاولة 2 من 2).',
      });
      result = await runExtraction();
    }
    provider = result.provider;
    chunks = result.chunks;
    // Generation with nothing to show is a failure with a refund, never a
    // completed empty job: completing empty is what told the member "no
    // questions were read from this file" about a run that was supposed to
    // write new ones from the material.
    if (!result.questions.length && (job.extraction_mode as string) === 'generate') {
      throw generationFailedError('generation pipeline returned no questions');
    }
    // Same rule as the chunked path: a readable file with no questions in it is an answer, not a fault.
    if (!result.questions.length) {
      await updateClaimedJob(env, authHeader, job.id, token, {
        status: 'complete',
        progress_percentage: 100,
        processed_chunks: result.chunks,
        total_chunks: result.chunks,
        progress_message: 'الملف مفيهوش أسئلة.',
        questions_json: [],
        warnings: ['الملف مفيهوش أسئلة واضحة، فمفيش حاجة اتحولت لاختبار.'],
        completed_at: new Date().toISOString(),
        processing_token: null,
        processing_lease_expires_at: null,
      });
      await logExtractionPerformance(env, authHeader, job, result.provider, 'success', Date.now() - startedAt, result.chunks);
      return;
    }
    // The suspicion verdict is the trigger for the page pass: a paper that came out wrong is read again
    // page by page, and the questions are taken from where the map found them. A paper that still does
    // not hold up is not saved as a quiz at all.
    //
    // Extraction only. The verdict compares the rows against the paper's own
    // question markers and numbering — a generated set is new questions whose
    // count answers to the member's request, so a bank of a hundred existing
    // questions asked for ten new ones read as a "count mismatch", the page
    // pass replaced the generated rows with extracted essay rows, the verdict
    // stayed suspicious, and the job completed with no questions at all.
    // Generated answers are already held to their own evidence bar inside
    // the generation pipeline (marked answer matching an option, grounding,
    // optional audit); they are never re-judged as an extraction.
    const isGenerate = (job.extraction_mode as string) === 'generate';
    let sourceText = '';
    if (!isGenerate) {
      try {
        sourceText = job.file_mime_type === 'application/pdf' ? await extractPdfTextContent(source) : '';
      } catch {
        sourceText = '';
      }
    }
    let singlePassVerdict = isGenerate
      ? null
      : inspectExtraction(
          result.questions as Array<{ text?: unknown; correctAnswer?: unknown; correctIndex?: unknown }>,
          sourceText,
        );
    let pagePassRan = false;
    if (singlePassVerdict?.suspicious && personalMuseFileMode(env)) {
      // The page pass sends the member's pages to an external provider;
      // in personal mode a suspicious paper is refused honestly instead.
      pagePassRan = true;
    } else if (singlePassVerdict?.suspicious) {
      const pages = splitPages(sourceText);
      if (pages.length) {
        pagePassRan = true;
        await updateClaimedJob(env, authHeader, job.id, token, {
          progress_percentage: 70,
          progress_message: 'النتيجة مش مطابقة للورقة؛ جارٍ إعادة القراءة صفحة صفحة.',
        });
        const pass = await runPagePass(pages, providerCompleter(env as unknown as Env), async (done, total) => {
          await updateClaimedJob(env, authHeader, job.id, token, {
            progress_percentage: Math.min(95, 70 + Math.round((done / Math.max(total, 1)) * 25)),
            progress_message: `إعادة قراءة الصفحة ${done}/${total} لتحديد مكان السؤال والإجابة.`,
          });
        });
        if (pass.questions.length) {
          result.questions = pass.questions.map(question => ({
            number: question.number,
            text: question.text,
            type: 'essay',
            options: [],
            correctAnswer: question.answer || '',
            correctIndex: -1,
            explanation: '',
          })) as typeof result.questions;
          singlePassVerdict = inspectExtraction(
            result.questions as Array<{ text?: unknown; correctAnswer?: unknown; correctIndex?: unknown }>,
            sourceText,
          );
        }
      }
    }
    // Still not believable after a second, page-level read: save nothing rather than a quiz the member
    // would have to solve and could not be graded. The job says so in the member's own words.
    if (pagePassRan && singlePassVerdict?.suspicious) {
      await updateClaimedJob(env, authHeader, job.id, token, {
        status: 'complete',
        progress_percentage: 100,
        processed_chunks: result.chunks,
        total_chunks: result.chunks,
        progress_message: 'الورقة مقدرتش تتقرا صح.',
        questions_json: [],
        warnings: [unreadablePaperMessage()],
        completed_at: new Date().toISOString(),
        processing_token: null,
        processing_lease_expires_at: null,
      });
      await logExtractionPerformance(env, authHeader, job, result.provider, 'success', Date.now() - startedAt, result.chunks);
      return;
    }
    const singlePassWarnings = [
      ...(result.warnings ?? []),
      ...(singlePassVerdict?.suspicious
        ? [`مراجعة مطلوبة: ${singlePassVerdict.reasons.join('، ')} (${singlePassVerdict.extracted} سؤال).`]
        : []),
    ];
    await updateClaimedJob(env, authHeader, job.id, token, {
      status: 'complete',
      progress_percentage: 100,
      processed_chunks: result.chunks,
      total_chunks: result.chunks,
      progress_message: (job.extraction_mode as string) === 'generate'
        ? `اكتمل تحليل المصدر وبناء ${result.questions.length} سؤالاً مرتبة بالإجابة والشرح.${extractionCountSuffix(result)}`
        : `اكتمل استخراج ${result.questions.length} سؤالاً جاهزاً للمراجعة.${extractionCountSuffix(result)}`,
      questions_json: result.questions,
      warnings: singlePassWarnings.length ? singlePassWarnings : null,
      quiz_title: result.title,
      quiz_description: result.description,
      provider: result.provider,
      completed_at: new Date().toISOString(),
      processing_token: null,
      processing_lease_expires_at: null,
    });
    await logExtractionPerformance(env, authHeader, job, result.provider, 'success', Date.now() - startedAt, result.chunks);
    // A job the Cosmo handoff created owns its quiz: save it here, so a closed tab cannot leave the
    // questions inside a job row that nobody turns into a quiz. Every other job is left alone, and a
    // failure here leaves the questions on the row for the browser to save the old way.
    await persistCosmoQuizForJob(env as unknown as Env, {
      ...job,
      questions_json: result.questions,
      quiz_title: result.title,
      quiz_description: result.description,
    });
    if (isSafeStoragePath(job.file_storage_path, job.user_id)) {
      await deleteSourceFile(env, authHeader, job.file_storage_path);
    }
  } catch (error) {
    console.error('Extraction job failed.', { jobId: job.id, error });
    // A job older than the upload retention window cannot be finished, however it was revived: its source
    // file has been swept. That is a different thing from a failure and it has a different next step, so
    // it says so instead of borrowing "the task stopped before finishing", which told the member nothing.
    const sourceExpired = /Source upload is no longer available/i.test(String(error instanceof Error ? error.message : error));
    try {
      await updateClaimedJob(env, authHeader, job.id, token, {
        status: 'error',
        progress_message: sourceExpired
          ? 'الملف الأصلي مش متاح خلاص.'
          : (job.extraction_mode as string) === 'generate'
            ? 'توقفت المهمة قبل اكتمال توليد الأسئلة.'
            : 'توقفت المهمة قبل اكتمال الاستخراج.',
        error_message: sourceExpired
          ? `الملف اللي اترفع اتحذف نهائيًا بعد مدة الاحتفاظ بيه (${EXTRACTION_UPLOAD_RETENTION_HOURS} ساعات)، فمش ممكن نكمّل قراءته. ارفع الملف تاني لو لسه محتاج الأسئلة.`
          : cleanMessage(error, job.extraction_mode),
        processing_token: null,
        processing_lease_expires_at: null,
      });
    } catch (updateError) {
      console.error('Extraction job error state update failed.', { jobId: job.id, updateError });
    }
    if ((job.extraction_mode as string) === 'generate') {
      // Admin request log must show the failure as generation from the
      // agent pool with its stage, not a generic extraction_job row.
      await logAiPerformance(env as any, authHeader, {
        user_id: job.user_id, operation: 'generate_questions',
        provider: 'cosmo-gateway', model: 'agent-pool',
        status: 'error', latency_ms: Date.now() - startedAt,
        chunk_count: chunks || undefined,
        error_message: technicalErrorMessage(error),
      });
    } else {
      await logExtractionPerformance(env, authHeader, job, provider, 'error', Date.now() - startedAt, chunks, error);
    }
    // A failed job costs the member nothing: give the file use back. A
    // retry reserves again under the same key (extractionRoutes).
    await refundFileUse(env as unknown as Env, job.user_id, job.idempotency_key);
  } finally {
    stopLeaseHeartbeat();
  }
}

export async function processExtractionJobChunk(
  env: ExtractionJobEnv,
  authHeader: string,
  jobId: string,
  chunkId: string,
  deliveryAttempts: number,
): Promise<'complete' | 'retry'> {
  const parent = await fetchJob(env, authHeader, jobId);
  if (!parent || parent.status !== 'processing' || !parent.processing_token) return 'complete';
  const claimed = await claimPendingChunk(env, authHeader, jobId, chunkId);
  if (!claimed) return 'complete';
  const { chunk, token } = claimed;
  const startedAt = Date.now();
  try {
    if (!isSafeStoragePath(parent.file_storage_path, parent.user_id)) {
      throw new Error('Invalid file storage path.');
    }
    const source = await downloadSourceFile(env, authHeader, parent.file_storage_path, parent.user_id);
    if (parent.file_mime_type !== 'application/pdf') throw new Error('Vision chunks are supported only for PDF uploads.');
    const sourcePdf = await PDFDocument.load(source);
    if (chunk.page_end > sourcePdf.getPageCount()) throw new Error('The PDF page range is invalid.');
    const chunkPdf = await PDFDocument.create();
    const pages = await chunkPdf.copyPages(sourcePdf, Array.from(
      { length: chunk.page_end - chunk.page_start + 1 },
      (_, offset) => chunk.page_start - 1 + offset,
    ));
    pages.forEach(page => chunkPdf.addPage(page));
    const chunkFile = {
      type: 'file',
      file: {
        filename: `pages-${chunk.page_start}-${chunk.page_end}.pdf`,
        file_data: `data:application/pdf;base64,${base64FromBytes(new Uint8Array(await chunkPdf.save()))}`,
      },
    };
    // The door decides what a scanned chunk is for. Extraction copies the
    // questions printed on the pages; generation transcribes the pages as
    // material and writes new questions from it — the same split the
    // non-chunked vision path already makes. Asking a generation chunk for
    // extracted questions made a material-only scan fail with "no valid
    // questions" about a file that was never supposed to contain any.
    let request: { text: string; model: string };
    let questions: any[];
    if (parent.extraction_mode === 'generate') {
      const transcriptionRequest = await callAiWithFallback(env, [{
        role: 'user',
        content: [{ type: 'text', text: documentVisionPrompt(parent) }, chunkFile],
      }], AI_VISION_FALLBACKS, {
        temperature: 0.1,
        validateResponse: text => {
          if (!String(text || '').trim()) throw new Error('The vision reader returned no text for these pages.');
        },
      });
      const transcription = String(transcriptionRequest.text || '').trim();
      if (!transcription) throw unreadableFileError('scanned chunk transcription was empty');
      // Transcribe only here. Generation happens ONCE in reconcile over the
      // whole lecture with the member's exact requested count through the
      // agent pool; per-chunk generation overshot the count (5 became 28)
      // and wrote fragments from partial context.
      request = { text: '', model: transcriptionRequest.model };
      questions = [{ __transcription: transcription, sourcePages: Array.from(
        { length: chunk.page_end - chunk.page_start + 1 },
        (_, offset) => chunk.page_start + offset,
      ) }] as any[];
    } else {
      request = await callAiWithFallback(env, [{
        role: 'user',
        content: [
          { type: 'text', text: extractionPrompt(parent.custom_instruction) },
          chunkFile,
        ],
      // The same temperature the text path uses for a copy job: low enough to stay literal to the page.
      }], AI_VISION_FALLBACKS, { temperature: 0.1 });
      questions = normalizeQuestions(parseJson(request.text), parseAllowedQuestionTypes(parent.custom_instruction));
    }
    questions = questions.map((question) => ({
      ...question,
      ...((question as any).__transcription ? {} : { fingerprint: questionFingerprint(question) }),
      sourceDocumentId: parent.id,
      sourceChunkId: chunk.id,
      sourcePages: Array.from({ length: chunk.page_end - chunk.page_start + 1 }, (_, offset) => chunk.page_start + offset),
    }));
    if (!questions.length) {
      throw parent.extraction_mode === 'generate'
        ? generationFailedError('scanned chunk produced no generated questions')
        : new Error('The document did not contain any valid questions.');
    }
    await updateClaimedChunk(env, authHeader, jobId, chunk.id, token, {
      status: 'complete',
      questions_json: questions,
      provider: request.model,
      completed_at: new Date().toISOString(),
      processing_token: null,
    });
    await reconcileVisionParentJob(env, authHeader, parent, parent.processing_token, startedAt);
    return 'complete';
  } catch (error) {
    console.error('Extraction job chunk failed.', { jobId, chunkId, error });
    if (deliveryAttempts < MAX_VISION_CHUNK_DELIVERY_ATTEMPTS) {
      const backoffSeconds = visionChunkRetryDelaySeconds(deliveryAttempts);
      await updateClaimedChunk(env, authHeader, jobId, chunk.id, token, {
        status: 'pending',
        processing_token: null,
        error_message: cleanMessage(error, parent.extraction_mode),
      });
      await updateClaimedJob(env, authHeader, parent.id, parent.processing_token, {
        progress_message: `تعذر إتمام جزء من الملف، ستتم إعادة المحاولة بعد ${backoffSeconds} ثانية (${deliveryAttempts}/${MAX_VISION_CHUNK_DELIVERY_ATTEMPTS}).`,
      });
      return 'retry';
    }
    await updateClaimedChunk(env, authHeader, jobId, chunk.id, token, {
      status: 'error',
      processing_token: null,
      error_message: cleanMessage(error, parent.extraction_mode),
    });
    await reconcileVisionParentJob(env, authHeader, parent, parent.processing_token, startedAt);
    return 'complete';
  }
}

export async function getExtractionJob(env: ExtractionJobEnv, authHeader: string, jobId: string, userId?: string): Promise<ExtractionJobRow | null> {
  return fetchJob(env, authHeader, jobId, userId);
}

export async function listActiveExtractionJobs(env: ExtractionJobEnv, authHeader: string, userId: string): Promise<ExtractionJobRow[]> {
  // Recently finished jobs are returned too. Without them the banner cannot tell that a failed
  // attempt was superseded by a later attempt on the same file that succeeded, so it kept showing
  // "تعذر إكمال الملف" with zero counts for a file that had already imported fine.
  const completedSince = new Date(Date.now() - 2 * 60 * 60 * 1000).toISOString();
  const filter = `or=(status.in.(pending,processing,paused,error),and(status.eq.complete,updated_at.gte.${completedSince}))`;
  const response = await fetch(apiUrl(env, `/rest/v1/extraction_jobs?user_id=eq.${encodeURIComponent(userId)}&${filter}&order=created_at.desc&limit=20&select=*`), {
    headers: databaseHeaders(env, authHeader),
  });
  if (!response.ok) throw new Error(await apiFailureFrom('Active job read failed', response));
  return response.json() as Promise<ExtractionJobRow[]>;
}
