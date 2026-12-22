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

export async function renderPdfPageImage(file: File, pageNumber: number): Promise<RenderedPageImage> {
  const bytes = new Uint8Array(await file.arrayBuffer());
  const pdf = await pdfjsLib.getDocument({ data: bytes }).promise;
  try {
    const wanted = Math.min(Math.max(1, Math.floor(pageNumber) || 1), pdf.numPages);
    const page = await pdf.getPage(wanted);
    const base = page.getViewport({ scale: 1 });
    const viewport = page.getViewport({ scale: Math.min(2.4, Math.max(1, RENDER_MAX_WIDTH / base.width)) });
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(viewport.width);
    canvas.height = Math.round(viewport.height);
    const context = canvas.getContext('2d');
    if (!context) throw new Error('no canvas');
    context.fillStyle = '#ffffff';
    context.fillRect(0, 0, canvas.width, canvas.height);
    await page.render({ canvasContext: context, viewport }).promise;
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
