import { COSMO_FILE_MAX_BYTES, cosmoFileStatus, cosmoFilesConfigured, storeCosmoFile } from './cosmoFiles';
import { COSMO_LIMIT_FILES_TEXT, COSMO_LIMIT_REQUESTS_TEXT, checkCosmoQuota, emailFromAuthHeader, logCosmoFileGenerated, logCosmoPreviewStored } from './cosmoQuota';
import { COSMO_OCR_MAX_PAGES, ocrPages, validateOcrRequest } from './cosmoOcr';
import { SCANNED_OCR_UNAVAILABLE_AR, personalMuseFileMode } from './personalFileGate';
import { refundFileUse, validFileUseKey } from './fileUseGate';
import { logAiPerformance, safeAiErrorCategory } from './services/aiLogger';
import { json, type RouteContext, type RouteResult, routePath } from './routes';
import { remapPdfToUnicode } from './cosmoTextPdf';
import { readPdfTextLayer } from './extraction/pdfTextLayer';
import { parseTextProtocolQuestions } from './transcriptionTextProtocol';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './extraction/questionPaperAnalyser';

/** A question paper is a few megabytes; anything larger is not a file this endpoint should hold. */
const PDF_TEXT_MAX_BYTES = 20 * 1024 * 1024;

/** The preview formats' own signatures: webp (RIFF....WEBP), jpeg (FFD8FF), png (89504E47). */
export function imageMagicMatches(format: string, bytes: Uint8Array): boolean {
  if (format === 'png') return bytes.length > 4 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
  if (format === 'jpg') return bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
  if (format === 'webp') {
    return bytes.length > 12
      && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46
      && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50;
  }
  return false;
}

