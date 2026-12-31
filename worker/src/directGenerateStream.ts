/**
 * Synchronous streaming generate-from-file (2026-12-29): upload -> server
 * reads -> gateway agent -> questions return in the SAME response as SSE
 * progress + a final complete event. No extraction_jobs row, no polling,
 * no resume — that architecture stalled at 55% with no admin log entry.
 * Extraction jobs remain for literal extraction only.
 * Every attempt writes one ai_performance_logs row (success or error).
 */
import { directGenerateFromFile } from './extraction/directGenerate';
import { FileJobError } from './extraction/fileJobErrors';
import { logAiPerformance, safeAiErrorMessage } from './services/aiLogger';
import { downloadSourceFile, deleteSourceFile, isSafeStoragePath } from './extraction/storage';
import { isPlatformLimit } from './extraction/gatewayNormalize';
import type { Env } from './platform';

export interface DirectGenerateStreamInput {
  /** Temp-storage path of the uploaded file (owner design); base64 only for tests/legacy. */
  fileStoragePath?: string;
  fileBase64?: string;
  mimeType: string;
  amount: number;
  customInstruction?: string;
  sourceFileName?: string;
  requestId?: string;
}

/** The member gets the real category of failure; the raw detail stays in the admin log. */
export function memberReason(detail: string): string {
  if (isPlatformLimit(detail)) return 'السيرفر وصل لأقصى عدد اتصالات مسموح في الطلب الواحد قبل ما الرد يوصل.';
  if (/Personal Muse gateway job (timed out|expired)/i.test(detail)) return 'الرد ما وصلش من الايجنت في الوقت المسموح.';
  if (/valid questions|questions after split/i.test(detail)) return 'الأسئلة اللي رجعت من الايجنت ما عدّتش الفحص (ناقصة أو غير مطابقة للمطلوب).';
  if (/\b429\b|rate limit|too many requests|quota/i.test(detail)) return 'خدمة الذكاء الاصطناعي عليها ضغط دلوقتي. استنى دقيقة وجرّب تاني.';
  if (/timed? ?out|timeout|deadline|aborted/i.test(detail)) return 'الايجنت اتأخر عن الوقت المسموح. جرّب عدد أقل أو ملف أصغر.';
  if (/JSON|Unexpected (token|end)|Unterminated/i.test(detail)) return 'رد الايجنت وصل ناقص أو بصيغة غلط. جرّب عدد أقل.';
  if (/not configured|no AI provider/i.test(detail)) return 'خدمة التوليد مش متظبطة على السيرفر. بلّغ الإدارة.';
  return 'تعذّر توليد الأسئلة من الملف دلوقتي.';
}

/** " اتولد 17 من 20." from the admin detail, plus the cause when the provider was the problem. */
export function shortfall(detail: string): string {
  const counts = /(?:returned|got) (\d+)(?: valid questions)? of (\d+)/i.exec(detail);
  if (!counts) return '';
  const cause = /\b429\b|rate limit|too many requests|quota|timed? ?out|timeout|deadline|aborted/i.test(detail) ? ` ${memberReason(detail.replace(/valid questions/gi, ''))}` : '';
  return ` اللي اتولد ${counts[1]} من ${counts[2]}.${cause}`;
}

type GenerateFn = typeof directGenerateFromFile;
type LogFn = typeof logAiPerformance;

