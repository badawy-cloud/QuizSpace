import mammoth from 'mammoth';
import { generatedQuestionTarget } from './generatedTarget';
import { applyAuditVerdicts, auditableQuestions, buildAuditPrompt, parseAuditVerdicts } from './answerAudit';
import { PDFDocument } from 'pdf-lib';
import { stripInternalMarkers } from '../pdfColumns';
import { extractPdfTextContent, extractQuestionsFromText, readPdfTextLayer, pdfTextLayerRejectedMessage, PdfTextLayerRejectedError } from '../documentExtraction';
import { analyseQuestionPaper } from './questionPaperAnalyser';
import { attachPdfFigures } from './pdfFigures';
import { applyMarkedAnswers } from './markedAnswers';
import { readPdfTextLayer as readPdfEvidenceLayer } from './pdfTextLayer';
import type { EvidenceLine } from './canonicalNormalize';
import { distributeQuota, generateChunkViaGateway, typeQuota } from './gatewayGenerate';
import { gatewayNormalizeConfigured, isPlatformLimit, personalMuseMode } from './gatewayNormalize';
import { personalFileGatewayUnavailableError, scannedOcrUnavailableError } from '../personalFileGate';
import {
  FileJobError,
  generationFailedError,
  isProviderRefusal,
  noMaterialError,
  providerRefusalError,
  unreadableFileError,
} from './fileJobErrors';
import { readDocxLines } from './docxBoldLines';
import { generateWithProviderChain } from '../providerChain';
import { anonymousConversationRef, memberRef } from '../cosmoGateway';
import { hasProviderKeys } from '../providerKeys';
import type { ExtractionJobEnv, ExtractionJobRow } from './types';
import {
  documentVisionPrompt,
  extractionPrompt,
  generatePrompt,
  parseAllowedQuestionTypes,
} from './prompts';
import {
  applyRequestedQuestionCount,
  deriveQuizTitle,
  chooseQuizTitle,
  finalizeQuizTitle,
  isGenericQuizTitle,
  normalizeAnswerText,
  normalizeQuestions,
  sourceFileBaseName,
  validateGeneratedQuestions,
} from './schemas';
import {
  base64FromBytes,
  extractExcelText,
  extractPowerPointText,
  LARGE_PDF_PAGE_THRESHOLD,
  samplePdfText,
  selectVisionChunkPlan,
  shouldAttemptStructuredTableExtraction,
  shouldUseVisionForLargeScannedPdf,
} from './visionChunking';

export const VISION_MODEL_TIMEOUT_MS = 45_000;

/** Anonymous UID for the gateway queue: stable per member, not reversible to the account. */
export async function anonymousUid(env: any, userId: string): Promise<string> {
  const secret = String(env?.COSMO_USERREF_SECRET || '').trim();
  return secret ? memberRef(secret, userId) : anonymousConversationRef(userId, 'extract-normalize');
}
export const AI_TEXT_FALLBACKS = ['mercury-3'];
export const AI_VISION_FALLBACKS = ['cohere/command-a-plus'];

export function extractBalancedJson(text: string, start: number): string | null {
  const opening = text[start];
  if (opening !== '{' && opening !== '[') return null;
  const stack = [opening];
  let quoted = false;
  let escaped = false;
  for (let index = start + 1; index < text.length; index += 1) {
    const char = text[index];
    if (quoted) {
      if (escaped) escaped = false;
      else if (char === '\\') escaped = true;
      else if (char === '"') quoted = false;
      continue;
    }
    if (char === '"') { quoted = true; continue; }
    if (char === '{' || char === '[') stack.push(char);
    else if (char === '}' || char === ']') {
      const expected = char === '}' ? '{' : '[';
      if (stack.at(-1) !== expected) return null;
      stack.pop();
      if (!stack.length) return text.slice(start, index + 1);
    }
  }
  return null;
}

export function parseJson(text: string): any {
  const raw = String(text || '').trim();
  const candidates = [
    raw.replace(/^```(?:json)?\s*/i, '').replace(/\s*```$/i, '').trim(),
    raw,
  ];
  for (const candidate of candidates) {
    try { return JSON.parse(candidate); } catch { /* try an embedded response */ }
    const starts = [candidate.indexOf('{'), candidate.indexOf('[')].filter(index => index >= 0).sort((a, b) => a - b);
    for (const start of starts) {
      const embedded = extractBalancedJson(candidate, start);
      if (!embedded) continue;
      try { return JSON.parse(embedded); } catch { /* try a trailing-comma repair */ }
      try { return JSON.parse(embedded.replace(/,\s*([}\]])/g, '$1')); } catch { /* try essay key repair */ }
      try {
        return JSON.parse(embedded
          .replace(/([{,]\s*)([A-Za-z_][A-Za-z0-9_]*)"\s*:/g, '$1"$2":')
          .replace(/"number"\s*:\s*(\d+)[A-Za-z]+(?=\s*[,}])/g, '"number":$1')
          .replace(/,\s*([}\]])/g, '$1'));
      } catch { /* continue */ }
    }
  }
  throw new Error('AI returned invalid JSON.');
}

