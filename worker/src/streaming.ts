import { PDFDocument } from 'pdf-lib';
import { extractPdfTextContent, extractQuestionsFromText } from './documentExtraction';
import { selectVisionChunkPlan } from './extractionJobs';
import { generateWithProviderChain } from './providerChain';
import { extractJson } from './services/aiJsonParser';
import { fetchWithTimeout } from './services/fetchTimeout';

async function logAiPerformance(env: Env, authHeader: string, data: {
  user_id: string,
  operation: string,
  provider: string,
  model?: string,
  chunk_count?: number,
  total_pages?: number,
  status: 'success' | 'error',
  latency_ms: number,
  error_message?: string
}) {
  if (env.SUPABASE_URL.includes('placeholder')) return;
  // Same rule as services/aiLogger: the uid is already verified, the worker's own credential
  // writes the row, and a phone's Firebase token never reaches PostgREST.
  const bearer = env.SUPABASE_SERVICE_ROLE_KEY ? `Bearer ${env.SUPABASE_SERVICE_ROLE_KEY}` : authHeader;
  try {
    await fetchWithTimeout(`${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/ai_performance_logs`, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'apikey': env.SUPABASE_ANON_KEY,
        'Authorization': bearer
      },
      body: JSON.stringify(data)
    }, 5_000);
  } catch (e) {
    console.error('Logging failed', e);
  }
}

export interface Env {
  INCEPTION_API_KEY?: string;
  XKIRO_API_KEY?: string;
  SUPABASE_URL: string;
  SUPABASE_ANON_KEY: string;
  SUPABASE_SERVICE_ROLE_KEY?: string;
  ALLOWED_ORIGIN: string;
}

const VISION_MODEL_TIMEOUT_MS = 90_000;

