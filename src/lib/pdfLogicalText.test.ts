import { describe, expect, it } from 'vitest';
import { jsPDF } from 'jspdf';
import { getDocument } from 'unpdf/pdfjs';
import { cairoArabicFonts } from './pdfFonts/cairoArabicFonts';
import { caladeaSerifFont } from './pdfFonts/caladeaSerifFont';
import { drawLogicalText, installLogicalTextLayer, splitBidiRuns } from './pdfLogicalText';
import { buildPdfTextLines } from '../../worker/src/pdfTextLines';

function newDocument() {
  const pdf = new jsPDF({ unit: 'pt', format: 'a4', compress: true, putOnlyUsedFonts: true });
  pdf.addFileToVFS('Cairo-Regular.ttf', cairoArabicFonts.regular);
  pdf.addFont('Cairo-Regular.ttf', 'Cairo', 'normal');
  pdf.addFileToVFS('Cairo-Bold.ttf', cairoArabicFonts.bold);
  pdf.addFont('Cairo-Bold.ttf', 'Cairo', 'bold');
  pdf.addFileToVFS('Caladea-Regular.ttf', caladeaSerifFont.regular);
  pdf.addFont('Caladea-Regular.ttf', 'Caladea', 'normal');
  pdf.setFont('Cairo', 'normal');
  pdf.setFontSize(11);
  return pdf;
}

/** Reads the page the way the extractor does: pdf.js items, then the site's own line builder. */
async function readLine(pdf: jsPDF, pageNumber = 1): Promise<string> {
  const bytes = new Uint8Array(pdf.output('arraybuffer') as ArrayBuffer);
  const document = await getDocument({ data: bytes, useWorkerFetch: false }).promise;
  const page = await document.getPage(pageNumber);
  const content = await page.getTextContent();
  const items = content.items as Array<{ str?: string; transform?: number[]; width?: number }>;
  const lines = buildPdfTextLines(items);
  return (lines[0]?.text || '').normalize('NFKC').replace(/\s+/g, ' ').trim();
}

describe('splitBidiRuns', () => {
  it('keeps a number inside an Arabic line as its own left-to-right run', () => {
    const { base, runs } = splitBidiRuns('صفحة 1 من 7');
    expect(base).toBe('rtl');
    expect(runs.map(run => run.dir)).toEqual(['rtl', 'ltr', 'rtl', 'ltr']);
  });

  it('treats a Latin sentence as left to right', () => {
    expect(splitBidiRuns('The correct answer is B').base).toBe('ltr');
  });
});

describe('drawLogicalText', () => {
  it('writes an Arabic line to the text layer in reading order', async () => {
    const pdf = newDocument();
    drawLogicalText(pdf, 'ما هو التعريف الصحيح؟', 500, 100, { align: 'right' });
    expect(await readLine(pdf)).toBe('ما هو التعريف الصحيح؟');
  });

  it('keeps the reading order of a line with numbers in it', async () => {
    const pdf = newDocument();
    drawLogicalText(pdf, 'صفحة 1 من 7', 500, 100, { align: 'right' });
    expect(await readLine(pdf)).toBe('صفحة 1 من 7');
  });

  it('draws Arabic even when the layout set a Latin face', async () => {
    const pdf = newDocument();
    installLogicalTextLayer(pdf);
    pdf.setFont('Caladea', 'normal');
    pdf.text('ما هو التعريف الصحيح؟', 60, 100);
    // Before the logical layer this line came out of the file with no text at all.
    expect(await readLine(pdf)).toBe('ما هو التعريف الصحيح؟');
  });
});

describe('installLogicalTextLayer', () => {
  it('leaves a Latin line untouched', async () => {
    const pdf = newDocument();
    installLogicalTextLayer(pdf);
    pdf.text('The correct answer is B', 60, 100);
    expect(await readLine(pdf)).toBe('The correct answer is B');
  });

  it('covers every call site on the document', async () => {
    const pdf = newDocument();
    installLogicalTextLayer(pdf);
    pdf.setFont('Cairo', 'bold');
    pdf.setFontSize(12);
    pdf.text('الإجابة الصحيحة: ب', 500, 120, { align: 'right' });
    expect(await readLine(pdf)).toBe('الإجابة الصحيحة: ب');
  });
});