export async function callAiWithFallback(
  env: ExtractionJobEnv,
  messages: any[],
  _models: string[],
  options?: { maxTokens?: number; temperature?: number; timeoutMs?: number; maxAttempts?: number; deadlineAt?: number; validateResponse?: (text: string) => void; forceGeminiFirst?: boolean; noReasoning?: boolean; jsonMode?: boolean },
): Promise<{ text: string; model: string }> {
  // Personal mode: every caller of this fallback is carrying member file
  // material (vision transcription or generation). It never reaches an
  // external provider; the gateway job is the only reader/writer.
  if (personalMuseMode(env as any)) throw personalFileGatewayUnavailableError();
  const requestOptions = {
    max_tokens: options?.maxTokens,
    temperature: options?.temperature,
    timeoutMs: options?.timeoutMs ?? VISION_MODEL_TIMEOUT_MS,
    maxAttempts: options?.maxAttempts,
    deadlineAt: options?.deadlineAt,
    reasoning_effort: 'low' as const,
    preferInception: true,
    forceGeminiFirst: options?.forceGeminiFirst,
    noReasoning: options?.noReasoning,
    ...(options?.jsonMode ? { response_format: { type: 'json_object' as const } } : {}),
    validateResponse: options?.validateResponse ?? (text => { parseJson(text); }),
  };
  let lastError: unknown;
  for (let attempt = 0; attempt < 2; attempt += 1) {
    try {
      const result = await generateWithProviderChain(env as any, messages, requestOptions);
      return { text: result.text, model: `${result.provider}/${result.model}` };
    } catch (error) {
      lastError = error;
      const message = String(error instanceof Error ? error.message : error);
      const transient = /429|503|502|504|overload|rate limit|busy|timeout|timed out|unavailable/i.test(message);
      if (!transient || attempt === 1 || (options?.deadlineAt && options.deadlineAt - Date.now() < 20_000)) throw error;
      await new Promise(resolve => setTimeout(resolve, 5_000));
    }
  }
  throw lastError instanceof Error ? lastError : new Error('AI provider failed');
}

export async function extractPdfVision(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number, questionCount: number) => Promise<void>,
): Promise<{ title: string; description: string; questions: any[]; provider: string; chunks: number }> {
  if (personalMuseMode(env as any)) throw scannedOcrUnavailableError();
  const pdf = await PDFDocument.load(source);
  const plan = selectVisionChunkPlan(pdf.getPageCount(), source.byteLength, hasProviderKeys(env, 'xkiro'));
  const chunkSize = plan.pageCountPerChunk;
  const chunks: string[] = [];
  for (let start = 0; start < pdf.getPageCount(); start += chunkSize) {
    const chunkDocument = await PDFDocument.create();
    const end = Math.min(start + chunkSize, pdf.getPageCount());
    const pages = await chunkDocument.copyPages(pdf, Array.from({ length: end - start }, (_, offset) => start + offset));
    pages.forEach(page => chunkDocument.addPage(page));
    chunks.push(base64FromBytes(new Uint8Array(await chunkDocument.save())));
  }

  // The pages are transcribed, not asked for questions. The prompt says "Return text only" and tells the
  // reader to keep the tick marks that show the correct answer, and the analyser downstream needs exactly
  // that; asking the same call for quiz JSON made the two halves of this function contradict each other,
  // so every provider answered with text the JSON check refused and the whole vision path could not
  // succeed. The transcription is then read by the same text path a .txt or a .docx goes through.
  const transcriptions: string[] = [];
  // Transcription cache by content hash (isolate-local, within retention):
  // re-running the same file never re-reads its pages.
  const cache = (globalThis as any).__visionTranscriptionCache ||= new Map<string, string>();
  const providers = new Set<string>();
  const concurrency = job.extraction_mode === 'generate' ? Math.min(5, Math.max(plan.concurrency, chunks.length)) : plan.concurrency;
  let processed = 0;
  for (let start = 0; start < chunks.length; start += concurrency) {
    const batch = chunks.slice(start, start + concurrency);
    const results = await Promise.all(batch.map(async (fileBase64, offset) => {
      const cacheKey = `${fileBase64.length}:${fileBase64.slice(0, 64)}:${fileBase64.slice(-64)}`;
      const cached = job.extraction_mode === 'generate' ? cache.get(cacheKey) : undefined;
      if (cached) return { model: 'vision-cache', text: cached };
      const request = await callAiWithFallback(env, [{
        role: 'user',
        content: [
          { type: 'text', text: documentVisionPrompt(job) },
          { type: 'file', file: { filename: `pages-${start + offset + 1}.pdf`, file_data: `data:application/pdf;base64,${fileBase64}` } },
        ],
      }], AI_VISION_FALLBACKS, { timeoutMs: job.extraction_mode === 'generate' ? 30_000 : undefined, maxAttempts: job.extraction_mode === 'generate' ? 2 : undefined, validateResponse: text => {
        if (!String(text || '').trim()) throw new Error('The vision reader returned no text for these pages.');
      } });
      if (job.extraction_mode === 'generate' && String(request.text || '').trim()) cache.set(cacheKey, String(request.text || ''));
      return { model: request.model, text: String(request.text || '') };
    }));
    for (const result of results) {
      providers.add(result.model);
      transcriptions.push(result.text);
      processed += 1;
      await onProgress(processed, chunks.length, 0);
    }
  }
  const transcription = transcriptions.join('\n\n').trim();
  // No transcription is an unreadable file, not a file without questions:
  // generation never needed existing questions, so it must not say so.
  if (!transcription) throw unreadableFileError('vision transcription was empty');
  // Which text path the transcription goes through follows the job's own mode, exactly as a .txt or a .docx
  // would. A literal run copies what the paper says and reads its key; a composing run has to WRITE
  // questions and their answers, and only the composing prompt asks for an answer key and checks it. Sent
  // through the literal path, a composing run came back with every correctIndex -1 and no answer text at
  // all - three questions a member cannot mark, which is the one failure worth more than a dead end.
  const extracted = job.extraction_mode === 'generate'
    ? await generateQuestionsFromText(transcription, job, env, onProgress)
    : await extractQuestionsFromText(transcription, env, job.custom_instruction || undefined, async progress => {
        await onProgress(progress.processed, progress.total, progress.questionsExtracted);
      }, { uid: await anonymousUid(env, job.user_id) });
  const finalQuestions = applyRequestedQuestionCount(extracted.questions, job.extraction_mode, job.requested_question_count);
  if (!finalQuestions.length) {
    throw job.extraction_mode === 'generate'
      ? generationFailedError('vision transcription produced no generated questions')
      : new Error('The document did not contain any valid questions.');
  }
  return {
    title: chooseQuizTitle(extracted.title, job.source_file_name, transcription),
    description: extracted.description?.trim() || (job.extraction_mode === 'generate'
      ? `أسئلة مولدة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`
      : `أسئلة مستخرجة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`),
    questions: finalQuestions,
    provider: [...providers, extracted.provider].filter(Boolean).join(', '),
    chunks: chunks.length,
  };
}

