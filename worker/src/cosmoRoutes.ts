import { COSMO_FILE_MAX_BYTES, cosmoFileStatus, cosmoFilesConfigured, storeCosmoFile } from './cosmoFiles';
import { COSMO_LIMIT_FILES_TEXT, COSMO_LIMIT_REQUESTS_TEXT, checkCosmoQuota, logCosmoFileGenerated } from './cosmoQuota';
import { COSMO_OCR_MAX_PAGES, ocrPages, validateOcrRequest } from './cosmoOcr';
import { logAiPerformance, safeAiErrorCategory } from './services/aiLogger';
import { json, type RouteContext, type RouteResult, routePath } from './routes';
import { remapPdfToUnicode } from './cosmoTextPdf';

export async function handleCosmoRoutes(context: RouteContext): Promise<RouteResult> {
  const path = routePath(context.request);
  if (path === '/api/ai/cosmo-file-status') {
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    if (!cosmoFilesConfigured(context.env)) return json({ error: 'File storage is not configured.' }, 503, context.headers);
    const body = await context.request.json().catch(() => ({})) as { path?: unknown };
    // A user can only ask about objects in their own folder.
    if (typeof body.path !== 'string' || !body.path.startsWith(`${context.userId}/`) || body.path.includes('..') || body.path.length > 200) return json({ error: 'Invalid path' }, 400, context.headers);
    try {
      return json(await cosmoFileStatus(context.env, body.path), 200, context.headers);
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
    if (!['pdf', 'txt', 'md', 'csv'].includes(format)) return json({ error: 'Unsupported format' }, 400, context.headers);
    const raw = await context.request.arrayBuffer();
    if (!raw.byteLength || raw.byteLength > COSMO_FILE_MAX_BYTES) return json({ error: 'File is empty or too large.' }, 413, context.headers);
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
    const quota = await checkCosmoQuota(context.env, context.userId, 'file');
    if (!quota.ok) return json({ error: COSMO_LIMIT_FILES_TEXT, code: quota.code }, quota.status, context.headers);
    try {
      const stored = await storeCosmoFile(context.env, context.userId, format, bytes);
      await logCosmoFileGenerated(context.env, context.authHeader, context.userId);
      return json(stored, 200, context.headers);
    } catch (error) {
      console.error('cosmo file store failed', error);
      return json({ error: 'Could not store the file.' }, 502, context.headers);
    }
  }
  if (path === '/api/ai/cosmo-ocr') {
    if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
    if (context.userId === 'guest' || context.userId === 'placeholder-user') return json({ error: 'Authentication required' }, 401, context.headers);
    const body = await context.request.json().catch(() => null) as { pages?: unknown; visionProvider?: unknown } | null;
    const check = validateOcrRequest(body);
    if (!check.ok) return json({ error: check.error || 'Invalid OCR request' }, check.status || 400, context.headers);
    const quota = await checkCosmoQuota(context.env, context.userId, 'request');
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
      return json({ ...result, maxPages: COSMO_OCR_MAX_PAGES, wallMs: Date.now() - started }, 200, context.headers);
    } catch (error) {
      console.error('cosmo ocr failed', error);
      return json({ error: 'Could not read the pages right now.' }, 502, context.headers);
    }
  }
  return null;
}
