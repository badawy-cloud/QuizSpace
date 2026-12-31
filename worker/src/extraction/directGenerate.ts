/**
 * Direct generate-from-file agent job (owner's design, 2026-12-29):
 * «يبعت الملف ع ال agent و هو يحلل الملف و يعمل الاسأله ع حسب المحدد
 * و عددها و يبعتها تاني».
 *
 * This path bypasses the legacy extraction pipeline entirely — no vision
 * chunks persisted as extraction rows, no reconcile, no section composer,
 * no grounding/type-removal filters after generation. The file (already in
 * private storage, downloaded by the job) is read once: text layer when it
 * exists, otherwise parallel page transcription (cached by content hash).
 * Then ONE gateway agent job receives the material + exact count/types/
 * difficulty/language and returns exactly N complete questions.
 */
import mammoth from 'mammoth';
import { PDFDocument } from 'pdf-lib';
import { readPdfTextLayer } from '../documentExtraction';
import { generateWithProviderChain } from '../providerChain';
import { generateQuestionsFromText } from './aiPipeline';
import { generatedQuestionTarget } from './generatedTarget';
import { documentVisionPrompt } from './prompts';
import { sourceFileBaseName } from './schemas';
import { base64FromBytes, extractExcelText, extractPowerPointText } from './visionChunking';
import { generationFailedError, noMaterialError, scannedOcrUnavailableFileError, unreadableFileError } from './fileJobErrors';
import { personalMuseFileMode } from '../personalFileGate';
import type { ExtractionJobEnv, ExtractionJobRow } from './types';

export interface DirectGenerateResult {
  title: string;
  description: string;
  questions: any[];
  provider: string;
  chunks: number;
  rawCount?: number;
  dropReasons?: Record<string, number>;
  timings: { readMs: number; ocrMs: number; agentMs: number; totalMs: number; pages: number; materialChars: number };
}

const transcriptionCache = new Map<string, string>();

async function contentKey(bytes: Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', bytes as BufferSource);
  return [...new Uint8Array(digest)].map(b => b.toString(16).padStart(2, '0')).join('');
}

/** Parallel page transcription for scanned PDFs: one page per call, all at once (bounded). */
async function transcribeScannedPdf(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number) => Promise<void>,
): Promise<{ text: string; pages: number; ocrMs: number }> {
  const started = Date.now();
  const key = await contentKey(source);
  const pdf = await PDFDocument.load(source);
  const pageCount = pdf.getPageCount();
  const cached = transcriptionCache.get(key);
  if (cached) return { text: cached, pages: pageCount, ocrMs: 0 };

  const pagePdfs: string[] = [];
  for (let i = 0; i < pageCount; i += 1) {
    const doc = await PDFDocument.create();
    const [page] = await doc.copyPages(pdf, [i]);
    doc.addPage(page);
    pagePdfs.push(base64FromBytes(new Uint8Array(await doc.save())));
  }
  const texts: string[] = new Array(pageCount).fill('');
  let done = 0;
  const CONCURRENCY = 4; // 8 parallel page reads burst provider quotas and pages came back empty
  for (let start = 0; start < pageCount; start += CONCURRENCY) {
    const batch = pagePdfs.slice(start, start + CONCURRENCY);
    await Promise.all(batch.map(async (fileBase64, offset) => {
     try {
      const result = await generateWithProviderChain(env as any, [{
        role: 'user',
        content: [
          { type: 'text', text: documentVisionPrompt(job) },
          { type: 'file', file: { filename: `page-${start + offset + 1}.pdf`, file_data: `data:application/pdf;base64,${fileBase64}` } },
        ],
      }], { timeoutMs: 30_000, maxAttempts: 6, reasoning_effort: 'low', validateResponse: text => {
        if (!String(text || '').trim()) throw new Error('Vision reader returned no text for this page.');
      } });
      texts[start + offset] = String(result.text || '').trim();
     } catch (pageError) {
      // One unreadable page must not kill the whole file (SECTION 9 case):
      // keep the pages that read; generation proceeds from them and only a
      // file where most pages failed is unreadable.
      console.warn('[direct-generate] page transcription failed; continuing with read pages', { page: start + offset + 1, pageError });
      texts[start + offset] = '';
     }
      done += 1;
      await onProgress(done, pageCount);
    }));
  }
  const text = texts.filter(Boolean).join('\n\n').trim();
  if (text) {
    if (transcriptionCache.size > 20) transcriptionCache.clear();
    transcriptionCache.set(key, text);
  }
  return { text, pages: pageCount, ocrMs: Date.now() - started };
}

