/**
 * One page of a PDF, drawn at the width the reader uses for its own images.
 *
 * A page whose reading lost its text is re-read from the page itself, so this is the same render
 * the reader would have produced: white background, capped width, JPEG at the quality the vision
 * route expects.
 */
import * as pdfjsLib from 'pdfjs-dist';
import pdfjsWorkerUrl from 'pdfjs-dist/build/pdf.worker.mjs?url';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfjsWorkerUrl;

const RENDER_MAX_WIDTH = 1700;

export interface RenderedPageImage {
  name: string;
  /** Base64 JPEG bytes, without the data URL prefix. */
  data: string;
  mimeType: 'image/jpeg';
}

export interface RenderPageOptions {
  /** Top of the band to draw, as a fraction of the page height (0 is the top). */
  fromFraction?: number;
  /** Bottom of the band, as a fraction of the page height (1 is the bottom). */
  toFraction?: number;
}

export async function renderPdfPageImage(file: File, pageNumber: number, options: RenderPageOptions = {}): Promise<RenderedPageImage> {
  const bytes = new Uint8Array(await file.arrayBuffer());
  const pdf = await pdfjsLib.getDocument({ data: bytes }).promise;
  try {
    const wanted = Math.min(Math.max(1, Math.floor(pageNumber) || 1), pdf.numPages);
    const page = await pdf.getPage(wanted);
    const base = page.getViewport({ scale: 1 });
    const viewport = page.getViewport({ scale: Math.min(2.4, Math.max(1, RENDER_MAX_WIDTH / base.width)) });
    const full = document.createElement('canvas');
    full.width = Math.round(viewport.width);
    full.height = Math.round(viewport.height);
    const fullContext = full.getContext('2d');
    if (!fullContext) throw new Error('no canvas');
    fullContext.fillStyle = '#ffffff';
    fullContext.fillRect(0, 0, full.width, full.height);
    await page.render({ canvasContext: fullContext, viewport }).promise;
    // A band of the page: the answer-key grid is read on its own so the reader cannot summarise it.
    const from = Math.min(Math.max(options.fromFraction ?? 0, 0), 0.95);
    const to = Math.min(Math.max(options.toFraction ?? 1, from + 0.05), 1);
    let canvas = full;
    if (from > 0 || to < 1) {
      const top = Math.round(full.height * from);
      const height = Math.max(1, Math.round(full.height * to) - top);
      canvas = document.createElement('canvas');
      canvas.width = full.width;
      canvas.height = height;
      const context = canvas.getContext('2d');
      if (!context) throw new Error('no canvas');
      context.fillStyle = '#ffffff';
      context.fillRect(0, 0, canvas.width, canvas.height);
      context.drawImage(full, 0, top, full.width, height, 0, 0, full.width, height);
    }
    const url = canvas.toDataURL('image/jpeg', 0.9);
    return {
      name: `${String(file.name || 'page').replace(/\.pdf$/i, '')}-page-${wanted}.jpg`,
      data: url.slice(url.indexOf(',') + 1),
      mimeType: 'image/jpeg',
    };
  } finally {
    await pdf.destroy?.();
  }
}
