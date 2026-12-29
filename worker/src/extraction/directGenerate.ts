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
import { anonymousUid } from './aiPipeline';
import { generateChunkViaGateway, type GeneratedType } from './gatewayGenerate';
import { generatedQuestionTarget } from './generatedTarget';
import { parseAllowedQuestionTypes, documentVisionPrompt } from './prompts';
import { sourceFileBaseName } from './schemas';
import { base64FromBytes, extractExcelText, extractPowerPointText } from './visionChunking';
import { generationFailedError, noMaterialError, unreadableFileError } from './fileJobErrors';
import type { ExtractionJobEnv, ExtractionJobRow } from './types';

export interface DirectGenerateResult {
  title: string;
  description: string;
  questions: any[];
  provider: string;
  chunks: number;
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
  const CONCURRENCY = 5;
  for (let start = 0; start < pageCount; start += CONCURRENCY) {
    const batch = pagePdfs.slice(start, start + CONCURRENCY);
    await Promise.all(batch.map(async (fileBase64, offset) => {
      const result = await generateWithProviderChain(env as any, [{
        role: 'user',
        content: [
          { type: 'text', text: documentVisionPrompt(job) },
          { type: 'file', file: { filename: `page-${start + offset + 1}.pdf`, file_data: `data:application/pdf;base64,${fileBase64}` } },
        ],
      }], { timeoutMs: 20_000, maxAttempts: 2, reasoning_effort: 'low', validateResponse: text => {
        if (!String(text || '').trim()) throw new Error('Vision reader returned no text for this page.');
      } });
      texts[start + offset] = String(result.text || '').trim();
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
    return transcribeScannedPdf(source, job, env, onProgress);
  }
  if (mime.includes('wordprocessingml') || mime.includes('msword')) {
    const copy = new Uint8Array(source.byteLength); copy.set(source);
    const result = await mammoth.extractRawText({ arrayBuffer: copy.buffer });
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
    const started = Date.now();
    const result = await generateWithProviderChain(env as any, [{
      role: 'user',
      content: [
        { type: 'text', text: documentVisionPrompt(job) },
        { type: 'image_url', image_url: { url: `data:${mime};base64,${base64FromBytes(source)}` } },
      ],
    }], { timeoutMs: 20_000, maxAttempts: 2, reasoning_effort: 'low' });
    return { text: String(result.text || ''), pages: 1, ocrMs: Date.now() - started };
  }
  throw unreadableFileError(`unsupported generate-from-file type ${mime}`);
}

export async function directGenerateFromFile(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number, questionCount: number) => Promise<void>,
): Promise<DirectGenerateResult> {
  const totalStarted = Date.now();
  const readStarted = Date.now();
  const material = await readMaterial(source, job, env, async (done, total) => {
    await onProgress(done, Math.max(total, 1), 0);
  });
  const readMs = Date.now() - readStarted;
  const text = material.text.trim();
  if (text.length < 120) throw noMaterialError(`only ${text.length} characters read from the file`);

  const count = Number(job.requested_question_count) > 0
    ? Math.min(200, Number(job.requested_question_count))
    : Math.min(20, generatedQuestionTarget(text.length));
  const hasTypeMarker = /\[QUESTION_TYPES_ALLOWED:/i.test(String(job.custom_instruction || ''));
  const allowedTypes = (hasTypeMarker ? parseAllowedQuestionTypes(job.custom_instruction) : ['mcq']) as GeneratedType[];

  await onProgress(material.pages || 1, Math.max(material.pages, 1), 0);
  const agentStarted = Date.now();
  // ONE agent job for the whole file. No fallback to the legacy composer:
  // if the agent cannot return exactly the requested set, the job fails
  // honestly (and is refunded) instead of silently becoming extraction.
  const generated = await generateChunkViaGateway(env as any, {
    material: text.slice(0, 60_000),
    count,
    uid: await anonymousUid(env, job.user_id),
    chunkIndex: 0,
    chunkTotal: 1,
    allowedTypes,
    customInstruction: job.custom_instruction,
  });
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
    provider: `cosmo-gateway/agent-pool (${generated.provider})`,
    chunks: 1,
    timings,
  };
}