// About one question for every 350 characters of real text, so a long file is covered section by section.

/**
 * Second pass over one section's generated questions: a separate call judges each claimed answer
 * against the source text alone. Fail-soft by design: a provider error, a timeout or an unreadable
 * reply returns the questions untouched, because an unavailable auditor must never cost the student
 * a quiz.
 *
 * OFF unless a deployment asks for it: only EXTRACTION_ANSWER_AUDIT=1 (or "on") turns it on. It used to
 * be the other way round - on unless the variable said '0' - so a deployment that never set the variable
 * spent a model call per section without anyone choosing to, and the four extraction-job tests drifted
 * into asserting the audit's request instead of the generation one.
 */
export async function auditGeneratedSection(
  env: ExtractionJobEnv,
  sourceChunk: string,
  questions: any[],
): Promise<{ questions: any[]; confirmed: number; corrected: number; dropped: number; flagged: number; ran: boolean }> {
  const untouched = { questions, confirmed: 0, corrected: 0, dropped: 0, flagged: 0, ran: false };
  // The audit prompt carries the member's source chunk: external in
  // personal mode, so it simply does not run there.
  if (personalMuseMode(env as any)) return untouched;
  const auditSwitch = String((env as unknown as Record<string, unknown>).EXTRACTION_ANSWER_AUDIT ?? '').trim().toLowerCase();
  if (auditSwitch !== '1' && auditSwitch !== 'on' && auditSwitch !== 'true') return untouched;
  if (!auditableQuestions(questions).length) return untouched;
  try {
    const result = await generateWithProviderChain(env as any, [{ role: 'user', content: buildAuditPrompt(sourceChunk, questions) }], {
      max_tokens: Math.min(6_000, 600 + questions.length * 40),
      temperature: 0,
      timeoutMs: 30_000,
      reasoning_effort: 'medium',
      preferInception: true,
      validateResponse: text => { if (!parseAuditVerdicts(parseJson(text)).length) throw new Error('Audit reply had no usable verdicts.'); },
    });
    const outcome = applyAuditVerdicts(questions, parseAuditVerdicts(parseJson(result.text)));
    return { ...outcome, ran: true };
  } catch (error) {
    console.warn('Answer audit skipped; keeping the generated answers as they are.', error);
    return untouched;
  }
}

/** Spread sample of a long material capped at maxChars (head/middle/tail),
 * so a top-up prompt never re-sends a whole 40-80k file to one agent job. */
export function sampleMaterial(text: string, maxChars: number): string {
  if (text.length <= maxChars) return text;
  const third = Math.floor(maxChars / 3);
  const mid = Math.floor(text.length / 2 - third / 2);
  return [text.slice(0, third), text.slice(mid, mid + third), text.slice(text.length - third)].join('\n...\n');
}

/** Same repeat rule as the browser (normalizeQuestionText). A looser key here lets two stems through that the
 * browser then merges, leaving the set one short and failing the whole run after the server said success. */
export function stemDedupeKey(text: unknown): string {
  return String(text ?? '')
    .replace(/^\s*(?:\(\s*(?:\d{1,3}|[\u0660-\u0669\u06F0-\u06F9]{1,3}|[ivxlcdm]{1,6}|[A-Za-z\u0621-\u064A])\s*\)|(?:\d{1,3}|[\u0660-\u0669\u06F0-\u06F9]{1,3}|[ivxlcdm]{1,6})\s*[).:\-\u2013\u2014](?![\d\u0660-\u0669\u06F0-\u06F9]))\s*/iu, '')
    .replace(/[\u064B-\u0652\u0670\u0640]/g, '')
    .replace(/[\u0623\u0625\u0622]/g, '\u0627')
    .replace(/\u0649/g, '\u064A')
    .replace(/\u0629/g, '\u0647')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()
    .toLowerCase();
}

