/**
 * Where a figure sits on the paper and which question it belongs to - the layout half of figure
 * attachment, with no pdf.js import, so the worker (unpdf) and the browser (pdfjs-dist) share
 * one reading of the page instead of drifting copies.
 */

export interface QuestionStart {
  page: number;
  y: number;
  paperNumber: number;
}

export interface PlacedImageRect {
  name: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

const ARABIC_DIGITS = '٠١٢٣٤٥٦٧٨٩';
function toWesternDigits(text: string): string {
  return text.replace(/[٠-٩]/g, digit => String(ARABIC_DIGITS.indexOf(digit)));
}

/**
 * A line that opens a numbered question: "1. ...", "١٢) ...", "Q3: ...", "(4) ...".
 * The stem must carry words, so an answer-key row ("1 D 12 C") or a lone number never opens one.
 */
export function questionStartNumber(line: string): number | null {
  const text = toWesternDigits(String(line || '')).trim();
  const match = text.match(/^(?:q(?:uestion)?\s*)?\(?\s*(\d{1,3})\s*[.)\]:\-]\s*(\S.*)$/iu)
    || text.match(/^السؤال\s*(?:رقم\s*)?(\d{1,3})\s*[:.)\-]?\s*(\S.*)$/u);
  if (!match) return null;
  const rest = match[2].trim();
  // A key row or a contents row is numbers and single letters; a stem is words.
  if (rest.length < 8 || !/[A-Za-z\u0600-\u06FF]{3,}/u.test(rest)) return null;
  if (/^(?:[A-Da-dأ-د]\s+){2,}/u.test(rest)) return null;
  const number = Number(match[1]);
  return Number.isInteger(number) && number > 0 ? number : null;
}

/**
 * Keep only the starts that form the paper's own sequence. Numbered options ("1. ... 2. ...")
 * inside a question would otherwise steal its figure; a real next question is the previous
 * number plus one, or a section restarting at 1.
 */
export function sequenceStarts(candidates: QuestionStart[]): QuestionStart[] {
  const starts: QuestionStart[] = [];
  for (const candidate of candidates) {
    const previous = starts.at(-1);
    if (!previous) {
      starts.push(candidate);
      continue;
    }
    if (candidate.paperNumber === previous.paperNumber + 1) starts.push(candidate);
    else if (candidate.paperNumber === 1 && previous.paperNumber > 1) starts.push(candidate);
    // A paper whose first printed question is not 1 (a partial bank) still sequences from there.
    else if (starts.length === 1 && candidate.paperNumber > previous.paperNumber) starts.push(candidate);
  }
  return starts;
}

/** Which question an image belongs to: the last stem started above it in reading order. */
export function figureOwner(starts: QuestionStart[], image: { page: number; centreY: number }): number | null {
  let owner: number | null = null;
  for (const start of starts) {
    if (start.page < image.page || (start.page === image.page && start.y >= image.centreY)) {
      owner = start.paperNumber;
    } else {
      break;
    }
  }
  return owner;
}

type Matrix = [number, number, number, number, number, number];
function multiply(m: Matrix, n: Matrix): Matrix {
  return [
    m[0] * n[0] + m[1] * n[2],
    m[0] * n[1] + m[1] * n[3],
    m[2] * n[0] + m[3] * n[2],
    m[2] * n[1] + m[3] * n[3],
    m[4] * n[0] + m[5] * n[2] + n[4],
    m[4] * n[1] + m[5] * n[3] + n[5],
  ];
}

/** Painted image rects on one page, from the operator list's own transforms. */
export function placedImages(fnArray: number[], argsArray: unknown[][], ops: Record<string, number>): Array<{ name: string; x: number; y: number; width: number; height: number }> {
  const paint = new Set([
    ops.paintImageXObject, ops.paintJpegXObject, ops.paintInlineImageXObject,
    ops.paintImageXObjectRepeat, ops.paintImageMaskXObject,
  ].filter((value): value is number => typeof value === 'number'));
  const images: Array<{ name: string; x: number; y: number; width: number; height: number }> = [];
  let ctm: Matrix = [1, 0, 0, 1, 0, 0];
  const stack: Matrix[] = [];
  for (let index = 0; index < fnArray.length; index += 1) {
    const fn = fnArray[index];
    const args = argsArray[index] as unknown[];
    if (fn === ops.save) stack.push(ctm);
    else if (fn === ops.restore) ctm = stack.pop() || [1, 0, 0, 1, 0, 0];
    else if (fn === ops.transform && Array.isArray(args) && args.length >= 6) {
      ctm = multiply(args.slice(0, 6).map(Number) as Matrix, ctm);
    } else if (paint.has(fn) && typeof args?.[0] === 'string') {
      // The image is painted into the unit square under the CTM.
      const corners = [[0, 0], [1, 0], [0, 1], [1, 1]].map(([x, y]) => [
        ctm[0] * x + ctm[2] * y + ctm[4],
        ctm[1] * x + ctm[3] * y + ctm[5],
      ]);
      const xs = corners.map(corner => corner[0]);
      const ys = corners.map(corner => corner[1]);
      images.push({
        name: args[0],
        x: Math.min(...xs),
        y: Math.min(...ys),
        width: Math.max(...xs) - Math.min(...xs),
        height: Math.max(...ys) - Math.min(...ys),
      });
    }
  }
  return images;
}


export interface OwnedFigure {
  paperNumber: number;
  page: number;
  rect: PlacedImageRect;
}

/** Which figure belongs to which paper number: the largest image inside the question's block. */
export function ownedFigures(
  starts: QuestionStart[],
  placed: Array<{ page: number; rect: PlacedImageRect }>,
): OwnedFigure[] {
  const best = new Map<number, OwnedFigure & { area: number }>();
  for (const image of placed) {
    const owner = figureOwner(starts, { page: image.page, centreY: image.rect.y + image.rect.height / 2 });
    if (owner == null) continue;
    const area = image.rect.width * image.rect.height;
    const current = best.get(owner);
    if (!current || area > current.area) {
      best.set(owner, { paperNumber: owner, page: image.page, rect: image.rect, area });
    }
  }
  return [...best.values()].sort((a, b) => a.paperNumber - b.paperNumber);
}