export async function handleStreamingExtraction(
  fileBase64: string,
  mimeType: string,
  customInstruction: string | undefined,
  env: Env,
  userId: string,
  authHeader: string,
  startTime: number,
  requestOrigin: string
): Promise<Response> {
  const encoder = new TextEncoder();
  const isPdf = mimeType === 'application/pdf';

  if (!isPdf) {
    return new Response(
      encoder.encode(`data: ${JSON.stringify({ type: 'error', message: 'Streaming only supported for PDF extraction' })}\n\n`),
      { status: 400, headers: { 'Content-Type': 'text/event-stream' } }
    );
  }

  const losslessPrompt = `You are a lossless document extraction engine.
Extract EVERY question exactly as written.

Rules:
- Do not summarize or rewrite.
- Do not skip any question, including multiple choice, true/false, and essay/short answer questions.
- Preserve numbering and options (A/B/C/D) exactly.
- If a question starts on one page and continues on the next, merge it into one complete question.
- For Essay/Short answer questions, use type "essay" and leave options as an empty array [].
- Return JSON only in the following format:
{
  "title": "Quiz Title",
  "description": "Quiz Description",
  "questions": [
    {
      "number": 1,
      "text": "Question text...",
      "type": "mcq", // "mcq" | "tf" | "essay"
      "options": ["Option 1", "Option 2", ...], // empty array for essay
      "correctIndex": 0, // index of correct option, 0 for essay
      "correctAnswer": "The correct answer text",
      "explanation": "Brief explanation"
    }
  ]
}
${customInstruction ? `Additional instructions: ${customInstruction.slice(0, 1000)}` : ''}`;

  const stream = new ReadableStream({
    async start(controller) {
      const enqueue = (payload: unknown) => {
        try { controller.enqueue(encoder.encode(`data: ${JSON.stringify(payload)}\n\n`)); } catch { /* client gone */ }
      };
      const close = () => { try { controller.close(); } catch { /* already closed */ } };
      try {
        const fileData = Uint8Array.from(atob(fileBase64), c => c.charCodeAt(0));
        const pdfDoc = await PDFDocument.load(fileData);
        const pageCount = pdfDoc.getPageCount();

        // Prefer fast text extraction plus Nemotron for text-based PDFs. If the
        // PDF is scanned or the text route cannot find valid questions, keep
        // the existing vision/OCR path below as a safe fallback.
        try {
          const pdfText = await extractPdfTextContent(fileData);
          if (pdfText.trim().length > 40) {
            // Send a heartbeat before the model call so a slow provider never
            // leaves the client showing the initial 0/100 state indefinitely.
            enqueue({ type: 'init', totalChunks: Math.max(1, Math.ceil(pdfText.length / 120_000)), totalPages: pageCount });
            const result = await extractQuestionsFromText(pdfText, env, customInstruction, async progress => {
              enqueue({
                type: 'progress',
                processed: progress.processed,
                total: progress.total,
                questionsExtracted: progress.questionsExtracted,
                percentage: Math.round((progress.processed / Math.max(1, progress.total)) * 100),
              });
            });
            enqueue({ type: 'progress', processed: result.chunks, total: result.chunks, questionsExtracted: result.questions.length, percentage: 100 });
            enqueue({ type: 'complete', quiz: { title: result.title, description: result.description, questions: result.questions } });
            await logAiPerformance(env, authHeader, {
              user_id: userId,
              operation: 'extraction_text_streaming',
              provider: result.provider,
              chunk_count: result.chunks,
              total_pages: pageCount,
              status: 'success',
              latency_ms: Date.now() - startTime,
            });
            close();
            return;
          }
        } catch (textError) {
          console.warn('Text extraction route failed; continuing with PDF vision fallback:', textError);
        }

        // Keep each vision payload bounded, but adapt the page count for large
        // raster PDFs so a single queue invocation cannot exhaust its budget.
        const plan = selectVisionChunkPlan(pageCount, fileData.byteLength);
        const chunkSize = plan.pageCountPerChunk;
        const chunks: string[] = [];

        // Create chunks
        for (let i = 0; i < pageCount; i += chunkSize) {
          const newDoc = await PDFDocument.create();
          const end = Math.min(i + chunkSize, pageCount);
          const pages = await newDoc.copyPages(pdfDoc, Array.from({ length: end - i }, (_, k) => i + k));
          pages.forEach(p => newDoc.addPage(p));
          const pdfBytes = await newDoc.save();
          let binary = '';
          const bytes = new Uint8Array(pdfBytes);
          for (let j = 0; j < bytes.byteLength; j++) binary += String.fromCharCode(bytes[j]);
          chunks.push(btoa(binary));
        }

        // Send initial metadata
        enqueue({ type: 'init', totalChunks: chunks.length, totalPages: pageCount, pagesPerChunk: plan.pageCountPerChunk, concurrency: plan.concurrency });

        // Process the planned number of chunks in parallel. Results are appended
        // in batch order so question numbering remains stable while the user
        // gets frequent progress updates instead of waiting for the whole batch.
        const allQuestions: any[] = [];
        let processedChunks = 0;
        let failedChunks = 0;
        // The first real chunk failure, carried into the final error so the client shows a cause
        // instead of only "every part failed".
        let firstChunkError = '';
        const CONCURRENCY = plan.concurrency;

        for (let start = 0; start < chunks.length; start += CONCURRENCY) {
          const batch = chunks.slice(start, start + CONCURRENCY);
          const batchResults = await Promise.all(batch.map(async (chunkBase64, offset) => {
            const chunkIndex = start + offset;
            try {
              const response = await generateWithProviderChain(env as any, [
                {
                  role: 'user',
                  content: [
                    { type: 'text', text: losslessPrompt },
                    { type: 'file', file: { filename: `chunk_${chunkIndex}.pdf`, file_data: `data:application/pdf;base64,${chunkBase64}` } },
                  ],
                },
              ], { timeoutMs: VISION_MODEL_TIMEOUT_MS });
              const text = response.text;
              return { result: extractJson(text) as any, chunkIndex };
            } catch (error) {
              console.error(`Chunk ${chunkIndex} failed:`, error);
              return { result: { questions: [], error: String(error) }, chunkIndex };
            }
          }));

          for (const { result, chunkIndex } of batchResults) {
            if (result?.error) {
              failedChunks++;
              if (!firstChunkError) firstChunkError = String(result.error);
            }
            if (result?.questions && Array.isArray(result.questions)) {
              allQuestions.push(...result.questions);
            }
            processedChunks++;
            enqueue({
              type: 'progress',
              processed: processedChunks,
              total: chunks.length,
              questionsExtracted: allQuestions.length,
              percentage: Math.round((processedChunks / chunks.length) * 100),
              ...(result?.error ? { warning: `Chunk ${chunkIndex} failed but continuing` } : {}),
            });
          }
        }

        // Every chunk failing (or a read that found nothing) is an error, not
        // an empty quiz delivered as success; a partial read says so on the
        // final event too, not only on a progress event the client may drop.
        if (!allQuestions.length) {
          throw new Error(failedChunks
            ? `Extraction failed for every part of the document. Please retry.${firstChunkError ? ` (السبب: ${firstChunkError.slice(0, 300)})` : ''}`
            : 'The document did not contain any valid questions.');
        }
        const finalQuiz = {
          title: 'Extracted Quiz',
          description: '',
          questions: allQuestions,
        };
        enqueue({
          type: 'complete',
          quiz: finalQuiz,
          ...(failedChunks ? { warning: `${failedChunks} of ${chunks.length} parts could not be read; some questions may be missing.` } : {}),
        });

        // Log performance
        await logAiPerformance(env, authHeader, {
          user_id: userId,
          operation: 'extraction_streaming',
          provider: 'xkiro',
          chunk_count: chunks.length,
          total_pages: pageCount,
          status: failedChunks ? 'error' : 'success',
          latency_ms: Date.now() - startTime,
          ...(failedChunks ? { error_message: `${failedChunks} of ${chunks.length} vision chunks failed` } : {}),
        });

        close();
      } catch (error) {
        enqueue({ type: 'error', message: error instanceof Error ? error.message : String(error) });
        
        await logAiPerformance(env, authHeader, {
          user_id: userId,
          operation: 'extraction_streaming',
          provider: 'xkiro',
          status: 'error',
          latency_ms: Date.now() - startTime,
          error_message: String(error)
        });

        close();
      }
    },
  });

  const primaryOrigin = 'https://quiz-space.live';
  const allowedOrigins = [
    ...env.ALLOWED_ORIGIN
      .split(',')
      .map(value => value.trim())
      .filter(value => value && !/(^|\.)github\.io(?:\/|$)/i.test(value)),
    primaryOrigin,
    'https://www.quiz-space.live',
    'https://quiz-space-app.pages.dev',
  ];
  const responseHeaders: HeadersInit = {
    'Content-Type': 'text/event-stream',
    'Cache-Control': 'no-cache',
    'Connection': 'keep-alive',
    'Access-Control-Allow-Origin': allowedOrigins.includes(requestOrigin) ? requestOrigin : primaryOrigin,
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-QS-Device-Id, X-QS-Device-Token',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
    'X-Content-Type-Options': 'nosniff',
  };

  return new Response(stream, { headers: responseHeaders });
}
