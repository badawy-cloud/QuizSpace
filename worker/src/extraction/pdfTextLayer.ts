/**
 * A PDF's own text layer, with the font weight of every line.
 *
 * The create page used to rasterise every PDF and OCR the images, which threw away the text layer the
 * file already had: bold disappeared, numbers came back reordered, and the analyser was blamed for
 * surviving damage we had done. This reads the layer directly and reports the weight, so an answer
 * marked in bold is read from the file instead of guessed by a model.
 *
 * Font weight is only resolvable after `getOperatorList()`: before that, `commonObjs.get(fontName)`
 * returns nothing for every span. The font object's `bold` flag is undefined in this build, so the
 * BaseFont name is what says SemiBold / Bold / Black / Heavy.
 */
import { getDocument, OPS } from 'unpdf/pdfjs';
import { extractPdfTextContent } from '../documentExtraction';
import { redFlagsForItems, buildPdfTextLines, COLUMN_BREAK } from '../pdfTextLines';

export interface PdfLine {
  text: string;
  bold: boolean;
  /** The line's font size and vertical position, so a heading can be read from how the page looks. */
  size?: number;
  y?: number;
  /** The file printed this line in red. */
  red?: boolean;
  /** The line's horizontal extent, so a two-column page can be read column by column. */
  x?: number;
  right?: number;
}

export interface PdfTextLayer {
  /** Which path produced the text: the file's own layer, or page OCR when there was none. */
  path: 'text' | 'ocr';
  pages: number;
  text: string;
  /** Every line of the document in order, each knowing whether the file set it in a heavier face. */
  lines: PdfLine[];
  /** The bold lines alone, for callers that only want to know which lines carried weight. */
  boldLines: string[];
  /** Pages read as two columns, left column then right column. */
  twoColumnPages?: number[];
  chars: number;
}

const BOLD_FONT = /bold|semibold|black|heavy|extrabold|demi/iu;

export function isBoldFontName(name: string): boolean {
  return BOLD_FONT.test(name.replace(/^[A-Z]{6}\+/, ''));
}

/**
 * Read the layer. Returns null when the file has no usable text layer, so the caller can fall back to
 * page OCR rather than shipping an empty read.
 */
/**
 * Read a two-column page the way a person does: the left column down, then the right column down.
 *
 * A PDF stores text in drawing order, and on a two-column sheet that order alternates between the
 * columns line by line, so every stem was cut in half and paired with a question from the other column.
 * The columns are found by where the lines sit, not by guessing: a clear empty band down the middle of
 * the page with text on both sides of it. A page that does not show that band is left exactly as it was.
 */
export function readColumns(lines: PdfLine[]): { lines: PdfLine[]; columns: number } {
  const placed = lines
    .map((line, index) => ({ line, index, left: line.x, right: line.right }))
    .filter(entry => typeof entry.left === 'number' && typeof entry.right === 'number') as Array<{ line: PdfLine; index: number; left: number; right: number }>;
  if (placed.length < 8) return { lines, columns: 1 };
  const widest = Math.max(...placed.map(entry => entry.right));
  const leftEdge = Math.min(...placed.map(entry => entry.left));
  const middle = leftEdge + (widest - leftEdge) / 2;
  const tolerance = (widest - leftEdge) * 0.02;
  const left = placed.filter(entry => entry.right <= middle + tolerance);
  const right = placed.filter(entry => entry.left >= middle - tolerance);
  if (left.length < 3 || right.length < 3 || left.length + right.length < placed.length * 0.9) {
    return { lines, columns: 1 };
  }
  const byOrder = (a: { index: number }, b: { index: number }) => a.index - b.index;
  const leftLines = left.slice().sort(byOrder).map(entry => entry.line);
  const rightLines = right.slice().sort(byOrder).map(entry => entry.line);
  const spanning = lines.filter(line => !leftLines.includes(line) && !rightLines.includes(line));
  return { lines: [...leftLines, { text: COLUMN_BREAK, bold: false }, ...rightLines, ...spanning], columns: 2 };
}

export async function readPdfTextLayer(data: Uint8Array): Promise<PdfTextLayer | null> {
  const text = await extractPdfTextContent(data);
  if (!text || text.trim().length < 40) return null;
  let pages = 0;
  const boldLines: string[] = [];
  const lines: PdfLine[] = [];
  const twoColumnPages: number[] = [];
  try {
    const pdf = await getDocument({ data: data.slice(), useWorkerFetch: false }).promise;
    pages = pdf.numPages;
    const pageText: string[] = [];
    for (let n = 1; n <= pages; n += 1) {
      const page = await pdf.getPage(n);
      // Fonts resolve only after the page's operator list has been read.
      const opList = await page.getOperatorList();
      const content = await page.getTextContent();
      type Item = { str?: string; fontName?: string; transform?: number[]; width?: number };
      const items = content.items as Item[];
      const names = new Map<number, string>();
      items.forEach((item, index) => {
        try {
          const font = page.commonObjs.get(String(item.fontName || ''));
          names.set(index, String((font as { name?: string } | null)?.name || ''));
        } catch {
          names.set(index, '');
        }
      });
      // The body line builder decides what a line is; bold is read on the same lines, not on a second
      // reading of the page, so the text and its weight always line up.
      // The answer mark's colour lives in the operator list, placed by the text matrix, and is read on the
      // same items the lines are built from.
      let redFlags: boolean[] = [];
      try {
        redFlags = redFlagsForItems(items, opList.fnArray as number[], opList.argsArray as unknown[][], {
          showText: [OPS.showText, OPS.showSpacedText],
          rgb: [OPS.setFillRGBColor],
          gray: [OPS.setFillGray],
          cmyk: [OPS.setFillCMYKColor],
          matrix: [OPS.setTextMatrix],
        });
      } catch {
        redFlags = [];
      }
      const builtAll = buildPdfTextLines(items.map((item, index) => ({ ...item, bold: isBoldFontName(names.get(index) || ''), red: redFlags[index] === true })));
      const columnsRead = readColumns(builtAll);
      const built = columnsRead.lines;
      if (columnsRead.columns === 2) twoColumnPages.push(n);
      pageText.push(built.map(line => line.text).join('\n'));
      for (const line of built) {
        const text = line.text.trim();
        if (!text) continue;
        lines.push({ text, bold: line.bold, red: line.red, size: line.size, y: line.y });
        if (line.bold) boldLines.push(text);
      }
    }
    const rebuilt = pageText.join('\n').trim();
    // One pipeline wins: when the line builder produced usable text, it is the text, so bold and body
    // come from the same read.
    return {
      path: 'text',
      pages,
      text: rebuilt.length >= text.trim().length * 0.5 ? rebuilt : text,
      lines,
      boldLines,
      twoColumnPages,
      chars: text.length,
    };
  } catch {
    return { path: 'text', pages, text, lines: [], boldLines: [], chars: text.length };
  }
}
