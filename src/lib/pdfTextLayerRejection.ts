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