export function handleDirectGenerateStream(
  input: DirectGenerateStreamInput,
  env: Env,
  userId: string,
  authHeader: string,
  origin: string,
  deps: { generate?: GenerateFn; log?: LogFn; download?: typeof downloadSourceFile; remove?: typeof deleteSourceFile; executionCtx?: { waitUntil(p: Promise<unknown>): void }; onFailure?: () => void } = {},
): Response {
  const generate = deps.generate || directGenerateFromFile;
  const rawLog = deps.log || logAiPerformance;
  // Terminal row must land: one silent insert failure left admin with only
  // START (manual-20). Retry the write itself before giving up.
  const log: LogFn = async (...args: any[]) => {
    let last: any;
    for (let i = 0; i < 3; i += 1) {
      try { last = await (rawLog as any)(...args); if (!last || last.ok !== false) return last; }
      catch (e) { last = { ok: false, details: safeAiErrorMessage(e) }; }
      if (i < 2) await new Promise(r => setTimeout(r, 400 * (i + 1)));
    }
    return last;
  };
  const started = Date.now();
  const encoder = new TextEncoder();
  let percentage = 5;
  let closed = false;
  // Exactly one terminal row per request, whoever gets there first: the
  // work's own completion/error row, or the disconnect grace below. A
  // second row would double-count the cap and confuse the admin log.
  let terminalWritten = false;
  const claimTerminal = () => {
    if (terminalWritten) return false;
    terminalWritten = true;
    return true;
  };

  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      // First bytes immediately: a comment + init before any await, so
      // proxies/browsers see a live SSE response instead of buffering
      // headers until the first progress tick (UI read that as an
      // instant failure while the server kept working).
      try {
        controller.enqueue(encoder.encode(`: generate-file ${input.requestId || 'stream'}\n\n`));
        controller.enqueue(encoder.encode(`data: ${JSON.stringify({ type: 'init', percentage: 5, stage: 'preparing', message: 'بيتم تجهيز الملف…' })}\n\n`));
      } catch { closed = true; }
      let enqueueFailed = false;
      const send = (event: Record<string, unknown>) => {
        if (closed) return;
        try { controller.enqueue(encoder.encode(`data: ${JSON.stringify(event)}\n\n`)); } catch { closed = true; enqueueFailed = true; }
      };
      const progress = (pct: number, message: string, stage: 'preparing' | 'checking' | 'generating' = 'generating') => {
        percentage = Math.max(percentage, Math.min(95, Math.round(pct)));
        send({ type: 'progress', percentage, stage, message });
      };
      const waitStages = [
        ['preparing', 'بيتم تجهيز الملف…'],
        ['checking', 'بيتم فحص الملف…'],
        ['generating', 'بيتم تجهيز الأسئلة…'],
      ] as const;
      let waitStage = 0;
      // Heartbeat: the bar moves and the connection stays provably alive
      // while the agent thinks — never a silent 55% again.
      let disconnectTerminalArmed = false;
      // Hard watchdog: generation deadlines are per-attempt and corrections
      // recompute slices, so work can outlive every budget while heartbeat
      // keeps the client idle timer alive — no terminal row ever. Past the
      // hard cap, write the terminal row and close with an honest error.
      // Personal Muse replies take minutes at every count; the 300s small-
      // count cap killed the stream before a 570s-deadline reply could land.
      const personalMode = (env as any).PERSONAL_MUSE_GATEWAY_MODE === '1' || (env as any).PERSONAL_MUSE_GATEWAY_MODE === 'true';
      const hardCapMs = personalMode ? 585_000 : input.amount > 0 && input.amount <= 5 ? 300_000 : 570_000;
      let watchdogFired = false;
      const heartbeat = setInterval(() => {
        if (!watchdogFired && Date.now() - started > hardCapMs && claimTerminal()) {
          watchdogFired = true;
          deps.onFailure?.();
          void log(env, authHeader, {
            user_id: userId, operation: 'generate_stream_terminal', provider: 'cosmo-gateway', model: 'agent-pool',
            status: 'error', latency_ms: Date.now() - started,
            error_message: `request_id=${input.requestId || 'none'} terminal watchdog_hard_cap_${hardCapMs}ms`.slice(0, 500),
          }).catch(() => undefined).finally(() => {
            send({ type: 'error', message: `التوليد أخد وقت أطول من المسموح. مفيش حاجة اتخصمت منك. (رقم الطلب: ${(input.requestId || '').slice(0, 8)})` });
            closed = true;
            try { controller.close(); } catch { /* already closed */ }
          });
        }
        const [stage, message] = waitStages[waitStage++ % waitStages.length]!; progress(Math.min(94, percentage + 2), message, stage);
        // Stream death without cancel(): enqueue threw (client gone) but
        // Cloudflare may never call cancel, and waitUntil expires ~30s
        // after disconnect — generation (28-43s errors) died with its
        // catch unrun and no terminal row. Arm the same grace terminal
        // the cancel path uses, from here.
        if (enqueueFailed && !disconnectTerminalArmed) {
          disconnectTerminalArmed = true;
          const grace = new Promise<void>(resolve => setTimeout(resolve, 5_000)).then(async () => {
            if (!claimTerminal()) return;
            await log(env, authHeader, {
              user_id: userId, operation: 'generate_stream_terminal', provider: 'cosmo-gateway', model: 'agent-pool',
              status: 'error', latency_ms: Date.now() - started,
              error_message: `request_id=${input.requestId || 'none'} terminal stream_enqueue_failed_grace_expired`.slice(0, 500),
            }).catch(() => undefined);
          });
          deps.executionCtx?.waitUntil(grace);
        }
      }, 8_000);

      const work = (async () => {
        try {
          const decodeBackup = () => input.fileBase64
            ? Uint8Array.from(atob(input.fileBase64), c => c.charCodeAt(0))
            : null;
          let bytes: Uint8Array | null = null;
          let sourceNote = 'base64';
          if (input.fileStoragePath) {
            try {
              bytes = await (deps.download || downloadSourceFile)(env as any, authHeader, input.fileStoragePath, userId);
              sourceNote = `temp:${bytes.byteLength}B`;
              // A storage error body or truncated object is not the file:
              // PDFs must start with %PDF, anything tiny is not material.
              const looksPdf = bytes.byteLength >= 5 && String.fromCharCode(...bytes.subarray(0, 5)) === '%PDF-';
              if (bytes.byteLength < 100 || (input.mimeType === 'application/pdf' && !looksPdf)) {
                const backup = decodeBackup();
                if (backup && backup.byteLength > bytes.byteLength) { bytes = backup; sourceNote += '+base64-fallback'; }
              }
            } catch (downloadError) {
              const backup = decodeBackup();
              if (!backup) throw downloadError;
              bytes = backup;
              sourceNote = `base64-fallback:${backup.byteLength}B`;
              console.warn('[generate-file] temp download failed, using backup copy', { requestId: input.requestId, downloadError });
            }
          }
          if (!bytes) bytes = decodeBackup() || new Uint8Array(0);
          console.info('[generate-file] source bytes', { requestId: input.requestId, sourceNote, bytes: bytes.byteLength, mimeType: input.mimeType });
          const job = {
            id: crypto.randomUUID(),
            user_id: userId,
            extraction_mode: 'generate',
            file_mime_type: input.mimeType,
            source_file_name: (input.sourceFileName || 'source-document').slice(0, 255),
            custom_instruction: typeof input.customInstruction === 'string' ? input.customInstruction.replace(/\b(?:gpt-[\w.-]+|model\s*[:=]\s*\S+)/gi, '').slice(0, 4_000) : null, // model selection from any UI is ignored for generate-file
            requested_question_count: input.amount > 0 ? input.amount : null,
          } as any;
          // Incomplete count is retried server-side: the member never has
          // to press retry for a short agent reply. Every attempt logs.
          let result: Awaited<ReturnType<GenerateFn>> | undefined;
          let lastError: unknown;
          const maxAttempts = 1; // whole-file retry repeats OCR+generation inside ONE request: subrequests accumulate and the isolate dies before the terminal row. Internal correction/top-up already retries.
          for (let attempt = 1; attempt <= maxAttempts && !result; attempt += 1) {
            try {
              result = await generate(bytes, job, env as any, async (done, total, _q, phase) => {
                if (phase === 'reading') {
                  progress(10 + (total > 0 ? (done / total) * 35 : 0), `بيتم فحص الملف (${done} من ${total})…`, 'checking');
                } else {
                  progress(50 + (total > 0 ? (done / total) * 45 : 0), attempt > 1 ? 'بيتم استكمال الأسئلة…' : 'بيتم تجهيز الأسئلة…', 'generating');
                }
              });
            } catch (attemptError) {
              lastError = attemptError;
              // Final attempt's completion/error row below is the record;
              // a duplicate attempt row floods the admin log limit and hid it.
              if (attempt < maxAttempts) await log(env, authHeader, {
                user_id: userId, operation: 'generate_questions', provider: 'cosmo-gateway', model: 'agent-pool',
                status: 'error', latency_ms: Date.now() - started,
                error_message: `request_id=${input.requestId || 'none'} attempt ${attempt}: ${safeAiErrorMessage(attemptError)}`.slice(0, 500),
              }).catch(() => undefined);
              const msg = attemptError instanceof Error ? attemptError.message : String(attemptError);
              if (attempt >= maxAttempts || !/generation_failed|valid questions of|returned .* of .* requested|incomplete/i.test(msg)) throw attemptError;
            }
          }
          if (!result) throw lastError;
          // Completion log is AWAITED BEFORE complete is sent: request
          // 976872bb reached the server, generation was incomplete in <1m
          // and no completion row ever appeared — fire-after-send lost it
          // when the stream closed. Raw/drop evidence rides in the row.
          const completionLog = claimTerminal() ? await log(env, authHeader, {
            user_id: userId,
            operation: 'generate_questions',
            provider: 'cosmo-gateway',
            model: 'agent-pool',
            chunk_count: result.chunks,
            total_pages: result.timings.pages || undefined,
            transcript_chars: result.timings.materialChars,
            kept: result.questions.length,
            status: 'success',
            latency_ms: Date.now() - started,
            error_message: `request_id=${input.requestId || 'none'} chain=gemini-first requested=${input.amount || 'auto'} source=${sourceNote} material_chars=${result.timings.materialChars} raw=${result.rawCount ?? result.questions.length} dropped=${JSON.stringify(result.dropReasons || {})}`.slice(0, 500),
          }).catch((e: unknown) => ({ ok: false, details: safeAiErrorMessage(e) })) : { ok: true, details: 'terminal_already_written' };
          send({
            type: 'complete',
            log: completionLog,
            percentage: 100,
            quiz: { title: result.title, description: result.description, questions: result.questions },
          });
        } catch (error) {
          deps.onFailure?.();
          const detail = safeAiErrorMessage(error);
          // Log BEFORE sending the error: after send the client closes and
          // the worker can be torn down before the row lands (C20/Bauto
          // left only start rows). Insert outcome rides in the event.
          const errorLog = claimTerminal() ? await log(env, authHeader, {
            user_id: userId,
            operation: 'generate_questions',
            provider: 'cosmo-gateway',
            model: 'agent-pool',
            status: 'error',
            latency_ms: Date.now() - started,
            error_message: `request_id=${input.requestId || 'none'} chain=gemini-first ${detail}`.slice(0, 500),
          }).catch((e: unknown) => ({ ok: false, details: safeAiErrorMessage(e) })) : { ok: true, details: 'terminal_already_written' };
          send({
            type: 'error',
            log: errorLog,
            // The wrapped pipeline error claims a retry that never ran; name the real cause.
            message: error instanceof FileJobError && !isPlatformLimit(detail) && !/Personal Muse gateway job (timed out|expired)/i.test(detail)
              ? `${error.memberMessage}${shortfall(detail)} (رقم الطلب: ${(input.requestId || '').slice(0, 8)})`
              : `${memberReason(detail)} مفيش حاجة اتخصمت منك. (رقم الطلب: ${(input.requestId || '').slice(0, 8)})`,
          });
        } finally {
          // Temp storage: the uploaded file is deleted as soon as the agent
          // has answered (3-hour sweep is only the abandoned-upload backstop).
          // Ownership first: the path is client-sent, and the delete runs
          // with the service credential, so a path naming another
          // member's upload must never reach it (download already refuses
          // it; the cleanup must too).
          if (input.fileStoragePath && isSafeStoragePath(input.fileStoragePath, userId)) {
            await (deps.remove || deleteSourceFile)(env as any, authHeader, input.fileStoragePath).catch(() => undefined);
          }
          clearInterval(heartbeat);
          closed = true;
          try { controller.close(); } catch { /* already closed */ }
        }
      })();
      // Completion rows were absent live: when the client disconnects or
      // times out, the stream is cancelled and the worker may be torn
      // down before the awaited completion log lands. waitUntil keeps
      // the generation + log alive past disconnect.
      deps.executionCtx?.waitUntil(work);
    },
    cancel() {
      closed = true;
      // Client gone: waitUntil only extends the isolate ~30s past
      // disconnect, but generation may run 540s — the work can be killed
      // before its catch writes the terminal row (admin left with only a
      // START row). Give the work a short grace to finish and log itself;
      // after that, write the terminal row here while the isolate lives.
      const grace = new Promise<void>(resolve => setTimeout(resolve, 5_000)).then(async () => {
        if (!claimTerminal()) return;
        await log(env, authHeader, {
          user_id: userId, operation: 'generate_stream_terminal', provider: 'cosmo-gateway', model: 'agent-pool',
          status: 'error', latency_ms: Date.now() - started,
          error_message: `request_id=${input.requestId || 'none'} terminal client_disconnected_grace_expired`.slice(0, 500),
        }).catch(() => undefined);
      });
      deps.executionCtx?.waitUntil(grace);
    },
  });

  return new Response(stream, {
    headers: {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      'X-Accel-Buffering': 'no',
      'X-QS-Request-Id': input.requestId || '',
      Connection: 'keep-alive',
      'Access-Control-Allow-Origin': origin || '*',
      'Access-Control-Allow-Credentials': 'true',
      Vary: 'Origin',
    },
  });
}