export async function handleCosmoRoutes(context: RouteContext): Promise<RouteResult> {
  const path = routePath(context.request);
  if (path === '/api/ai/cosmo-file-status') {
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    if (!cosmoFilesConfigured(context.env)) return json({ error: 'File storage is not configured.' }, 503, context.headers);
    const body = await context.request.json().catch(() => ({})) as { path?: unknown };
    // A user can only ask about objects in their own folder. Decode once first: a percent-encoded
    // path could otherwise carry ../ past the prefix check and still resolve inside someone else's.
    let decodedPath = '';
    try {
      decodedPath = decodeURIComponent(typeof body.path === 'string' ? body.path : '');
    } catch {
      return json({ error: 'Invalid path' }, 400, context.headers);
    }
    if (
      !decodedPath ||
      decodedPath.length > 200 ||
      !decodedPath.startsWith(`${context.userId}/`) ||
      decodedPath.includes('..') ||
      decodedPath.includes('\\') ||
      decodedPath.includes('//')
    ) {
      return json({ error: 'Invalid path' }, 400, context.headers);
    }
    try {
      return json(await cosmoFileStatus(context.env, decodedPath), 200, context.headers);
    } catch (error) {
      console.error('cosmo file status failed', error);
      return json({ error: 'Could not check the file.' }, 502, context.headers);
    }
  }
  if (path === '/api/ai/cosmo-file') {
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    if (!cosmoFilesConfigured(context.env)) return json({ error: 'File storage is not configured.' }, 503, context.headers);
    const format = new URL(context.request.url).searchParams.get('format') || '';
    // A generated image's compressed chat preview is stored beside its original (same 3-day window):
    // the chat shows the small copy, the download button delivers the untouched original.
    const isPreview = new URL(context.request.url).searchParams.get('preview') === '1';
    if (isPreview ? !['webp', 'jpg', 'png'].includes(format) : !['pdf', 'txt', 'md', 'csv'].includes(format)) return json({ error: 'Unsupported format' }, 400, context.headers);
    const raw = await context.request.arrayBuffer();
    if (!raw.byteLength || raw.byteLength > (isPreview ? 2 * 1024 * 1024 : COSMO_FILE_MAX_BYTES)) return json({ error: 'File is empty or too large.' }, 413, context.headers);
    // A PDF the browser drew with jsPDF carries Arabic as presentation forms; rewriting the font's ToUnicode map is
    // what makes a copied sentence paste as letters. Only that kind of upload asks for it.
    let bytes = raw;
    if (format === 'pdf' && new URL(context.request.url).searchParams.get('text') === '1') {
      try {
        const fixed = await remapPdfToUnicode(new Uint8Array(raw));
        bytes = fixed.buffer.slice(fixed.byteOffset, fixed.byteOffset + fixed.byteLength) as ArrayBuffer;
      } catch (error) {
        // The file is still a valid PDF without the rewrite, so store it as it came rather than fail the upload.
        console.warn('cosmo ToUnicode rewrite failed', error);
      }
    }
    // A preview is part of the image the member already paid quota for, not a new file,
    // so it keeps its own generous ceiling instead of the file cap - but it is counted:
    // uncounted, this door stored unlimited 2 MB objects under an image name. The bytes
    // must also be the image the format claims, or any payload rides in as a "preview".
    if (isPreview && !imageMagicMatches(format, new Uint8Array(raw))) {
      return json({ error: 'Unsupported format' }, 400, context.headers);
    }
    const quota = await checkCosmoQuota(context.env, context.userId, isPreview ? 'preview' : 'file', emailFromAuthHeader(context.authHeader));
    if (!quota.ok) return json({ error: COSMO_LIMIT_FILES_TEXT, code: quota.code }, quota.status, context.headers);
    try {
      const stored = await storeCosmoFile(context.env, context.userId, format, bytes);
      if (isPreview) await logCosmoPreviewStored(context.env, context.authHeader, context.userId);
      else await logCosmoFileGenerated(context.env, context.authHeader, context.userId);
      return json(stored, 200, context.headers);
    } catch (error) {
      console.error('cosmo file store failed', error);
      return json({ error: 'Could not store the file.' }, 502, context.headers);
    }
  }
  if (path === '/api/ai/parse-question-text') {
    // The paste-back path: a user who read their paper with an outside model pastes the result here.
    // The site's marker format is the parser's own format, so nothing is guessed and no model runs.
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    const body = await context.request.json().catch(() => null) as { text?: unknown } | null;
    const text = typeof body?.text === 'string' ? body.text : '';
    if (!text.trim()) return json({ error: 'No text was sent.' }, 400, context.headers);
    if (text.length > 200_000) return json({ error: 'The pasted text is too long.' }, 413, context.headers);
    const parsed = parseTextProtocolQuestions(text);
    // A numbered paper pasted as plain questions is read by the same analyser the text layer uses.
    const analysis = parsed.questions.length ? null : analyseQuestionPaper(text);
    const questions = parsed.questions.length
      ? parsed.questions
      : analysis
        ? analyserToPipelineQuestions(analysis)
        : [];
    const withAnswer = questions.filter(question => String((question as { correctAnswer?: unknown }).correctAnswer ?? '').trim()).length;
    return json({
      questions,
      count: questions.length,
      withAnswer,
      withoutAnswer: questions.length - withAnswer,
      byType: parsed.questions.length ? parsed.byType : (analysis ? analysis.summary : null),
      problems: parsed.problems.slice(0, 10),
    }, 200, context.headers);
  }
  if (path === '/api/ai/pdf-text') {
    // The create page used to rasterise every PDF and OCR the images, which threw away the text layer
    // the file already had: bold disappeared, numbers came back reordered, and the reader was blamed.
    // This answers with the layer itself, and says so when there is none, so the page can fall back to
    // page OCR only for a file that really is a scan.
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    const raw = await context.request.arrayBuffer();
    if (!raw.byteLength) return json({ error: 'File is empty.' }, 400, context.headers);
    if (raw.byteLength > PDF_TEXT_MAX_BYTES) return json({ error: 'File is too large.' }, 413, context.headers);
    try {
      const layer = await readPdfTextLayer(new Uint8Array(raw));
      if (!layer) {
        // No usable text layer: the caller should read the pages as images instead.
        return json({ path: 'ocr', pages: 0, chars: 0, lines: [], boldLines: [] }, 200, context.headers);
      }
      return json({
        path: layer.path,
        pages: layer.pages,
        chars: layer.chars,
        lines: layer.lines,
        boldLines: layer.boldLines,
      }, 200, context.headers);
    } catch (error) {
      console.error('pdf text layer read failed', error);
      return json({ error: 'Could not read the file right now.' }, 502, context.headers);
    }
  }
  if (path === '/api/ai/cosmo-ocr') {
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    const body = await context.request.json().catch(() => null) as { pages?: unknown; visionProvider?: unknown } | null;
    const check = validateOcrRequest(body);
    if (!check.ok) return json({ error: check.error || 'Invalid OCR request' }, check.status || 400, context.headers);
    // Personal mode: image pages are never sent to an external OCR reader.
    // Refuse before quota is spent; text-layer pages still pass through.
    if (personalMuseFileMode(context.env) && (check.pages || []).some(page => typeof page.data === 'string' && page.data)) {
      // The sentence says nothing was charged: give the file use back.
      const useKey = validFileUseKey(context.request.headers.get('X-QS-File-Use-Key'));
      if (useKey) await refundFileUse(context.env, context.userId, useKey);
      return json({ error: SCANNED_OCR_UNAVAILABLE_AR, code: 'scanned_ocr_unavailable' }, 422, context.headers);
    }
    const quota = await checkCosmoQuota(context.env, context.userId, 'request', emailFromAuthHeader(context.authHeader));
    if (!quota.ok) return json({ error: COSMO_LIMIT_REQUESTS_TEXT, code: 'cosmo_daily_requests' }, 429, context.headers);
    const started = Date.now();
    try {
      const pages = check.pages || [];
      const result = await ocrPages(context.env, pages, body?.visionProvider === 'cerebras' ? 'cerebras' : undefined);
      const pageFailure = result.failures[0];
      await logAiPerformance(context.env, context.authHeader, {
        user_id: context.userId,
        operation: 'cosmo_ocr',
        provider: result.provider || 'workers-ai',
        model: result.model || undefined,
        status: result.failed.length ? 'error' : 'success',
        latency_ms: Date.now() - started,
        total_pages: pages.filter(page => typeof page.data === 'string').length,
        error_category: pageFailure ? safeAiErrorCategory(new Error(pageFailure.message)) : undefined,
        error_message: pageFailure ? `Page ${pageFailure.page} could not be read.` : undefined,
      });
      // Provider/model names and the providers' own failure text are server internals (they
      // name the chain and its errors); the member gets the pages and which ones failed.
      // The full detail already went to ai_performance_logs above for the admin.
      return json({
        pages: result.pages.map(page => ({ page: page.page, text: page.text, ...(page.failed ? { failed: true } : {}) })),
        failed: result.failed,
        maxPages: COSMO_OCR_MAX_PAGES,
        wallMs: Date.now() - started,
      }, 200, context.headers);
    } catch (error) {
      console.error('cosmo ocr failed', error);
      return json({ error: 'Could not read the pages right now.' }, 502, context.headers);
    }
  }
  return null;
}
