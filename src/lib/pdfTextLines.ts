import { normalizeArabicText } from './arabicText';

/** The few fields of a pdf.js text item that line rebuilding needs. */
export interface PdfTextItemLike {
  str?: string;
  transform?: number[];
  width?: number;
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
export function pdfItemsToText(items: PdfTextItemLike[]): string {
  const placed: Array<{ str: string; x: number; y: number; right: number; size: number; order: number }> = [];
  items.forEach((item, order) => {
    const str = String(item.str ?? '');
    if (!str) return;
    const t = item.transform;
    const x = Array.isArray(t) ? Number(t[4]) || 0 : 0;
    placed.push({ str, x, y: Array.isArray(t) ? Number(t[5]) || 0 : 0, right: x + (Number(item.width) || 0), size: Array.isArray(t) ? Math.hypot(Number(t[0]) || 0, Number(t[1]) || 0) : 0, order });
  });
  if (placed.length === 0) return '';

  const lines: Array<{ y: number; items: typeof placed }> = [];
  for (const item of placed) {
    const last = lines[lines.length - 1];
    // Items arrive roughly top to bottom; compare with the most recent lines to tolerate small baseline shifts.
    const line = last && Math.abs(last.y - item.y) <= LINE_TOLERANCE
      ? last
      : lines.slice(-4).find(l => Math.abs(l.y - item.y) <= LINE_TOLERANCE);
    if (line) line.items.push(item);
    else lines.push({ y: item.y, items: [item] });
  }
  lines.sort((a, b) => b.y - a.y);

  const out = lines.map(line => {
    const joined = line.items.map(i => i.str).join('');
    const arabicChars = (joined.match(new RegExp(ARABIC_RE.source, 'gu')) || []).length;
    const latinChars = (joined.match(/[A-Za-z]/g) || []).length;
    const rtl = arabicChars > latinChars;
    const ordered = [...line.items].sort((a, b) => (rtl ? b.right - a.right || a.order - b.order : a.x - b.x || a.order - b.order));
    // Some generators draw words without space glyphs: add one where the visual gap is wide.
    let text = '';
    ordered.forEach((it, idx) => {
      if (idx > 0) {
        const prev = ordered[idx - 1];
        const gap = rtl ? prev.x - it.right : it.x - prev.right;
        const threshold = 0.3 * (it.size || prev.size || 10);
        if (gap > threshold && !/\s$/.test(text) && !/^\s/.test(it.str)) text += ' ';
      }
      text += it.str;
    });
    // Positioned forms are already in drawing order here, so only compatibility-fold them; never re-reverse.
    return PRESENTATION_RE.test(text) || rtl ? normalizeLine(text) : text.replace(/\s+/g, ' ').trim();
  });
  return out.filter(Boolean).join('\n');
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
/**
 * The rule for "this page's own layer is not the document" is the worker's, imported rather than copied.
 *
 * The worker applies it when it reads a PDF's own text layer; this side applies it to a page of a scan.
 * Two copies of a readability rule drift until the same page is readable on one side and unreadable on
 * the other, which is how a bilingual paper became a dead end on the phone.
 */
export { isUnreadableTextLayer, arabicLetterShare } from '../../worker/src/pdfTextLines';

export function looksReadable(text: string): boolean {
  const words = text.split(/\s+/).filter(Boolean);
  if (words.length < 5) return false;
  const single = words.filter(w => w.length === 1 && ARABIC_RE.test(w)).length;
  return single / words.length < 0.35;
}
