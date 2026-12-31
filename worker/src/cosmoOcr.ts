/**
 * OCR for Cosmo. This exists for one case: a lecture that arrives as photographed pages. The page is transcribed, not
 * summarised, so everything built on top of it (an answer, a summary, a quiz, a file) rests on the real words.
 *
 * The worker cannot rasterise a PDF: no canvas, no puppeteer, no LibreOffice. So a scanned PDF is drawn page by page
 * in the browser and posted here as images, and a digital PDF never comes through this path at all (its own text layer
 * is read instead). What this module owns is the transcription call and the honest reporting of a page that failed.
 */
import type { Env } from './platform';
import { generateWithProviderChain, ProviderChainError, WORKERS_AI_VISION_MODEL, callCerebrasVision, CEREBRAS_VISION_MODEL } from './providerChain';
import { personalMuseFileMode, scannedOcrUnavailableError } from './personalFileGate';

/** Pages transcribed per document. Beyond this the caller must tell the user, never truncate silently. */
export const COSMO_OCR_MAX_PAGES = 5;
export const COSMO_OCR_DOCUMENT_MAX_PAGES = 50;
/** ~4 MB of image per page, base64. A phone photo of one page sits far below this. */
export const COSMO_OCR_PAGE_MAX_B64 = 5_600_000;
export const COSMO_OCR_MIME = ['image/jpeg', 'image/png', 'image/webp'] as const;

export interface OcrPageInput { page: number; text?: string; data?: string; mimeType?: string }
export interface OcrPageText { page: number; text: string; failed?: boolean; provider?: string; model?: string }
/** Which model read a page. A row that says only "ocr" tells an admin nothing about what actually happened. */
export interface OcrReadResult { text: string; provider: string; model: string }
export interface OcrPageFailure { page: number; provider: string; model: string; message: string }

const INSTRUCTION = `انسخ كل النص المكتوب في هذه الصفحة حرفيًا كما هو، سطرًا بسطر وبنفس ترتيبه، بالعربية والإنجليزية.
لا تلخّص، ولا تشرح، ولا تصف الصورة، ولا تضف كلمة من عندك. اكتب المعادلات والأرقام كما تظهر.
كل علامة تدل على الإجابة الصحيحة (✓ أو ✔ أو ☑ أو خط تحت الخيار أو تظليل أو نجمة) انقلها كما هي في نفس سطر الخيار الذي تخصه، ولا تحذفها ولا تنقلها إلى سطر آخر.
وإذا كان في الصفحة جدول مفتاح إجابة (أرقام وحروف مثل 1 c 2 d) فانسخه كاملًا كما هو.
الكلمة غير الواضحة اكتب مكانها [?]. لو الصفحة ليس فيها نص مكتوب أعد كلمة واحدة فقط: EMPTY.
أعد النص فقط، بدون أي مقدمة ولا تعليق.`;

/** Strips the wrappers a vision model likes to add, so what reaches the prompt is the page itself. */
export function cleanOcrText(raw: string): string {
  let text = String(raw || '').replace(/^\s*```[a-z]*\s*/i, '').replace(/```\s*$/, '').trim();
  text = text.replace(/^(النص المستخرج|النص|transcript|text)\s*[:：]\s*/i, '').trim();
  if (/^(EMPTY|\[EMPTY\]|فارغة|لا يوجد نص)$/i.test(text)) return '';
  return text;
}

/** Workers AI is the fallback path: it needs no extra account, and it is what the image tool uses too. */
async function ocrWithWorkersAi(env: Env, data: string, mimeType: string): Promise<string> {
  const ai = env.AI;
  if (!ai) throw new Error('Workers AI binding is not available');
  const bytes = Uint8Array.from(atob(data), (c) => c.charCodeAt(0));
  const out = await ai.run('@cf/meta/llama-3.2-11b-vision-instruct', {
    image: [...bytes],
    prompt: INSTRUCTION,
    max_tokens: 3_000,
  }) as { response?: string; description?: string } | string;
  const text = typeof out === 'string' ? out : (out.response || out.description || '');
  if (!text.trim()) throw new Error('Workers AI returned no text');
  return text;
}

/** Transcribes one page image. The preferred reader first, then the provider chain, then Workers AI. */
export async function ocrPage(env: Env, data: string, mimeType: string, preferredProvider: 'cerebras' | undefined = undefined): Promise<OcrReadResult> {
  // Personal mode: a member's page image never goes to an external reader.
  // The gateway carries text only, so scanned OCR is disabled honestly
  // until the agent itself can read pages (personalFileGate.ts).
  if (personalMuseFileMode(env)) throw scannedOcrUnavailableError();
  const messages = [{ role: 'user' as const, content: [{ type: 'text', text: INSTRUCTION }, { type: 'image_url', image_url: { url: `data:${mimeType};base64,${data}` } }] }];
  const options = { timeoutMs: 90_000, max_tokens: 4_000, temperature: 0, noReasoning: true };
  const attempts: string[] = [];
  let chainError: unknown = null;
  const reasonOf = (error: unknown) => (error instanceof Error ? error.message : String(error ?? 'no error'));

  // The preferred reader is a preference, not a gate. A dead Cerebras key used to send the page straight
  // to Workers AI, which is the free allocation that runs out: on 22 Dec every scan came back empty
  // while a perfectly good Gemini reader sat behind it in the chain, unused.
  if (preferredProvider === 'cerebras' && env.CEREBRAS_API_KEY) {
    try {
      const text = cleanOcrText(await callCerebrasVision(env, messages, options));
      if (text) return { text, provider: 'cerebras', model: CEREBRAS_VISION_MODEL };
      attempts.push('cerebras: no text');
    } catch (error) {
      attempts.push(`cerebras: ${reasonOf(error)}`);
    }
  }
  let answeredEmpty: OcrReadResult | null = null;
  try {
    const result = await generateWithProviderChain(env, messages, options);
    const text = cleanOcrText(result.text);
    if (text) return { text, provider: result.provider, model: result.model };
    // A reader that answered and found nothing is an empty page, not a failure: inventing a second
    // reader for it is how a blank page turns into a provider error.
    answeredEmpty = { text: '', provider: result.provider, model: result.model };
    attempts.push(`${result.provider}: no text`);
  } catch (error) {
    // The chain's own error is the one that names every provider it asked and what each said, so it is
    // what the caller gets when nothing reads the page.
    chainError = error;
    attempts.push(`chain: ${reasonOf(error)}`);
  }
  if (answeredEmpty) return answeredEmpty;
  if (env.AI) {
    try {
      const text = cleanOcrText(await ocrWithWorkersAi(env, data, mimeType));
      if (text) return { text, provider: 'workers-ai', model: WORKERS_AI_VISION_MODEL };
      attempts.push('workers-ai: no text');
    } catch (error) {
      attempts.push(`workers-ai: ${reasonOf(error)}`);
    }
  }
  if (chainError) throw chainError;
  throw new Error(`every reader failed: ${attempts.join(' | ')}`);
}

