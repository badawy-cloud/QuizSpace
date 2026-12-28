/** The few fields of a pdf.js text item that line rebuilding needs. */
export interface PdfTextItemLike {
  str?: string;
  transform?: number[];
  width?: number;
  /** Set by a caller that already knows the weight of this item, such as the browser's pdfjs read. */
  bold?: boolean;
  /** The file drew this item in red. */
  red?: boolean;
}

const ARABIC_RE = /[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/u;
const PRESENTATION_RE = /[\uFB50-\uFDFF\uFE70-\uFEFF]/u;
/** Letters that make a run read as Arabic rather than as symbols that happen to sit in the block. */
const ARABIC_LETTER = /[\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]/;
const LATIN_OR_ARABIC_LETTER = /[A-Za-z\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]/g;
const LINE_TOLERANCE = 3;

/**
 * True when a line's items already arrive in reading order: an Arabic line in logical order writes
 * each glyph left of the previous one, so the stream runs right to left.
 */
function isLogicalStream(items: Array<{ x: number }>): boolean {
  let descending = 0;
  for (let index = 1; index < items.length; index += 1) {
    if (items[index].x <= items[index - 1].x + 0.5) descending += 1;
  }
  return descending >= items.length - 1 - Math.max(1, Math.floor(items.length * 0.1));
}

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
  /** The line was printed in red: on a key that is the marked answer. */
  red: boolean;
  /**
   * The line was set in a heavier face than the page's body text.
   *
   * This is a boolean because the caller supplies the weight test. A paper that sets its question
   * stems in SemiBold and marks the answer option in Bold cannot be read with a boolean alone: the
   * caller has to compare the option's weight against the stem's, not ask "is this bold".
   */
  bold: boolean;
  /** The line's own font size (median of its items) and vertical position on the page. */
  size?: number;
  y?: number;
}

/**
 * The same line rebuilding as `pdfItemsToText`, but keeping the weight of each line.
 *
 * Bold has to come out of THIS function rather than a second read of the page: a second pass repairs
 * the glyphs its own way, and the two texts then differ by a letter and cannot be matched at all.
 * `isBold` is asked about each item; a line is bold when most of its items are.
 */
export { COLUMN_BREAK } from './pdfColumns';