async function readMaterial(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number) => Promise<void>,
): Promise<{ text: string; pages: number; ocrMs: number }> {
  const mime = job.file_mime_type || '';
  if (mime === 'application/pdf') {
    const layer = await readPdfTextLayer(source).catch(() => null);
    if (layer && !layer.rejected && layer.text.trim().length > 200) {
      return { text: layer.text, pages: 0, ocrMs: 0 };
    }
    if (personalMuseFileMode(env)) {
      // A usable layer is the material; a scan is not sent to an external
      // reader in personal mode (gateway OCR does not exist yet).
      if (layer && layer.text.trim().length >= 120) return { text: layer.text, pages: 0, ocrMs: 0 };
      throw scannedOcrUnavailableFileError('scanned pdf in personal mode');
    }
    const scanned = await transcribeScannedPdf(source, job, env, onProgress);
    if (scanned.text.trim().length < 120 && layer && layer.text.trim().length >= 120) {
      console.warn('[direct-generate] page OCR empty; falling back to rejected text layer', { layerChars: layer.chars, ocrChars: scanned.text.trim().length });
      return { text: layer.text, pages: scanned.pages, ocrMs: scanned.ocrMs };
    }
    return scanned;
  }
  if (mime.includes('wordprocessingml') || mime.includes('msword')) {
    const copy = new Uint8Array(source.byteLength); copy.set(source);
    // A legacy binary .doc (or a damaged .docx) makes mammoth throw a zip error.
    const result = await mammoth.extractRawText({ arrayBuffer: copy.buffer })
      .catch((error: unknown) => { throw unreadableFileError(`word file could not be opened: ${error instanceof Error ? error.message : String(error)}`); });
    return { text: result.value, pages: 0, ocrMs: 0 };
  }
  if (mime.includes('spreadsheetml') || mime.includes('ms-excel')) {
    return { text: await extractExcelText(source), pages: 0, ocrMs: 0 };
  }
  if (mime.includes('presentationml') || mime.includes('powerpoint')) {
    return { text: await extractPowerPointText(source), pages: 0, ocrMs: 0 };
  }
  if (mime === 'text/plain' || mime === 'text/markdown') {
    return { text: new TextDecoder().decode(source), pages: 0, ocrMs: 0 };
  }
  if (mime.startsWith('image/')) {
    if (personalMuseFileMode(env)) throw scannedOcrUnavailableFileError('image material in personal mode');
    const started = Date.now();
    const result = await generateWithProviderChain(env as any, [{
      role: 'user',
      content: [
        { type: 'text', text: documentVisionPrompt(job) },
        { type: 'image_url', image_url: { url: `data:${mime};base64,${base64FromBytes(source)}` } },
      ],
    }], { timeoutMs: 20_000, maxAttempts: 6, reasoning_effort: 'low' });
    return { text: String(result.text || ''), pages: 1, ocrMs: Date.now() - started };
  }
  throw unreadableFileError(`unsupported generate-from-file type ${mime}`);
}

export async function directGenerateFromFile(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number, questionCount: number, phase?: 'reading' | 'agent') => Promise<void>,
): Promise<DirectGenerateResult> {
  const totalStarted = Date.now();
  const requestedForDeadline = Number(job.requested_question_count) > 0 ? Number(job.requested_question_count) : 30;
  // One budget contract end to end: client idle-abort 60s (heartbeat 8s) and
  // total cap 600s; the job deadline must fit inside it for EVERY count —
  // auto-30 at 300s starved corrections, manual 100-500 had no chance at all.
  // Personal Muse: wake+read+write is minutes; give the one job nearly the
  // whole 600s stream cap instead of the 240s provider budget.
  const personalDeadline = (env as any).PERSONAL_MUSE_GATEWAY_MODE === '1' || (env as any).PERSONAL_MUSE_GATEWAY_MODE === 'true';
  const jobDeadlineAt = totalStarted + (personalDeadline ? 570_000
    : requestedForDeadline <= 5 ? 240_000
    : requestedForDeadline <= 20 ? 420_000
    : Math.min(540_000, 300_000 + requestedForDeadline * 2_000));
  const readStarted = Date.now();
  const material = await readMaterial(source, job, env, async (done, total) => {
    await onProgress(done, Math.max(total, 1), 0, 'reading');
  });
  const readMs = Date.now() - readStarted;
  const text = material.text.trim();
  if (text.length < 120) throw noMaterialError(`only ${text.length} characters read from ${source.byteLength} source bytes, ${material.pages} pages, mime=${job.file_mime_type}`);

  const count = Number(job.requested_question_count) > 0
    ? Math.min(500, Number(job.requested_question_count))
    : Math.min(30, generatedQuestionTarget(text.length));
  await onProgress(0, 1, 0, 'agent');
  const agentStarted = Date.now();
  // Unified agent generation: exact count/types, balanced type quotas,
  // material split so no agent job exceeds ~10 questions (manual 20/50/100
  // and auto all take the same path), correction + top-up, honest failure.
  const generated = await generateQuestionsFromText(text, {
    ...job,
    requested_question_count: count,
  } as ExtractionJobRow, env, async (done, total, q) => {
    await onProgress(done, total, q, 'agent');
  }, { deadlineAt: jobDeadlineAt });
  const agentMs = Date.now() - agentStarted;
  if (generated.questions.length !== count) {
    throw generationFailedError(`agent returned ${generated.questions.length} of ${count} requested questions`);
  }
  const timings = {
    readMs, ocrMs: material.ocrMs, agentMs,
    totalMs: Date.now() - totalStarted,
    pages: material.pages, materialChars: text.length,
  };
  console.info('[direct-generate] timing breakdown', { jobId: job.id, count, ...timings });
  const description = generated.description?.trim()
    && !/extracted from|مستخرجة من/i.test(generated.description)
    ? generated.description.trim()
    : `أسئلة جديدة مولدة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`;
  return {
    title: generated.title?.trim() || sourceFileBaseName(job.source_file_name) || 'اختبار جديد',
    description,
    questions: generated.questions.map((q, i) => ({
      ...q, number: i + 1, answerSource: 'generated', reviewRequired: false,
    })),
    provider: generated.provider.includes('gateway-generation') ? `cosmo-gateway/agent-pool (${generated.provider})` : generated.provider,
    chunks: generated.chunks || 1,
    rawCount: (generated as any).rawCount,
    dropReasons: (generated as any).dropReasons,
    timings,
  };
}