export async function generateQuestionsFromText(
  text: string,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number, questionCount: number) => Promise<void>,
  options: { deadlineAt?: number } = {},
): Promise<{ title: string; description: string; questions: any[]; provider: string; chunks: number; sourceQuestionCount?: number; duplicateQuestions?: string[]; rawCount?: number; dropReasons?: Record<string, number> }> {
  const personal = personalMuseMode(env as any);
  const deadlineAt = options.deadlineAt ?? (Date.now() + (personal ? 570_000 : (Number(job.requested_question_count) || 30) <= 5 ? 240_000 : (Number(job.requested_question_count) || 30) <= 20 ? 420_000 : 540_000));
  // Generation is separated from extraction (2026-12-28): this pipeline only
  // WRITES new questions from the material. A numbered question bank in
  // generate mode is material to write from, never a set to copy out — copying
  // existing questions is the literal extraction pipeline's job alone. Zero
  // existing questions is the normal case here, not a failure; the only
  // content gate is whether there is material to write from at all.
  if (text.trim().length < 120) {
    throw noMaterialError(`only ${text.trim().length} characters of material`);
  }
  const automaticCount = generatedQuestionTarget(text.length);
  const requestedCount = Number(job.requested_question_count) > 0
    ? Math.min(600, Number(job.requested_question_count))
    : automaticCount;
  // Large explicit requests must also cover the whole source. Sending 100/200
  // questions in one prompt commonly reaches the model output limit and makes
  // the whole job fail, so split the source and assign a proportional target
  // to every section.
  const sourceChunks: string[] = [];
  // Small exact requests read the whole material in one agent call: chunking
  // a lecture for 5 questions produced per-chunk fragments and overshoot.
  // One agent job gets at most ~12k chars of material. A 33k-char lecture
  // sent whole for 5 TF questions (2026-12-29 retest) timed out at 95% and
  // a large Sections file was refused outright: prompt size, not the file,
  // was the failure. Chunking by material as well as count keeps every
  // prompt inside what providers accept quickly.
  const MATERIAL_PER_JOB = 8_000; // ~2.5k prompt tokens: parallel chunks stay under Groq 8k TPM
  // Personal Muse reads the whole material itself: ONE gateway job with the
  // exact requested count (manual 5 was split 3+2 by material size, each
  // split another wake cycle, and the UI failed incomplete). Material is
  // spread-sampled across the file, capped well inside Muse's context.
  const singleCall = personal ? requestedCount <= 30 : requestedCount <= 10 && text.length <= MATERIAL_PER_JOB;
  // Keep bank sections small enough for a complete JSON response. The overlap
  // protects questions whose options/answer appear at a section boundary;
  // the merge fingerprint below removes the repeated copy.
  const automaticChunkSize = 7_000;
  const automaticOverlap = 800;
  // One agent job reliably returns at most ~10 complete questions with
  // explanations; larger requests (manual 20/50/100/500, auto up to 30)
  // split the material into enough sections that no chunk target exceeds
  // 10, instead of one oversized reply that truncates and fails the file.
  const chunksForCount = Math.ceil(requestedCount / 5); // 5/chunk measured reliable; 7-10 TF+essay timed out
  const chunksForMaterial = Math.ceil(text.length / MATERIAL_PER_JOB);
  const chunkCount = singleCall ? 1 : Math.max(chunksForCount, chunksForMaterial);
  if (chunkCount <= 1) {
    sourceChunks.push(personal ? sampleMaterial(text, 48_000) : text);
  } else {
    const sliceSize = Math.ceil(text.length / chunkCount);
    for (let i = 0; i < chunkCount; i += 1) {
      const start = Math.max(0, i * sliceSize - (i ? automaticOverlap : 0));
      const end = Math.min(text.length, (i + 1) * sliceSize);
      if (end > start) sourceChunks.push(text.slice(start, end));
    }
  }
  const totalChunks = Math.max(1, sourceChunks.length);
  // Even targets: chunks are equal slices (plus overlap), so proportional
  // targets only encoded the overlap and produced 4/5/5/5/5/6 for auto-30.
  const chunkTargets: Array<number | null> = sourceChunks.map((_, index) =>
    requestedCount < sourceChunks.length
      ? Math.floor((index + 1) * requestedCount / sourceChunks.length) - Math.floor(index * requestedCount / sourceChunks.length)
      : Math.floor(requestedCount / sourceChunks.length) + (index < requestedCount % sourceChunks.length ? 1 : 0));
  const chunkQuotas = requestedCount
    ? distributeQuota(typeQuota(requestedCount, parseAllowedQuestionTypes(job.custom_instruction) as any), chunkTargets.map(t => t || 0))
    : chunkTargets.map(() => undefined);
  const messages = [{
    role: 'system',
    content: 'أنت محرك توليد أسئلة جديدة من مادة مصدرية. اكتب أسئلة جديدة من المعلومات الموجودة في المادة فقط؛ لا تنسخ أسئلة موجودة أصلًا في الملف ولا تدّعِ أن سؤالًا مولّدًا جاء من الملف. لا تعتمد على كلام المستخدم خارج المصدر ولا على اسم الملف. أعد JSON فقط دون مقدمة أو Markdown، مع رقم السؤال ثم نصه ثم الاختيارات ثم الإجابة الصحيحة ثم الشرح.',
  }];
  let lastError: unknown;
  // No marker = all three types (parseAllowedQuestionTypes' own default).
  // Defaulting to mcq-only here silently rewrote a member's type selection
  // whenever any client forgot the marker (root audit 2026-12-29).
  const allowedTypes = parseAllowedQuestionTypes(job.custom_instruction);
  const allQuestions: any[] = [];
  let rawCount = 0;
  const dropReasons: Record<string, number> = {};
  const seen = new Set<string>();
  const providers = new Set<string>();
  // The choke point for every title this pipeline produces: a line of the paper is never a title.
  let title = finalizeQuizTitle('', job.source_file_name, text);
  let description = `أسئلة مولدة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`;

  // Text extraction uses one provider. Serializing sections avoids sending a
  // burst of large JSON requests that the provider rejects as overloaded.
  const concurrency = requestedCount >= 20 ? 4 : 2; // manual-20: 4 chunks one wave (2 waves starved top-up deadline); auto-30: 6 chunks, 2 waves of 3 // Gemini-first text chain (2026-12-29): auto-30 in 6 chunks of 5 needs 2 waves, not 3, or the stream dies before completion log
  for (let start = 0; start < sourceChunks.length; start += concurrency) {
    const batch = sourceChunks.slice(start, start + concurrency)
      .map((sourceChunk, offset) => ({ sourceChunk, chunkIndex: start + offset }))
      .filter(({ chunkIndex }) => (chunkTargets[chunkIndex] || 0) > 0);
    const results = await Promise.all(batch.map(async ({ sourceChunk, chunkIndex }, batchOffset) => {
      if (batchOffset) await new Promise(r => setTimeout(r, batchOffset * 600)); // stagger burst
      const chunkTarget = chunkTargets[chunkIndex] || null;
      const chunkMessages = [
        messages[0],
        { role: 'user', content: `${generatePrompt(chunkTarget, job.custom_instruction, stripInternalMarkers(sourceChunk))}\n\nمحتوى الملف المصدر — الجزء الحالي '(ولّد أسئلة جديدة من نقاط هذا الجزء)':\n${stripInternalMarkers(sourceChunk)}` },
      ];
      let chunkError: unknown;
      try {
        // Generation runs through the gateway queue first (request_id +
        // gateway_id + anonymous UID, isolated worker, deterministic
        // validation on return). Any gateway failure falls back to the
        // direct provider chain below; the member is never left with a
        // silent partial result.
        try {
          const gateway = await generateChunkViaGateway(env as any, {
            material: stripInternalMarkers(sourceChunk),
            count: chunkTarget || 10,
            uid: await anonymousUid(env, job.user_id),
            chunkIndex,
            chunkTotal: sourceChunks.length,
            allowedTypes,
            exactQuota: chunkQuotas[chunkIndex],
            customInstruction: job.custom_instruction,
            deadlineAt,
          });
          if (gateway.questions.length) {
            return {
              response: { model: gateway.provider },
              quiz: { title: gateway.title, description: gateway.description },
              questions: gateway.questions,
              rawCount: gateway.rawCount || gateway.questions.length,
              dropReasons: gateway.dropReasons || {},
            };
          }
        } catch (gatewayError) {
          // Small exact file job: the agent already had its job + correction.
          // Walking the direct chain here is what made members wait ~98s and
          // still get zero; fail honestly and fast instead.
          if (personal || (singleCall && gatewayNormalizeConfigured(env as any))) throw gatewayError;
          console.warn('Gateway generation failed; falling back to the direct provider chain.', gatewayError);
        }
        const response = await callAiWithFallback(env, chunkMessages, AI_TEXT_FALLBACKS, {
          // An Arabic question with four options and an explanation needs roughly 350-450 tokens; a smaller budget cut the JSON short and lost most of a section's questions.
          maxTokens: chunkTarget ? Math.min(12_000, Math.max(4_000, chunkTarget * 700 + 800)) : 8_000,
          // A copy job wants the least imagination the provider will allow: 0.1, not 0, because some providers treat
          // 0 as "unset". Only a composing run, which writes its own questions, keeps 0.2.
          temperature: job.extraction_mode === 'generate' ? 0.2 : 0.1,
          timeoutMs: 25_000,
          maxAttempts: 5,
          deadlineAt,
          forceGeminiFirst: true,
          noReasoning: true,
          jsonMode: true,
          validateResponse: text => {
            const quiz = parseJson(text);
            const questions = validateGeneratedQuestions(normalizeQuestions(quiz, allowedTypes));
            if (!questions.length) throw new Error('The document section did not contain valid generated questions.');
          },
        });
        const quiz = parseJson(response.text);
        let verifiedQuestions = validateGeneratedQuestions(normalizeQuestions(quiz, allowedTypes));
        // Generated questions get the independent check against the source text.
        {
          const audit = await auditGeneratedSection(env, sourceChunk, verifiedQuestions);
          if (audit.ran && audit.questions.length) verifiedQuestions = audit.questions;
        }
        if (!verifiedQuestions.length) throw new Error('The document section did not contain valid generated questions.');
        return { response, quiz, questions: verifiedQuestions, rawCount: verifiedQuestions.length, dropReasons: {} as Record<string, number> };
      } catch (error) {
        chunkError = error;
        console.warn('Text generation section failed after all configured providers were tried.', error);
        throw chunkError instanceof Error ? chunkError : new Error('All text generation providers failed for this section.');
      }
    }).map(promise => promise.catch(error => ({ error }))));

    for (const [resultIndex, result] of results.entries()) {
      if ('error' in result) {
        lastError = result.error;
      } else {
        rawCount += result.rawCount || result.questions.length;
        for (const [k, v] of Object.entries(result.dropReasons || {})) dropReasons[k] = (dropReasons[k] || 0) + v;
        providers.add(result.response.model);
        title = chooseQuizTitle(result.quiz?.title, job.source_file_name, text);
        if (typeof result.quiz?.description === 'string' && result.quiz.description.trim()
          && result.quiz.description.trim().length <= 240
          && !text.includes(result.quiz.description.trim())) description = result.quiz.description.trim();
        const sourceSectionId = `source-section-${(batch[resultIndex]?.chunkIndex ?? 0) + 1}`;
        for (const question of result.questions) {
          const sourceGroundedQuestion = {
            ...question,
            answerSource: question.answerSource || 'generated',
            reviewRequired: question.reviewRequired === true ? true : false,
            coverageId: question.coverageId || sourceSectionId,
          };
          const key = stemDedupeKey(sourceGroundedQuestion.text);
          if (key && !seen.has(key)) {
            seen.add(key);
            allQuestions.push(sourceGroundedQuestion);
          }
        }
      }
      await onProgress(Math.min(start + results.length, totalChunks), totalChunks, allQuestions.length);
    }
  }

  if (!allQuestions.length) {
    // Name the real failure: a provider refusal is a refusal (and the error
    // job is refunded), anything else is generation not completing. Neither
    // is "the file had no questions" — this pipeline never looked for any.
    if (lastError instanceof FileJobError) throw lastError;
    if (isProviderRefusal(lastError)) {
      throw providerRefusalError(lastError instanceof Error ? lastError.message : String(lastError));
    }
    throw generationFailedError(lastError instanceof Error ? lastError.message : 'no section produced a valid question');
  }
  // Exact count: one top-up agent call for any shortfall, avoiding stems
  // already produced. Still short after that is an honest failure below
  // only when nothing valid exists; a partial set is returned as-is rather
  // than padded with fragments.
  // Enforce exact type quota before top-up: drop surplus-type rows so the
  // top-up fills the missing types (20 TF+essay must end 10/10, not 12/8).
  {
    const fullQuota = typeQuota(requestedCount, allowedTypes as any);
    const keptPerType: Record<string, number> = { mcq: 0, tf: 0, essay: 0 };
    for (let i = allQuestions.length - 1; i >= 0; i -= 1) {
      const t = allQuestions[i].type;
      keptPerType[t] = (keptPerType[t] || 0) + 1;
      if (keptPerType[t] > (fullQuota as any)[t]) allQuestions.splice(i, 1);
    }
  }
  for (let topUpRound = 0; topUpRound < (personal ? 1 : 8) && allQuestions.length < requestedCount && !isPlatformLimit(lastError) && deadlineAt - Date.now() > (personal ? 120_000 : 15_000); topUpRound += 1) {
    try {
      const missing = Math.min(5, requestedCount - allQuestions.length);
      const fullQuota = typeQuota(requestedCount, allowedTypes as any);
      const have: Record<string, number> = { mcq: 0, tf: 0, essay: 0 };
      allQuestions.forEach(q => { have[q.type] = (have[q.type] || 0) + 1; });
      const neededQuota = { mcq: Math.max(0, fullQuota.mcq - have.mcq), tf: Math.max(0, fullQuota.tf - have.tf), essay: Math.max(0, fullQuota.essay - have.essay) };
      // Scale needed quota down to this round's missing cap, keeping types.
      let quotaSum = neededQuota.mcq + neededQuota.tf + neededQuota.essay;
      while (quotaSum > missing) { const t = (['essay','tf','mcq'] as const).find(k => neededQuota[k] > 0)!; neededQuota[t] -= 1; quotaSum -= 1; }
      // 29/30: asking for exactly 1 repeatedly returned a duplicate stem
      // that dedupe rejected. Ask for extra candidates of the needed types
      // and merge only the shortfall.
      const candidateCount = missing <= 3 ? Math.min(5, missing + 2) : missing;
      const candidateQuota = { mcq: neededQuota.mcq, tf: neededQuota.tf, essay: neededQuota.essay };
      { let sum = candidateQuota.mcq + candidateQuota.tf + candidateQuota.essay;
        const order = (['essay','tf','mcq'] as const).filter(k => neededQuota[k] > 0);
        let i = 0; while (sum < candidateCount && order.length) { candidateQuota[order[i % order.length]] += 1; sum += 1; i += 1; } }
      const rotateAt = text.length > 8_000 ? Math.floor((topUpRound * 2_667) % Math.max(1, text.length - 8_000)) : 0;
      const gateway = await generateChunkViaGateway(env as any, {
        material: stripInternalMarkers(text.length > 8_000 ? text.slice(rotateAt, rotateAt + 8_000) : sampleMaterial(text, 8_000)),
        count: candidateCount,
        exactQuota: candidateQuota,
        uid: await anonymousUid(env, job.user_id),
        chunkIndex: sourceChunks.length + topUpRound,
        chunkTotal: sourceChunks.length + 1,
        allowedTypes,
        customInstruction: `${job.custom_instruction || ''}\nDo not repeat these stems: ${allQuestions.map(q => q.text).join(' | ').slice(0, 4000)}`,
        deadlineAt,
      });
      providers.add(gateway.provider);
      rawCount += gateway.rawCount || gateway.questions.length;
      for (const [k, v] of Object.entries(gateway.dropReasons || {})) dropReasons[k] = (dropReasons[k] || 0) + v;
      for (const question of gateway.questions) {
        const key = stemDedupeKey(question.text);
        if (key && !seen.has(key) && allQuestions.length < requestedCount) {
          seen.add(key);
          allQuestions.push({ ...question, answerSource: question.answerSource || 'generated', reviewRequired: false });
        }
      }
    } catch (topUpError) {
      lastError = topUpError;
      console.warn('Generation top-up round failed; retrying smaller.', topUpError);
    }
  }
  if (allQuestions.length < requestedCount) {
    throw generationFailedError(`generation returned ${allQuestions.length} valid questions of ${requestedCount} requested after top-up${lastError instanceof Error ? `; last error: ${lastError.message.slice(0, 250)}` : ''}`);
  }
  const finalQuestions = allQuestions.slice(0, requestedCount)
    .map((question, index) => ({ ...question, number: index + 1 }));
  return {
    title,
    description,
    questions: finalQuestions,
    provider: [...providers].join(', ') || 'ai-provider',
    chunks: totalChunks,
    rawCount,
    dropReasons,
    // Sections overlap, so a question seen twice here is often just the overlap. No file total is
    // stated from this path; only the kept count is reported.
  };
}