export function buildPdfTextLines(items: PdfTextItemLike[], isBold?: (item: PdfTextItemLike) => boolean): PdfTextLine[] {
  const placed: Array<{ str: string; x: number; y: number; right: number; size: number; order: number; bold: boolean; red: boolean }> = [];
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
      red: Boolean(item.red),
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

  const out: PdfTextLine[] = lines.flatMap(line => {
    const joined = line.items.map(i => i.str).join('');
    const arabicChars = (joined.match(new RegExp(ARABIC_RE.source, 'gu')) || []).length;
    const latinChars = (joined.match(/[A-Za-z]/g) || []).length;
    const rtl = arabicChars > latinChars;
    // A layer written in logical order emits an Arabic line right to left: every item starts left of
    // the one before it. Sorting that by position would undo the order the file already has, so the
    // stream order is kept when it is already the reading order. A layer written in visual order (the
    // usual case, and what jsPDF produced before) runs the other way and is sorted below.
    const orderedAll = rtl && line.items.length > 1 && isLogicalStream(line.items)
      ? [...line.items]
      : [...line.items].sort((a, b) => (rtl ? b.right - a.right || a.order - b.order : a.x - b.x || a.order - b.order));
    // Two options can sit side by side on one baseline in two columns ("a- Buller    b- Doe"), with
    // only one of them set in bold because it is the answer. Joined into one line, the pair read as a
    // single option and the line's bold flag belonged to both. A wide gap before a fresh option marker,
    // on a line that already starts with one, is a column boundary: each option becomes its own line
    // carrying its own weight.
    const OPTION_START = /^\s*(?:[a-fA-F]|\d{1,2})\s*[-).:]\s+\S/u;
    const groups: Array<typeof orderedAll> = [];
    for (const item of orderedAll) {
      // A spacer item can carry the whole column gap as its width (" " 255pt wide between the two
      // options), which hides the boundary and votes in the bold count. The gap logic below puts the
      // space back where words need one.
      if (!item.str.trim()) continue;
      const group = groups[groups.length - 1];
      const prev = group?.[group.length - 1];
      const gap = prev ? (rtl ? prev.x - item.right : item.x - prev.right) : 0;
      const groupText = group ? group.map(i => i.str).join('') : '';
      if (group && prev && gap > 12 && OPTION_START.test(item.str) && OPTION_START.test(groupText)) {
        groups.push([item]);
      } else if (group) {
        group.push(item);
      } else {
        groups.push([item]);
      }
    }
    return groups.map(ordered => {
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
    const boldCount = ordered.filter(item => item.bold).length;
    // A key often colours only the answer's own words, leaving its label black ("C) Progesterone"), so
    // red is measured over the line's characters rather than its item count.
    const chars = ordered.filter(item => item.str.trim()).reduce((total, item) => total + item.str.trim().length, 0);
    const redChars = ordered.filter(item => item.red).reduce((total, item) => total + item.str.trim().length, 0);
    // The line's own size and position, so a heading can be read from how the page looks rather than
    // from how its sentences end.
    const sizes = ordered.map(item => item.size).filter(size => Number.isFinite(size) && size > 0).sort((a, b) => a - b);
    const left = Math.min(...ordered.map(item => item.x));
    const right = Math.max(...ordered.map(item => item.right));
    return {
      text: PRESENTATION_RE.test(text) || rtl ? normalizeLine(text) : text.replace(/\s+/g, ' ').trim(),
      bold: boldCount * 2 >= ordered.length,
      red: chars > 0 && redChars * 3 >= chars,
      x: Number.isFinite(left) ? left : undefined,
      right: Number.isFinite(right) ? right : undefined,
      size: sizes.length ? sizes[Math.floor(sizes.length / 2)] : undefined,
      y: ordered.length ? ordered[0].y : undefined,
    };
    });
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

/**
 * Which script a text is written in, as the share of its letters that are Arabic.
 *
 * Letters alone: digits, punctuation and the Arabic-Indic numerals an Arabic page carries say nothing
 * about the language of the page. A bilingual page whose Arabic is a minority annotation is an English
 * page carrying Arabic, not an Arabic page - the distinction this whole guard turns on.
 */
export function arabicLetterShare(text: string): number {
  const letters = String(text ?? '').match(LATIN_OR_ARABIC_LETTER) || [];
  if (!letters.length) return 0;
  return letters.filter(char => ARABIC_LETTER.test(char)).length / letters.length;
}

/** True when Arabic text looks like real words instead of detached single letters or glyph soup. */
export function looksReadable(text: string): boolean {
  const words = text.split(/\s+/).filter(Boolean);
  if (words.length < 5) return false;
  const single = words.filter(w => w.length === 1 && ARABIC_RE.test(w)).length;
  if (single / words.length >= 0.35) return false;
  // Words of one and two letters throughout are detached glyphs, not words.
  const total = words.reduce((sum, word) => sum + word.length, 0);
  if (total / words.length < 2.2) return false;
  // A layer read through a broken glyph map is a third of it symbol noise; a real document, even a
  // mixed Arabic/English one, stays in the low single figures.
  return glyphNoiseRatio(text) <= 0.12;
}

/**
 * The one rule for "this page's own text layer is not the document": true when it is unreadable.
 *
 * A page is judged by its own script. An Arabic page is judged by whether its Arabic reads as words. An
 * English page - and a bilingual page whose Arabic is the minority annotation - is not judged as Arabic
 * at all: its Arabic is a heading over a clean layer, and demanding that the page be mostly Arabic
 * rejected every bilingual document as "unreadable Arabic" - an Arabic/English review guide whose
 * English carried most of the letters was thrown away whole and read again as images at vision cost.
 * The scripts are counted over letters, so a page of mostly numbers and punctuation is not mistaken for
 * an English one.
 *
 * This is the rule the browser's page-by-page scan path applies (`isUnreadableArabicLayer` in
 * src/lib/pdfTextLayerRejection.ts delegates here), applied where the layer is first read, so the worker
 * and the browser cannot drift apart on what "unreadable" means.
 */
export function isUnreadableTextLayer(text: string): boolean {
  const value = String(text ?? '');
  if (!value.trim()) return false;
  // Only a page whose own script is Arabic is judged. A page with no Arabic has no Arabic to be
  // unreadable, and drawing it would trade a correct read for a slower, lossier one.
  if (!ARABIC_RE.test(value)) return false;
  if (arabicLetterShare(value) < 0.5) return false;
  // Glyph noise is judged however little text there is: a layer read through a broken font map is symbol
  // soup whatever its word count.
  if (glyphNoiseRatio(value) > 0.12) return true;
  // Too little to judge is not the same as unreadable. A cover page carrying a short Arabic title is not
  // a broken layer, and rejecting it would send a whole document to vision over one caption.
  if (value.split(/\s+/).filter(Boolean).length < 5) return false;
  return !looksReadable(value);
}

const NOISE_ALLOWED = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFFA-Za-z0-9\s\u2000-\u206F\u00A0-\u00BF\u060C\u061B\u061F\u066A-\u066D\u2010-\u2027\u2030-\u205E\u2190-\u21FF]/;

/**
 * The share of a text layer that is not letters, digits or punctuation.
 *
 * A PDF whose font carries no usable glyph map returns its text as Greek, Hebrew, IPA and symbol
 * noise around the few words it did map. That noise is the signal: the layer is there, and it is not
 * the document.
 */
export function glyphNoiseRatio(text: string): number {
  const visible = String(text || '').replace(/\s+/g, '');
  if (!visible.length) return 0;
  const noise = Array.from(visible).filter(char => !NOISE_ALLOWED.test(char)).length;
  return noise / visible.length;
}

const MIRROR: Record<string, string> = {
  '(': ')', ')': '(', '[': ']', ']': '[', '{': '}', '}': '{', '<': '>', '>': '<', '«': '»', '»': '«',
};
const ARABIC_WORD = /[\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]+/g;
const LATIN_RUN = /[A-Za-z0-9\u0660-\u0669]+(?:[.,:][A-Za-z0-9]+)*/g;

/**
 * True when a line reads right to left the wrong way round: the whole line was stored in visual order.
 *
 * No Arabic word begins with a ta-marbuta, and the definite article «ال» belongs at the front of a
 * word; in a reversed line both appear at the end instead. Two such words against no natural article
 * is enough, which is what a page of reversed Arabic looks like.
 */
export function isReversedArabicLine(line: string): boolean {
  const words = String(line || '').match(ARABIC_WORD) || [];
  if (words.length < 3) return false;
  let broken = 0;
  let natural = 0;
  for (const word of words) {
    if (/^ة/.test(word)) broken += 2;
    if (word.length > 3 && /لا$/.test(word)) broken += 1;
    if (word.length > 3 && /^ال/.test(word)) natural += 1;
  }
  return broken >= 2 && broken > natural;
}

/** Puts a line stored in visual order back into reading order, brackets and Latin runs included. */
export function reverseVisualLine(line: string): string {
  const reversed = Array.from(String(line || '')).reverse().map(char => MIRROR[char] ?? char).join('');
  return reversed.replace(LATIN_RUN, run => Array.from(run).reverse().join(''));
}

/**
 * Which text items the page drew in red, matched by position.
 *
 * Colour never reaches the text: it is set once per run with a fill-colour operator, and the `showText`
 * calls that follow inherit it. The operator list cannot be walked in step with the text items either:
 * pdf.js merges adjacent runs into one item (dr-mona page 1: 55 items against 97 showText calls), so
 * counting in order puts the colour on the wrong option. Each `showText` is therefore placed by the text
 * matrix in force when it runs, and each item takes the colour of the nearest run within a small
 * tolerance. An item with no run near it stays black, which is the safe reading.
 */
export function redFlagsForItems(
  items: Array<{ transform?: number[] }>,
  fnArray: number[],
  argsArray: unknown[][],
  codes: { showText: number[]; rgb: number[]; gray: number[]; cmyk: number[]; matrix: number[] },
  tolerance = 2,
): boolean[] {
  const runs: Array<{ x: number; y: number; red: boolean }> = [];
  let matrix: number[] = [1, 0, 0, 1, 0, 0];
  let red = false;
  for (let i = 0; i < fnArray.length; i += 1) {
    const fn = fnArray[i];
    const args = (argsArray[i] || []) as unknown[];
    if (codes.matrix.includes(fn)) {
      // pdf.js hands the matrix over as a single object with numeric keys (a Float32Array in transit),
      // not as six positional arguments.
      const first = args[0] as ArrayLike<unknown> | undefined;
      const firstLength = first ? Number((first as { length?: number }).length || 0) : 0;
      const raw = firstLength >= 6 ? first! : (args as unknown as ArrayLike<unknown>);
      if (Number((raw as { length?: number }).length || 0) >= 6) matrix = [0, 1, 2, 3, 4, 5].map(index => Number(raw[index]) || 0);
    } else if (codes.rgb.includes(fn) || codes.gray.includes(fn) || codes.cmyk.includes(fn)) {
      red = isRedFill(args);
    } else if (codes.showText.includes(fn)) {
      runs.push({ x: matrix[4], y: matrix[5], red });
    }
  }
  return items.map(item => {
    const t = item.transform;
    if (!Array.isArray(t) || !runs.length) return false;
    const x = Number(t[4]) || 0;
    const y = Number(t[5]) || 0;
    let best: { red: boolean; distance: number } | null = null;
    for (const run of runs) {
      const distance = Math.hypot(run.x - x, run.y - y);
      if (distance <= tolerance && (!best || distance < best.distance)) best = { red: run.red, distance };
    }
    return best ? best.red : false;
  });
}

/**
 * Read a fill-colour operator. The PDF spec writes components as numbers, but pdf.js normalises the
 * common case to a CSS colour string ("#ff0000"), so both shapes have to be read.
 */
function isRedFill(args: unknown[]): boolean {
  const first = args[0];
  if (typeof first === 'string') {
    const hex = /^#?([0-9a-f]{6})$/iu.exec(first.trim());
    if (!hex) return false;
    const value = Number.parseInt(hex[1], 16);
    return isRedRgb(((value >> 16) & 255) / 255, ((value >> 8) & 255) / 255, (value & 255) / 255);
  }
  const values = args.map(value => (Number.isFinite(value as number) ? Number(value) : 0));
  if (values.length >= 4) return isRedCmyk(values[0], values[1], values[2], values[3]);
  if (values.length === 3) return isRedRgb(values[0], values[1], values[2]);
  return false;
}

/** Red is a hue decision, not a brightness one: it has to be clearly the reddest channel. */
function isRedRgb(r: number, g: number, b: number): boolean {
  const [rr, gg, bb] = [r, g, b].map(value => (Number.isFinite(value) ? Number(value) : 0));
  return rr > 0.5 && rr - Math.max(gg, bb) > 0.25 && gg < 0.6 && bb < 0.6;
}

function isRedCmyk(c: number, m: number, y: number, k: number): boolean {
  const values = [c, m, y, k].map(value => (Number.isFinite(value) ? Number(value) : 0));
  const [cc, mm, yy, kk] = values;
  return mm > 0.5 && yy < 0.35 && cc < 0.35 && kk < 0.5;
}
