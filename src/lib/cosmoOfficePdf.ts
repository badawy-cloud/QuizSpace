/**
 * A Word or Excel file as a PDF that carries its text, not a picture of it.
 *
 * The rest of Cosmo's PDFs are drawn on a canvas and placed in the page as an image, which is right for a layout but
 * wrong for a conversion: a student opening "a PDF of my document" expects to select a word and to search it. So the
 * words here are drawn as text with the Cairo font the app already embeds for quiz and chart PDFs, which keeps them
 * selectable and searchable.
 *
 * The review is part of the build, not a flag: nothing drawn, no embedded font, or an image page where text should be
 * all refuse the file instead of handing over a document that looks converted and is not.
 */
import { hasArabic, parseDocument, PdfReviewError } from './cosmoFile';

const MARGIN = 48;
const LINE = 19;

export interface OfficeTextPdfSpec { title: string; content: string }

export async function buildOfficeTextPdf(spec: OfficeTextPdfSpec): Promise<Blob> {
  // Loaded on demand so jsPDF and the 243KB Cairo font stay out of the main bundles.
  const [{ jsPDF }, { cairoArabicFonts }] = await Promise.all([
    import('jspdf'),
    import('./pdfFonts/cairoArabicFonts'),
  ]);
  // Uncompressed on purpose: the worker rewrites the font's ToUnicode map on the way to storage, and that map has to
  // be readable there. The file is still small (tens of KB) because only the glyphs used are embedded.
  const pdf = new jsPDF({ orientation: 'portrait', unit: 'pt', format: 'a4', compress: false, putOnlyUsedFonts: true });
  pdf.addFileToVFS('Cairo-Regular.ttf', cairoArabicFonts.regular);
  pdf.addFont('Cairo-Regular.ttf', 'Cairo', 'normal');
  pdf.addFileToVFS('Cairo-Bold.ttf', cairoArabicFonts.bold);
  pdf.addFont('Cairo-Bold.ttf', 'Cairo', 'bold');
  pdf.setFont('Cairo', 'normal');
  // Keep logical order: jsPDF's Arabic preprocessing shapes the glyphs, and marking the output visual reverses
  // mixed Arabic and Latin lines.
  pdf.setR2L(false);

  const pageW = pdf.internal.pageSize.getWidth();
  const pageH = pdf.internal.pageSize.getHeight();
  const right = pageW - MARGIN;
  const width = pageW - MARGIN * 2;
  let y = MARGIN;
  let drawn = 0;

  const ensure = (height: number) => { if (y + height > pageH - MARGIN) { pdf.addPage(); y = MARGIN; } };

  const write = (text: string, size: number, style: 'normal' | 'bold', color: [number, number, number], gapAfter: number, bullet = '') => {
    const body = bullet ? `${bullet} ${text}` : text;
    if (!body.trim()) return;
    pdf.setFont('Cairo', style);
    pdf.setFontSize(size);
    pdf.setTextColor(color[0], color[1], color[2]);
    const lines = pdf.splitTextToSize(body, width) as string[];
    for (const line of lines) {
      ensure(LINE);
      const rtl = hasArabic(line);
      pdf.text(line, rtl ? right : MARGIN, y + size, { align: rtl ? 'right' : 'left' });
      y += LINE;
      drawn += 1;
    }
    y += gapAfter;
  };

  write(spec.title, 18, 'bold', [15, 118, 110], 4);
  write('من إعداد كوزمو · Quiz Space', 9.5, 'normal', [100, 116, 139], 16);

  const blocks = parseDocument(spec.content);
  for (const block of blocks) {
    if (block.kind === 'h1') write(block.text, 15, 'bold', [15, 23, 42], 10);
    else if (block.kind === 'h2') write(block.text, 13, 'bold', [15, 23, 42], 8);
    else if (block.kind === 'h3') write(block.text, 12, 'bold', [15, 23, 42], 6);
    else if (block.kind === 'li') write(block.text, 11.5, 'normal', [30, 41, 59], 4, block.marker);
    else if (block.kind === 'callout') {
      // No boxes in a text conversion: the box flattens to its title line plus its items.
      write(block.title, 11.5, 'bold', [13, 92, 76], 3);
      for (const item of block.items) write(item.text, 11.5, 'normal', [30, 41, 59], 4, item.marker ?? '');
    } else if (block.kind === 'table') {
      // Rows flatten to pipe-joined lines so every cell stays selectable text.
      write(block.header.join(' | '), 11.5, 'bold', [15, 23, 42], 4);
      for (const row of block.rows) write(row.join(' | '), 11.5, 'normal', [30, 41, 59], 4);
    } else write(block.text, 11.5, 'normal', [30, 41, 59], 8);
  }

  const pages = pdf.getNumberOfPages();
  // A page with only a title is not a conversion of anything: the file's own text has to be on it.
  if (!blocks.length || !drawn) throw new PdfReviewError([1], pages);
  const bytes = new Uint8Array(pdf.output('arraybuffer') as ArrayBuffer);
  const raw = new TextDecoder('latin1').decode(bytes);
  // Real text needs the font in the file and a map from glyphs back to characters.
  if (!/\/Cairo/.test(raw) || !/ToUnicode/.test(raw)) throw new PdfReviewError([1], pages);
  // A conversion must not become a picture of the page again.
  if (/\/DCTDecode/.test(raw)) throw new PdfReviewError([1], pages);
  return new Blob([bytes], { type: 'application/pdf' });
}
