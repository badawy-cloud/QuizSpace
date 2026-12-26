/**
 * The worker's way of saying "this PDF's own text layer exists and cannot be read".
 *
 * The worker cannot draw a PDF page - no canvas, no puppeteer - so it cannot recover from a layer like
 * that on its own. What it can do is say so, and let this side do what it already does for a scan: draw
 * the pages in the browser and send them as images. Handing the PDF to the provider instead looks like
 * a fallback and is not one, because the provider reads the same broken layer out of the file.
 *
 * The code is the contract; the two halves live in different bundles and share nothing else.
 */
import { isReversedArabicLine, isUnreadableTextLayer } from '../../worker/src/pdfTextLines';

export const PDF_TEXT_LAYER_REJECTED = 'PDF_TEXT_LAYER_REJECTED';

export interface PdfTextLayerRejection {
  /** Which reader produced the unreadable text: 'pdfjs' or 'pdf-text-fallback'. */
  reader: string;
  /** How many characters that reader returned, so the notice can be specific. */
  chars: number;
  /** The worker's own sentence for the reader, in both languages. */
  message?: { ar: string; en: string };
}

/**
 * Reads the worker's rejection out of a job error message, or null for any other failure.
 *
 * Two shapes are understood. The current one is the worker's structured error: a stable code plus the
 * sentence to show, so this side renders the worker's words rather than inventing its own. The older
 * one - the bare `PDF_TEXT_LAYER_REJECTED|reader|chars` token - is still read, because a job created by
 * the previous worker can still be polled.
 */
export function parsePdfTextLayerRejection(message: unknown): PdfTextLayerRejection | null {
  const text = String(message ?? '').trim();
  if (!text) return null;
  if (text.startsWith('{')) {
    try {
      const parsed = JSON.parse(text) as {
        code?: unknown;
        reader?: unknown;
        chars?: unknown;
        message?: { ar?: unknown; en?: unknown };
      };
      if (parsed?.code === PDF_TEXT_LAYER_REJECTED) {
        const ar = typeof parsed.message?.ar === 'string' ? parsed.message.ar : '';
        const en = typeof parsed.message?.en === 'string' ? parsed.message.en : '';
        return {
          reader: String(parsed.reader ?? ''),
          chars: Number(parsed.chars) || 0,
          message: ar || en ? { ar, en } : undefined,
        };
      }
    } catch {
      // Not the structured shape. The legacy check below is the only other one there is.
    }
  }
  if (!text.startsWith(`${PDF_TEXT_LAYER_REJECTED}|`)) return null;
  const [, reader = '', chars = '0'] = text.split('|');
  return { reader, chars: Number(chars) || 0 };
}

/** What the reader is told when the pages had to be drawn instead of read. */
export function pdfTextLayerRejectionNotice(rejection: PdfTextLayerRejection): string {
  if (rejection.message?.ar) return rejection.message.ar;
  const size = rejection.chars > 0 ? ` (${rejection.chars} حرفًا)` : '';
  return `طبقة النص داخل الملف مش مقروءة${size}، فقرأنا صفحاته كصور بدلًا منها.`;
}

/**
 * True when a page's own layer is real Arabic letters in the wrong order.
 *
 * A broken export stores each line in visual order: the characters are Arabic, so a noise test passes
 * them, and transcribing them gives the model the document backwards - the failure this whole lane
 * started from. The page is drawn and read as an image instead, which is the one reading that does not
 * depend on the order the file chose.
 *
 * Only lines long enough to judge are counted, and half of them have to read reversed: one odd line is
 * not a reason to draw a whole page.
 */
export function readsReversedArabic(text: string): boolean {
  const lines = String(text ?? '').split('\n').map(line => line.trim()).filter(Boolean);
  let judged = 0;
  let reversed = 0;
  for (const line of lines) {
    if ((line.match(/[\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]+/g) || []).length < 3) continue;
    judged += 1;
    if (isReversedArabicLine(line)) reversed += 1;
  }
  return judged >= 2 && reversed / judged > 0.5;
}

/**
 * True when a page is written in Arabic and the Arabic its layer holds is not readable.
 *
 * This side is the one that can draw a page, so a page whose layer is noise is drawn and read as an
 * image instead of being transcribed from characters that were never the document. The rule itself is
 * the worker's, shared rather than copied: the worker applies it to each page of a PDF's own text layer
 * when it reads the file, and this side applies it to each page of a scan, so the two cannot drift on
 * what "unreadable" means.
 */
export function isUnreadableArabicLayer(text: string): boolean {
  return isUnreadableTextLayer(text);
}
