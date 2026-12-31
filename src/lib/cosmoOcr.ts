/**
 * Per-page PDF reading for Cosmo. Pages with a usable text layer stay as text; only pages without one are rasterized.
 * The worker transcribes only those images, so mixed handouts preserve both page order and the source's exact text.
 */
import * as pdfjsLib from 'pdfjs-dist';
import pdfjsWorkerUrl from 'pdfjs-dist/build/pdf.worker.mjs?url';
import { isUnreadableArabicLayer, readsReversedArabic } from './pdfTextLayerRejection';
import { PageRequestPacer } from './pageRequestPacer';
import { getCurrentFileUseKey } from './fileUseKey';
import { pdfItemsToText, buildPdfTextLines, redFlagsForItems } from '../../worker/src/pdfTextLines';
import { readColumns } from '../../worker/src/pdfColumns';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfjsWorkerUrl;

/** Hard ceiling for all pages in one attachment. At $0.0007/image-page, worst case is $0.035 per document. */
export const COSMO_OCR_MAX_PAGES = 50;
const RENDER_MAX_WIDTH = 1700;

export interface OcrSource { data: string; mimeType: string; name: string; visionProvider?: 'cerebras' }
export interface OcrPageInput { page: number; text?: string; data?: string; mimeType?: string }
/**
 * A line of the document and whether the file itself set it in a heavier face. The extraction route
 * reads answers from this: a bold option is the marked answer on a paper that marks by weight, and the
 * weight cannot be recovered from the text alone.
 */
export interface OcrLine { text: string; bold: boolean; red?: boolean }

export interface OcrProviderFailure { page: number; provider?: string; model?: string; message: string }

export interface OcrPageReader { page: number; provider: string; model: string }

export interface OcrOutcome { text: string; pages: number; textPages: number[]; imagePages: number[]; failed: number[]; emptyPages?: number[]; providers: string[]; models: string[]; truncated: boolean; warnings?: string[]; wallMs?: number; lines?: OcrLine[]; failures?: OcrProviderFailure[]; pageReaders?: OcrPageReader[] }

const bytesOf = (b64: string) => Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
const OCR_IMAGE_MIME = 'image/jpeg';
const OCR_BATCH_PAGES = 5;
/**
 * Byte budget for one OCR request body. Five rendered pages from a small lecture PDF can pass
 * several megabytes of base64 even when the PDF itself is 0.66 MB, and a fixed page-count batch
 * hit the worker's body limit ("Request body is too large") before any page was read. Batches
 * therefore close on whichever comes first: the page count or this budget (the worker allows
 * 8 MB for this path, so one dense page alone still fits).
 */
export const OCR_BATCH_MAX_B64_CHARS = 6_000_000;

export function ocrBatches<T extends { data: string }>(images: T[]): T[][] {
  const batches: T[][] = [];
  let batch: T[] = [];
  let chars = 0;
  for (const image of images) {
    if (batch.length && (batch.length >= OCR_BATCH_PAGES || chars + image.data.length > OCR_BATCH_MAX_B64_CHARS)) {
      batches.push(batch);
      batch = [];
      chars = 0;
    }
    batch.push(image);
    chars += image.data.length;
  }
  if (batch.length) batches.push(batch);
  return batches;
}

export function textLayerItems(items: Array<Record<string, unknown>>): string {
  return pdfItemsToText(items.map(item => ({
    str: typeof item.str === 'string' ? item.str : '',
    transform: Array.isArray(item.transform) ? item.transform as number[] : undefined,
    width: typeof item.width === 'number' ? item.width : undefined,
  }))).trim();
}

async function renderPdfPage(pdf: pdfjsLib.PDFDocumentProxy, pageNumber: number): Promise<OcrPageInput> {
  const page = await pdf.getPage(pageNumber);
  const base = page.getViewport({ scale: 1 });
  const scale = Math.min(2.4, Math.max(1, RENDER_MAX_WIDTH / base.width));
  const viewport = page.getViewport({ scale });
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(viewport.width);
  canvas.height = Math.round(viewport.height);
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('no canvas');
  ctx.fillStyle = '#ffffff';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  await page.render({ canvasContext: ctx, viewport }).promise;
  const url = canvas.toDataURL(OCR_IMAGE_MIME, 0.85);
  return { page: pageNumber, data: url.slice(url.indexOf(',') + 1), mimeType: OCR_IMAGE_MIME };
}

