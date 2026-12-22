/**
 * The worker's way of saying "this PDF's own text layer exists and cannot be read".
 *
 * The worker cannot draw a PDF page - no canvas, no puppeteer - so it cannot recover from a layer like
 * that on its own. What it can do is say so, and let this side do what it already does for a scan: draw
 * the pages in the browser and send them as images. Handing the PDF to the provider instead looks like
 * a fallback and is not one, because the provider reads the same broken layer out of the file.
 *
 * The token is the contract; the two halves live in different bundles and share nothing else.
 */
export const PDF_TEXT_LAYER_REJECTED = 'PDF_TEXT_LAYER_REJECTED';

export interface PdfTextLayerRejection {
  /** Which reader produced the unreadable text: 'pdfjs' or 'pdf-text-fallback'. */
  reader: string;
  /** How many characters that reader returned, so the notice can be specific. */
  chars: number;
}

/** Reads the worker's rejection out of a job error message, or null for any other failure. */
export function parsePdfTextLayerRejection(message: unknown): PdfTextLayerRejection | null {
  const text = String(message ?? '').trim();
  if (!text.startsWith(`${PDF_TEXT_LAYER_REJECTED}|`)) return null;
  const [, reader = '', chars = '0'] = text.split('|');
  return { reader, chars: Number(chars) || 0 };
}

/** What the reader is told when the pages had to be drawn instead of read. */
export function pdfTextLayerRejectionNotice(rejection: PdfTextLayerRejection): string {
  const size = rejection.chars > 0 ? ` (${rejection.chars} حرفًا)` : '';
  return `طبقة النص داخل الملف مش مقروءة${size}، فقرأنا صفحاته كصور بدلًا منها.`;
}

/** Arabic script, including the presentation forms a broken export leaves behind. */
const ARABIC_SCRIPT = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/;
/** Letters that make a run read as Arabic rather than as symbols that happen to sit in the block. */
const ARABIC_LETTER = /[\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]/;
/** What a real document keeps: letters, digits, spaces and punctuation. Everything else is noise. */
const VISIBLE_ALLOWED = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFFA-Za-z0-9\s\u2000-\u206F\u00A0-\u00BF\u060C\u061B\u061F\u066A-\u066D\u2010-\u2027\u2030-\u205E\u2190-\u21FF]/;

/**
 * True when a page is written in Arabic and the Arabic its layer holds is not readable.
 *
 * The same rule the worker applies to a whole PDF, applied here one page at a time: this side is the
 * one that can draw a page, so a page whose layer is noise is drawn and read as an image instead of
 * being transcribed from characters that were never the document.
 *
 * Only a page whose own script is Arabic is judged. An English page that carries an Arabic heading has
 * a clean layer, and drawing it would trade a correct read for a slower, lossier one.
 */
export function isUnreadableArabicLayer(text: string): boolean {
  const value = String(text ?? '');
  if (!ARABIC_SCRIPT.test(value)) return false;
  const visible = value.replace(/\s+/g, '');
  if (!visible) return false;
  // Which script the page is written in, counted over letters alone: digits, punctuation and the
  // Arabic-Indic numerals an Arabic page carries say nothing about the language of the page.
  const letters = value.match(/[A-Za-z\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]/g) || [];
  const arabicLetters = letters.filter(char => ARABIC_LETTER.test(char)).length;
  if (!letters.length || arabicLetters / letters.length < 0.5) return false;
  const noise = Array.from(visible).filter(char => !VISIBLE_ALLOWED.test(char)).length;
  if (noise / visible.length > 0.12) return true;
  const words = value.split(/\s+/).filter(Boolean);
  const singleLetters = words.filter(word => word.length === 1 && ARABIC_LETTER.test(word)).length;
  return words.length >= 5 && singleLetters / words.length >= 0.35;
}
