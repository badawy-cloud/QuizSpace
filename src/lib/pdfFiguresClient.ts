/**
 * The figure printed inside a question, attached to that question - in the browser.
 *
 * The worker attaches figures inside extraction jobs, but the web creator sends every PDF
 * through the scanned-page pipeline in this browser (scanPdfPages), never through a job, so
 * job-side attachment alone left every web row bare: 65 questions, zero figures. This is the
 * same layout reading the worker does (shared pdfFigureLayout), with the figure cropped from
 * the rendered page instead of decoded from its XObject. Fail-soft: a figure that cannot be
 * read never costs the extraction itself.
 */
import * as pdfjsLib from 'pdfjs-dist';
import pdfjsWorkerUrl from 'pdfjs-dist/build/pdf.worker.mjs?url';
import { buildPdfTextLines } from '../../worker/src/pdfTextLines';
import {
  ownedFigures,
  placedImages,
  questionStartNumber,
  sequenceStarts,
  type OwnedFigure,
  type PlacedImageRect,
  type QuestionStart,
} from '../../worker/src/extraction/pdfFigureLayout';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfjsWorkerUrl;

/**
 * Give every extracted row the figure printed inside it, matched by the paper's own number
 * (paperNumber where the extractor kept it, else the row number), same as the worker. A row
 * that already carries an image keeps it. Returns how many figures were attached.
 */
export async function attachPdfFiguresInBrowser(questions: any[], file: File): Promise<number> {
  if (!questions?.length || !file) return 0;
  if (questions.every(question => typeof question?.imageUrl === 'string' && question.imageUrl.trim())) return 0;
  let pdf: any = null;
  try {
    const bytes = new Uint8Array(await file.arrayBuffer());
    pdf = await pdfjsLib.getDocument({ data: bytes }).promise;
    const candidates: QuestionStart[] = [];
    const placed: Array<{ page: number; rect: PlacedImageRect }> = [];
    for (let n = 1; n <= pdf.numPages; n += 1) {
      const page = await pdf.getPage(n);
      const viewport = page.getViewport({ scale: 1 });
      const opList = await page.getOperatorList();
      const ops = (pdfjsLib as any).OPS || {};
      for (const rect of placedImages(opList.fnArray as number[], opList.argsArray as unknown[][], ops)) {
        // A logo or an icon is not a question figure.
        if (rect.width < 60 || rect.height < 40) continue;
        if (rect.width * rect.height < viewport.width * viewport.height * 0.01) continue;
        placed.push({ page: n, rect });
      }
      const content = await page.getTextContent();
      for (const line of buildPdfTextLines(content.items as never[])) {
        const paperNumber = questionStartNumber(line.text);
        if (paperNumber != null && typeof line.y === 'number') {
          candidates.push({ page: n, y: line.y, paperNumber });
        }
      }
    }
    if (!placed.length) return 0;
    const starts = sequenceStarts(candidates);
    if (!starts.length) return 0;
    const figures = ownedFigures(starts, placed);
    if (!figures.length) return 0;

    const rowsByNumber = new Map<number, any[]>();
    questions.forEach((question, index) => {
      const number = Number(question?.paperNumber) > 0 ? Number(question.paperNumber)
        : Number(question?.number) > 0 ? Number(question.number)
          : index + 1;
      const rows = rowsByNumber.get(number) || [];
      rows.push(question);
      rowsByNumber.set(number, rows);
    });

    let attached = 0;
    const usedByNumber = new Map<number, number>();
    for (const figure of figures) {
      const rows = rowsByNumber.get(figure.paperNumber);
      if (!rows?.length) continue;
      const at = usedByNumber.get(figure.paperNumber) || 0;
      const row = rows[Math.min(at, rows.length - 1)];
      usedByNumber.set(figure.paperNumber, at + 1);
      if (!row || (typeof row.imageUrl === 'string' && row.imageUrl.trim())) continue;
      const dataUrl = await cropFigure(pdf, figure);
      if (!dataUrl) continue;
      row.imageUrl = dataUrl;
      attached += 1;
    }
    return attached;
  } catch (error) {
    console.warn('PDF figure attachment skipped:', error);
    return 0;
  } finally {
    await pdf?.destroy?.().catch(() => undefined);
  }
}

/** The figure's own rect, drawn from the page at a readable width, as a data URL. */
async function cropFigure(pdf: any, figure: OwnedFigure): Promise<string | null> {
  try {
    const page = await pdf.getPage(figure.page);
    const base = page.getViewport({ scale: 1 });
    const scale = Math.min(2.5, Math.max(1, 900 / Math.max(1, figure.rect.width)));
    const viewport = page.getViewport({ scale });
    const full = document.createElement('canvas');
    full.width = Math.round(viewport.width);
    full.height = Math.round(viewport.height);
    const fullContext = full.getContext('2d');
    if (!fullContext) return null;
    fullContext.fillStyle = '#ffffff';
    fullContext.fillRect(0, 0, full.width, full.height);
    await page.render({ canvasContext: fullContext, viewport }).promise;
    // PDF points origin bottom-left; canvas origin top-left.
    const left = Math.max(0, Math.floor(figure.rect.x * scale));
    const top = Math.max(0, Math.floor((base.height - figure.rect.y - figure.rect.height) * scale));
    const width = Math.min(full.width - left, Math.ceil(figure.rect.width * scale));
    const height = Math.min(full.height - top, Math.ceil(figure.rect.height * scale));
    if (width < 8 || height < 8) return null;
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    const context = canvas.getContext('2d');
    if (!context) return null;
    context.fillStyle = '#ffffff';
    context.fillRect(0, 0, width, height);
    context.drawImage(full, left, top, width, height, 0, 0, width, height);
    return canvas.toDataURL('image/jpeg', 0.9);
  } catch {
    return null;
  }
}