/**
 * Transcribes up to five pages. A page that fails is reported by number rather than dropped: the caller says which
 * page could not be read, because a summary missing page 3 without saying so is a wrong answer wearing a right one's
 * clothes.
 */
export async function ocrPages(env: Env, pages: OcrPageInput[], visionProvider?: 'cerebras'): Promise<{
  pages: OcrPageText[];
  chars: number;
  failed: number[];
  provider: string;
  model: string;
  failures: OcrPageFailure[];
}> {
  const capped = pages.slice(0, COSMO_OCR_MAX_PAGES);
  const failures: OcrPageFailure[] = [];
  const results = await Promise.all(capped.map(async (page, index): Promise<OcrPageText> => {
    const pageNumber = page.page || index + 1;
    if (typeof page.text === 'string') return { page: pageNumber, text: page.text };
    try {
      const read = await ocrPage(env, page.data || '', page.mimeType || '', visionProvider);
      return { page: pageNumber, text: read.text, provider: read.provider, model: read.model };
    } catch (error) {
      console.warn(`cosmo ocr page ${pageNumber} failed`, error);
      const asked = error instanceof ProviderChainError ? error.failures : [];
      failures.push({
        page: pageNumber,
        provider: asked.map((failure) => failure.provider).join(', '),
        model: asked.map((failure) => failure.model).join(', '),
        message: error instanceof Error ? error.message : String(error),
      });
      return { page: pageNumber, text: '', failed: true };
    }
  }));
  results.sort((a, b) => a.page - b.page);
  const failed = results.filter(r => r.failed).map(r => r.page);
  const text = results.map(r => r.text).join('\n\n');
  const names = (pick: (read: OcrPageText) => string | undefined) => [...new Set(results.map(pick).filter(Boolean))].join(', ');
  return {
    pages: results,
    chars: text.length,
    failed,
    provider: names(read => read.provider),
    model: names(read => read.model),
    failures,
  };
}

/** One shape with optional fields: this repo's root tsconfig is non-strict, and a boolean-discriminated union there
 * does not narrow. */
export interface OcrRequestCheck { ok: boolean; pages?: OcrPageInput[]; status?: number; error?: string }

/** Validates the request body before a single model call is spent on it. */
export function validateOcrRequest(body: unknown): OcrRequestCheck {
  const pages = (body as { pages?: unknown } | null)?.pages;
  if (!Array.isArray(pages) || !pages.length) return { ok: false, status: 400, error: 'No pages to read.' };
  if (pages.length > COSMO_OCR_MAX_PAGES) return { ok: false, status: 400, error: `At most ${COSMO_OCR_MAX_PAGES} pages per document.` };
  const clean: OcrPageInput[] = [];
  const seen = new Set<number>();
  for (let index = 0; index < pages.length; index += 1) {
    const page = pages[index] as { page?: unknown; text?: unknown; data?: unknown; mimeType?: unknown };
    const pageNumber = Number(page?.page ?? index + 1);
    if (!Number.isInteger(pageNumber) || pageNumber < 1 || pageNumber > COSMO_OCR_DOCUMENT_MAX_PAGES || seen.has(pageNumber)) {
      return { ok: false, status: 400, error: 'Invalid page order.' };
    }
    seen.add(pageNumber);
    if (typeof page?.text === 'string') {
      if (!page.text.trim() || page.text.length > 200_000) return { ok: false, status: 400, error: 'A text page is empty or too large.' };
      clean.push({ page: pageNumber, text: page.text });
      continue;
    }
    const data = page?.data;
    const mimeType = String(page?.mimeType || '').toLowerCase();
    if (typeof data !== 'string' || !data) return { ok: false, status: 400, error: 'A page arrived without text or image data.' };
    if (!(COSMO_OCR_MIME as readonly string[]).includes(mimeType)) return { ok: false, status: 415, error: 'Unsupported image type.' };
    if (data.length > COSMO_OCR_PAGE_MAX_B64) return { ok: false, status: 413, error: 'A page image is too large.' };
    clean.push({ page: pageNumber, data, mimeType });
  }
  clean.sort((a, b) => a.page - b.page);
  return { ok: true, pages: clean };
}
