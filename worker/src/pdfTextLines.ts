/** The few fields of a pdf.js text item that line rebuilding needs. */
export interface PdfTextItemLike {
  str?: string;
  transform?: number[];
  width?: number;
  /** Set by a caller that already knows the weight of this item, such as the browser's pdfjs read. */
  bold?: boolean;
}

const ARABIC_RE = /[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/u;
const PRESENTATION_RE = /[\uFB50-\uFDFF\uFE70-\uFEFF]/u;
const LINE_TOLERANCE = 3;

/**
 * Rebuilds readable lines from pdf.js text items.
 *
 * Arabic PDFs usually store one glyph per item in visual (left to right) order, often as presentation
 * forms. Normalizing each item alone and joining them with spaces breaks every word into single letters
 * and flips the order. Here items are grouped into lines by their vertical position, ordered by their
 * horizontal position (right to left on Arabic lines), joined without extra spaces, and only then
 * normalized as one string. Items without a position fall back to the original reading order.
 */
export interface PdfTextLine {
  text: string;
  /**
   * The line was set in a heavier face than the page's body text.
   *
   * This is a boolean because the caller supplies the weight test. A paper that sets its question
   * stems in SemiBold and marks the answer option in Bold cannot be read with a boolean alone: the
   * caller has to compare the option's weight against the stem's, not ask "is this bold".
   */
  bold: boolean;
}

/**
 * The same line rebuilding as `pdfItemsToText`, but keeping the weight of each line.
 *
 * Bold has to come out of THIS function rather than a second read of the page: a second pass repairs
 * the glyphs its own way, and the two texts then differ by a letter and cannot be matched at all.
 * `isBold` is asked about each item; a line is bold when most of its items are.
 */
export function buildPdfTextLines(items: PdfTextItemLike[], isBold?: (item: PdfTextItemLike) => boolean): PdfTextLine[] {
  const placed: Array<{ str: string; x: number; y: number; right: number; size: number; order: number; bold: boolean }> = [];
  items.forEach((item, order) => {
    const str = String(item.str ?? '');
    if (!str) return;
    const t = item.transform;
    const x = Array.isArray(t) ? Number(t[4]) || 0 : 0;
    placed.push({
      str,
      x,
      y: Array.isArray(t) ? Number(t[5]) || 0 : 0,
      right: x + (Number(item.width) || 0),
      size: Array.isArray(t) ? Math.hypot(Number(t[0]) || 0, Number(t[1]) || 0) : 0,
      order,
      bold: Boolean(isBold ? isBold(item) : item.bold),
    });
  });
  if (placed.length === 0) return [];

  const lines: Array<{ y: number; items: typeof placed }> = [];
  for (const item of placed) {
    const last = lines[lines.length - 1];
    const line = last && Math.abs(last.y - item.y) <= LINE_TOLERANCE
      ? last
      : lines.slice(-4).find(l => Math.abs(l.y - item.y) <= LINE_TOLERANCE);
    if (line) line.items.push(item);
    else lines.push({ y: item.y, items: [item] });
  }
  lines.sort((a, b) => b.y - a.y);

  const out: PdfTextLine[] = lines.map(line => {
    const joined = line.items.map(i => i.str).join('');
    const arabicChars = (joined.match(new RegExp(ARABIC_RE.source, 'gu')) || []).length;
    const latinChars = (joined.match(/[A-Za-z]/g) || []).length;
    const rtl = arabicChars > latinChars;
    const ordered = [...line.items].sort((a, b) => (rtl ? b.right - a.right || a.order - b.order : a.x - b.x || a.order - b.order));
    let text = '';
    ordered.forEach((it, idx) => {
      if (idx > 0) {
        const prev = ordered[idx - 1];
        const gap = rtl ? prev.x - it.right : it.x - prev.right;
        // A word gap is about a quarter of the font size in the renderers that emit no space items at
        // all (wkhtmltopdf: exactly 3 points at 11.5pt, with 0 between the glyphs of one word). At 0.3
        // those words ran together into one unreadable string, so the threshold sits under the gap the
        // renderer actually leaves and still clears every within-word gap seen so far.
        const threshold = 0.2 * (it.size || prev.size || 10);
        if (gap > threshold && !/\s$/.test(text) && !/^\s/.test(it.str)) text += ' ';
      }
      text += it.str;
    });
    const boldCount = line.items.filter(item => item.bold).length;
    return {
      text: PRESENTATION_RE.test(text) || rtl ? normalizeLine(text) : text.replace(/\s+/g, ' ').trim(),
      bold: boldCount * 2 >= line.items.length,
    };
  });
  return out.filter(line => line.text);
}

export function pdfItemsToText(items: PdfTextItemLike[]): string {
  return buildPdfTextLines(items).map(line => line.text).join('\n');
}

/**
 * Extractors map the lam-alef ligature and final "لى" to the wrong letter order ("اإلنسان", "إىل").
 * Neither pattern occurs in real Arabic, so the swap is safe.
 */
function fixLigatureOrder(text: string): string {
  return text.replace(/ا([أإآ])ل/gu, 'ال$1').replace(/ىل(?![\u0621-\u064A])/gu, 'لى');
}

function normalizeLine(text: string): string {
  return fixLigatureOrder(text.normalize('NFKC')).replace(/[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069\ufeff]/g, '').replace(/\s+/g, ' ').trim();
}

/** True when text looks like real Arabic words instead of detached single letters. */
export function looksReadable(text: string): boolean {
  const words = text.split(/\s+/).filter(Boolean);
  if (words.length < 5) return false;
  const single = words.filter(w => w.length === 1 && ARABIC_RE.test(w)).length;
  return single / words.length < 0.35;
}