async function extractJobQuizInner(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number, questionCount: number) => Promise<void>,
): Promise<{ title: string; description: string; questions: any[]; provider: string; chunks: number; sourceQuestionCount?: number; duplicateQuestions?: string[]; warnings?: string[] }> {
  const mimeType = job.file_mime_type;
  const isLiteral = job.extraction_mode === 'literal';
  let text = '';
  // The marks a .docx carries as formatting, read once from the file's own weight and applied to the
  // rows afterwards: the paper already stated its key, so a row must never come back without it.
  let docxAnalysis: ReturnType<typeof analyseQuestionPaper> | null = null;
  // Lines with the file's bold/red marks: plain text alone loses a key stated only in formatting.
  let evidenceLines: EvidenceLine[] | null = null;

  if (mimeType === 'application/pdf') {
    const pageCount = (await PDFDocument.load(source)).getPageCount();
    if (pageCount >= LARGE_PDF_PAGE_THRESHOLD) {
      const sampledText = await samplePdfText(source, pageCount);
      if (shouldUseVisionForLargeScannedPdf(pageCount, sampledText)) {
        await onProgress(0, Math.ceil(pageCount / 5), 0);
        return extractPdfVision(source, job, env, onProgress);
      }
    }
    // A layer that exists and cannot be read is not a scan: handing the PDF on as text would give the
    // provider that same broken layer and its noise back as if it were the paper. It goes to the vision
    // path instead - the same reader a scan takes, a few pages per call, under the same page limits and
    // pacing - because this is the side that can send a page to a model. The rejection used to be thrown
    // and left to the clients: the browser could draw the pages, a phone could not, so the same file was
    // a quiz on one and a dead end on the other. The token is still logged and still reaches the member,
    // as a sentence in the quiz description rather than as a crash.
    const layer = await readPdfTextLayer(source);
    if (layer.rejected) {
      const rejection = new PdfTextLayerRejectedError(layer.reader, layer.chars);
      console.warn(`[extraction] ${rejection.message}; reading the pages as images instead.`, { jobId: job.id, pages: pageCount });
      const vision = await extractPdfVision(source, job, env, onProgress);
      // The notice is a warning on the job, not part of the quiz: a sentence in the description would
      // outlive the extraction and follow the quiz wherever it is listed. Clients render this list in
      // their own banner; the description stays the document's own.
      return { ...vision, warnings: [pdfTextLayerRejectedMessage(layer.chars).ar] };
    }
    text = layer.text;
    if (isLiteral && text.trim().length > 40) {
      evidenceLines = (await readPdfEvidenceLayer(source).catch(() => null))?.lines || null;
    }
    if (text.trim().length > 40) {
      // Generation reads the material and writes new questions from it. A
      // readable text layer IS the material — a table layout, an answer-key
      // column or a bank of existing questions is an extraction concern and
      // must not reroute generation through the vision reader, and a
      // generation failure must surface as itself, never be swallowed as a
      // "table parser" hiccup and retried blind.
      if (!isLiteral) return generateQuestionsFromText(text, job, env, onProgress);
      try {
        const hasStructuredTableSignal = shouldAttemptStructuredTableExtraction(text);

        // Literal extraction must remain lossless and deterministic for text-based
        // question banks. A layout signal alone is not enough reason to send a
        // readable PDF through the slower vision provider; that path previously
        // left this 20-page MCQ bank stuck at the initial 8% stage.
        const result = await extractQuestionsFromText(text, env, job.custom_instruction || undefined, async progress => {
          await onProgress(progress.processed, progress.total, progress.questionsExtracted);
        }, { uid: await anonymousUid(env, job.user_id), evidenceLines });
        if (result.questions.length > 0 || !hasStructuredTableSignal) {
          return {
            ...result,
            questions: applyRequestedQuestionCount(result.questions, job.extraction_mode, job.requested_question_count),
            title: chooseQuizTitle(result.title, job.source_file_name, text),
            description: result.description?.trim() || `أسئلة مستخرجة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`,
          };
        }

        // Tables are layout-dependent. Do not trust coordinate/text parsing as
        // the source of truth because merged cells, RTL columns, and scanned
        // cells can silently reorder questions and answers. Send the complete
        // PDF through the xKiro vision path so the table is read visually.
        return extractPdfVision(source, job, env, onProgress);
      } catch (error) {
        console.warn('PDF table parser unavailable; continuing with the configured extraction mode.', error);
      }
      const result = await extractQuestionsFromText(text, env, job.custom_instruction || undefined, async progress => {
        await onProgress(progress.processed, progress.total, progress.questionsExtracted);
      }, { uid: await anonymousUid(env, job.user_id), evidenceLines });
      return {
        ...result,
        questions: applyRequestedQuestionCount(result.questions, job.extraction_mode, job.requested_question_count),
        title: chooseQuizTitle(result.title, job.source_file_name, text),
        description: result.description?.trim() || `أسئلة مستخرجة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`,
      };
    }
    return extractPdfVision(source, job, env, onProgress);
  }

  if (mimeType.includes('wordprocessingml') || mimeType.includes('msword')) {
    const wordDocument = new Uint8Array(source.byteLength);
    wordDocument.set(source);
    // The document's own formatting, not just its words: a solved paper that arrives as .docx marks its
    // answer by making that option bold, and plain text throws the mark away, so the row came back with
    // no answer at all. The lines are read with their weight and the analyser settles the marked option.
    const docxLines = await readDocxLines(wordDocument.buffer);
    if (docxLines.length) {
      text = docxLines.map(line => line.text).join('\n');
      docxAnalysis = analyseQuestionPaper(docxLines);
      evidenceLines = docxLines;
    } else {
      const result = await mammoth.extractRawText({ arrayBuffer: wordDocument.buffer });
      text = result.value;
    }
  } else if (mimeType.includes('spreadsheetml') || mimeType.includes('ms-excel')) {
    text = await extractExcelText(source);
  } else if (mimeType === 'text/plain' || mimeType === 'text/markdown') {
    text = new TextDecoder().decode(source);
  } else if (mimeType.includes('presentationml') || mimeType.includes('powerpoint')) {
    text = await extractPowerPointText(source);
  }
  if (text.trim()) {
    if (isLiteral) {
      const result = await extractQuestionsFromText(text, env, job.custom_instruction || undefined, async progress => {
        await onProgress(progress.processed, progress.total, progress.questionsExtracted);
      }, { uid: await anonymousUid(env, job.user_id), evidenceLines });
      const counted = applyRequestedQuestionCount(result.questions, job.extraction_mode, job.requested_question_count);
      const marked = applyMarkedAnswers(counted, docxAnalysis);
      return {
        ...result,
        questions: marked.questions,
        ...(marked.fromMark ? { answersFromMark: marked.fromMark, answersOverriddenByMark: marked.overridden } : {}),
        title: chooseQuizTitle(result.title, job.source_file_name, text),
        description: result.description?.trim() || `أسئلة مستخرجة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`,
      };
    }

    // Generated answers stand on the generation validation alone. The
    // document's bold/red marks are evidence for questions already in the
    // file — extraction evidence — and must never override a generated
    // question's answer.
    return generateQuestionsFromText(text, job, env, onProgress);
  }

  // A document whose text could not be read at all is unreadable, not a
  // picture to guess from: sending a .docx/.txt payload as an image only
  // manufactures a refusal or invented questions. Images keep the vision
  // path below, which is the one reader that can actually see them.
  if (!mimeType.startsWith('image/') && !mimeType.includes('powerpoint') && !mimeType.includes('presentationml')) {
    throw unreadableFileError(`no text could be read from ${mimeType}`);
  }

  if (personalMuseMode(env as any)) throw scannedOcrUnavailableError();
  const prompt = isLiteral
    ? extractionPrompt(job.custom_instruction, text)
    : generatePrompt(null, job.custom_instruction);
  const base64 = base64FromBytes(source);
  const content = mimeType === 'application/pdf' || mimeType.includes('powerpoint')
    ? [{ type: 'text', text: prompt }, { type: 'file', file: { filename: 'uploaded-document', file_data: `data:${mimeType};base64,${base64}` } }]
    : [{ type: 'text', text: prompt }, { type: 'image_url', image_url: { url: `data:${mimeType};base64,${base64}` } }];
  const response = await callAiWithFallback(
    env,
    [{ role: 'user', content }],
    AI_VISION_FALLBACKS,
    // Reading a file is a copy job: 0.1 keeps the model literal to the page. A composing run keeps 0.2.
    { maxTokens: job.extraction_mode === 'generate' && job.requested_question_count ? 8_000 : 12_000, temperature: job.extraction_mode === 'generate' ? 0.2 : 0.1, jsonMode: true, noReasoning: job.extraction_mode === 'generate' },
  );
  const quiz = parseJson(response.text);
  const rawQuestions = normalizeQuestions(quiz, parseAllowedQuestionTypes(job.custom_instruction));
  // Generated rows keep the same answer evidence bar as the text pipeline:
  // a marked correct answer that matches an option, never an unmarked guess.
  const questions = isLiteral ? rawQuestions : validateGeneratedQuestions(rawQuestions);
  if (!questions.length) {
    throw isLiteral
      ? new Error('The document did not contain any valid questions.')
      : generationFailedError('vision generation produced no valid questions');
  }
  const finalQuestions = applyRequestedQuestionCount(questions, job.extraction_mode, job.requested_question_count);
  await onProgress(1, 1, finalQuestions.length);
  return {
    title: chooseQuizTitle(quiz?.title, job.source_file_name, text),
    description: typeof quiz?.description === 'string' && quiz.description.trim() ? quiz.description.trim() : (isLiteral
      ? `أسئلة مستخرجة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`
      : `أسئلة مولدة من محتوى ${sourceFileBaseName(job.source_file_name) || 'الملف'}.`),
    questions: finalQuestions,
    provider: response.model,
    chunks: 1,
  };
}


/**
 * The job's quiz, with each question carrying the figure printed inside it. Every PDF path
 * (text layer, vision, generate) lands here, so web and app get the same rows; a figure that
 * cannot be read or stored never costs the extraction itself.
 */
export async function extractJobQuiz(
  source: Uint8Array,
  job: ExtractionJobRow,
  env: ExtractionJobEnv,
  onProgress: (processed: number, total: number, questionCount: number) => Promise<void>,
): ReturnType<typeof extractJobQuizInner> {
  const result = await extractJobQuizInner(source, job, env, onProgress);
  if (job.file_mime_type !== 'application/pdf' || !result.questions?.length) return result;
  try {
    const { attached } = await attachPdfFigures(result.questions, source, env, job.user_id, job.id);
    if (attached) console.info('PDF figures attached to extracted questions', { jobId: job.id, attached });
  } catch (error) {
    console.warn('PDF figure attachment skipped:', error);
  }
  return result;
}