async function perPageInputs(att: OcrSource, collectedLines: OcrLine[]): Promise<{ pages: OcrPageInput[]; totalPages: number }> {
  const pdf = await pdfjsLib.getDocument({ data: bytesOf(att.data) }).promise;
  if (pdf.numPages > COSMO_OCR_MAX_PAGES) {
    await pdf.destroy();
    throw new Error(`هذا الملف يحتوي ${pdf.numPages} صفحة، والحد الأقصى ${COSMO_OCR_MAX_PAGES} صفحة. قسّمه إلى ملفات أصغر.`);
  }
  const total = pdf.numPages;
  const pages: OcrPageInput[] = [];
  for (let pageNumber = 1; pageNumber <= total; pageNumber += 1) {
    try {
      const page = await pdf.getPage(pageNumber);
      const content = await page.getTextContent();
      const text = textLayerItems(content.items as Array<Record<string, unknown>>);
      // A page whose own layer is noise is drawn, not transcribed: the characters on it were never the
      // document, and reading them is how a solved paper arrived as sixteen rows of glyph soup.
      // Two reasons to draw a page instead of reading it: its characters are noise, or its characters
      // are Arabic in the wrong order. Both are pages whose text was never the document.
      if (text.trim() && !isUnreadableArabicLayer(text) && !readsReversedArabic(text)) {
        // Font weight per line, from the file itself. `getOperatorList` has to run first: before it,
        // every font in the page is unresolved and every line would look regular.
        const opList = await page.getOperatorList();
        const fontNames = new Map<number, string>();
        (content.items as Array<Record<string, unknown>>).forEach((item, index) => {
          try {
            const font = page.commonObjs.get(String(item.fontName || '')) as { name?: string } | null;
            fontNames.set(index, String(font?.name || ''));
          } catch {
            fontNames.set(index, '');
          }
        });
        const items = content.items as Array<Record<string, unknown>>;
        // The answer mark's colour, placed by the text matrix: a key printed in red marks its answers
        // that way far more often than in bold, and colour never reaches the text itself.
        let redFlags: boolean[] = [];
        try {
          // OPS comes off the namespace: the browser bundle does not export it by name, and a named
          // import there is undefined at runtime, which silently turned colour off in the live path.
          const ops = pdfjsLib.OPS;
          redFlags = redFlagsForItems(items as Array<{ transform?: number[] }>, opList.fnArray as number[], opList.argsArray as unknown[][], {
            showText: [ops.showText, ops.showSpacedText],
            rgb: [ops.setFillRGBColor],
            gray: [ops.setFillGray],
            cmyk: [ops.setFillCMYKColor],
            matrix: [ops.setTextMatrix],
          });
        } catch {
          redFlags = [];
        }
        const builtAll = buildPdfTextLines(items.map((item, index) => ({
          str: typeof item.str === 'string' ? item.str : '',
          transform: Array.isArray(item.transform) ? item.transform as number[] : undefined,
          width: typeof item.width === 'number' ? item.width : undefined,
          bold: /bold|semibold|black|heavy|extrabold|demi/iu.test((fontNames.get(index) || '').replace(/^[A-Z]{6}\+/, '')),
          red: redFlags[index] === true,
        })));
        // A two-column sheet stores its text in drawing order, so the columns alternate line by line and
        // every stem is cut in half. Read the columns the way a person does, here in the browser, because
        // this is the reader the student's upload actually goes through. Back in now that the analyser
        // reads a two-column paper as twelve blocks with only two rows needing a model.
        const built = readColumns(builtAll).lines;
        for (const line of built) if (line.text.trim()) collectedLines.push({ text: line.text.trim(), bold: line.bold, red: line.red });
        pages.push({ page: pageNumber, text });
      }
      else pages.push(await renderPdfPage(pdf, pageNumber));
    } catch (error) {
      throw new Error(`الصفحة ${pageNumber} ما اتقريتش: تعذر تجهيزها أو استخراج النص منها.`);
    }
  }
  return { pages, totalPages: pdf.numPages };
}

/** Transcribes a single image or only image-only PDF pages, then interleaves exact text-layer pages in source order. */
export async function ocrAttachment(att: OcrSource): Promise<OcrOutcome> {
  const startedAt = Date.now();
  // The text pages' lines with their weight, in document order. Empty when every page needed OCR.
  const collectedLines: OcrLine[] = [];
  const warningMessages: string[] = [];
  const prepared = att.mimeType.startsWith('image/')
    ? { pages: [{ page: 1, data: att.data, mimeType: att.mimeType }], totalPages: 1 }
    : await perPageInputs(att, collectedLines);
  const pages = prepared.pages;
  if (!pages.length) return { text: '', pages: 0, textPages: [], imagePages: [], failed: [], providers: [], models: [], truncated: prepared.totalPages > 0, warnings: [], wallMs: Date.now() - startedAt };
  const images = pages.filter((page): page is OcrPageInput & { data: string; mimeType: string } => typeof page.data === 'string' && typeof page.mimeType === 'string');
  const imageText = new Map<number, string>();
  const failed = new Set<number>();
  const providers = new Set<string>();
  const models = new Set<string>();
  // The worker allows a fixed number of expensive AI calls a minute, and a scan is one call per batch:
  // fired back to back, the second batch of a seven-page file competes with the first and pages come
  // back empty. One pacer covers the batches and the retry that follows them, so a retry cannot slip
  // into a window the batches already filled.
  const pacer = new PageRequestPacer();
  // What the providers themselves said when a page failed. A refusal is not a blank page: the member
  // has to be told the service could not read the file, not that the file holds nothing.
  const providerFailures: OcrProviderFailure[] = [];
  const pageReaders: OcrPageReader[] = [];
  if (images.length) {
    const [{ fetchWithAuth }, { getApiUrl }] = await Promise.all([import('./authFetch'), import('./origin')]);
    for (const batch of ocrBatches(images)) {
      await pacer.beforeRequest();
      const res = await fetchWithAuth(getApiUrl('/api/ai/cosmo-ocr'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(getCurrentFileUseKey() ? { 'X-QS-File-Use-Key': getCurrentFileUseKey() as string } : {}) },
        body: JSON.stringify({ pages: batch, ...(att.visionProvider ? { visionProvider: att.visionProvider } : {}) }),
      });
      if (!res.ok) {
        const payload = await res.json().catch(() => ({})) as { error?: string };
        if (res.status === 413) {
          throw new Error('صفحات الملف تقيلة على القراءة مرة واحدة. جرّب ملف أصغر أو قسّمه، والحد الأقصى 50 صفحة في الملف الواحد.');
        }
        throw new Error(payload.error || `OCR failed (${res.status})`);
      }
      const data = await res.json() as { pages?: Array<{ page: number; text: string; failed?: boolean; provider?: string; model?: string }>; failed?: number[]; provider?: string; model?: string; wallMs?: number; failures?: OcrProviderFailure[] };
      for (const failure of data.failures || []) providerFailures.push(failure);
      if (data.provider) providers.add(data.provider);
      if (data.model) models.add(data.model);
      for (const result of data.pages || []) {
        if (result.failed || !String(result.text || '').trim()) {
          failed.add(result.page);
        } else {
          imageText.set(result.page, result.text);
          // Which reader served which page: the only way to compare two readers, or to say which one a
          // run actually used, without guessing from the aggregate.
          pageReaders.push({ page: result.page, provider: String(result.provider || ''), model: String(result.model || '') });
        }
      }
      for (const pageNumber of data.failed || []) failed.add(pageNumber);
    }
  }
  // A page that came back empty is retried once on its own. The loss is transient - the same page
  // reads fine in another run of the same file - and a lost page costs the reader questions without
  // telling them, so one retry is worth more than any amount of explaining afterwards.
  if (failed.size) {
    const [{ fetchWithAuth }, { getApiUrl }] = await Promise.all([import('./authFetch'), import('./origin')]);
    const retryPages = images.filter(page => failed.has(page.page));
    for (const page of retryPages) {
      try {
        await pacer.beforeRequest();
        const res = await fetchWithAuth(getApiUrl('/api/ai/cosmo-ocr'), {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', ...(getCurrentFileUseKey() ? { 'X-QS-File-Use-Key': getCurrentFileUseKey() as string } : {}) },
          body: JSON.stringify({ pages: [page], ...(att.visionProvider ? { visionProvider: att.visionProvider } : {}) }),
        });
        if (!res.ok) continue;
        const data = await res.json() as { pages?: Array<{ page: number; text: string; failed?: boolean }>; provider?: string; model?: string; failures?: OcrProviderFailure[] };
        const result = (data.pages || [])[0];
        if (result && !result.failed && String(result.text || '').trim()) {
          imageText.set(page.page, result.text);
          failed.delete(page.page);
          if (data.provider) providers.add(data.provider);
          if (data.model) models.add(data.model);
        }
      } catch {
        // The retry is best effort: a page that fails twice is reported, not hidden.
      }
    }
  }
  for (const pageNumber of [...failed].sort((a, b) => a - b)) {
    warningMessages.push(`صفحة ${pageNumber} فارغة أو فشل OCR.`);
  }
  // Every page keeps its marker, even the one that came back with nothing. Dropping an empty page here
  // is what made a half-read paper report "3 من 3": the caller builds its parts from these markers, so a
  // page with no marker cannot be counted, and cannot be named to the reader.
  const pageTextOf = (page: OcrPageInput): string => {
    const pageText = typeof page.text === 'string' ? page.text : imageText.get(page.page) || '';
    return pageText.trim();
  };
  const text = pages.map(page => `--- صفحة ${page.page} ---\n${pageTextOf(page)}`).join('\n\n');
  return {
    text,
    pages: pages.length,
    textPages: pages.filter(page => typeof page.text === 'string').map(page => page.page),
    imagePages: images.map(page => page.page),
    failed: [...failed].sort((a, b) => a - b),
    providers: [...providers],
    models: [...models],
    truncated: prepared.totalPages > pages.length,
    emptyPages: pages.filter(page => !pageTextOf(page)).map(page => page.page),
    warnings: warningMessages,
    wallMs: Date.now() - startedAt,
    lines: collectedLines,
    failures: providerFailures,
    pageReaders,
  };
}

/** What the model is told when a page could not be read, so it never answers as if the whole document was read. */
export function ocrCaveat(outcome: OcrOutcome): string {
  if (!outcome.failed.length && !outcome.truncated) return '';
  const failure = outcome.failed.length ? `الصفحة ${outcome.failed.join(' و ')} من ${outcome.pages} لم أستطع قراءتها.` : '';
  const truncated = outcome.truncated ? `تمت معالجة أول ${outcome.pages} صفحة فقط.` : '';
  return `\n\nتنبيه: ${failure}${failure && truncated ? ' ' : ''}${truncated}`;
}
