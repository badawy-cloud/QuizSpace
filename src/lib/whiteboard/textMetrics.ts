/**
 * Board text metrics.
 *
 * Every geometric decision on the board (wrapping, centring, collision checks, where a correction
 * stroke goes) depends on how wide a line of text really is. Guessing from a per-character table
 * was wrong by ~50% for Arabic: the board font (Molhim) averages ~0.34em per letter, not 0.52em,
 * and its ink reaches ~0.95em above the baseline and ~0.55em below. That mismatch is what let
 * wrapped lines, overlapping text and diagonal "correction" strokes through.
 *
 * In the browser we therefore measure with the real font on a canvas. Outside the browser (unit
 * tests, static rendering) we fall back to a calibrated estimate so the logic still runs.
 */
import type { WhiteboardNode } from './lessonSchema';

/** The board's handwriting font. Molhim is the owner-specified whiteboard face; Cairo covers Latin. */
export const BOARD_FONT_STACK = "'Molhim', 'Cairo', 'Aref Ruqaa', serif";
export const BOARD_FONT_WEIGHT = 700;
export const BOARD_FONT_SPEC = `${BOARD_FONT_WEIGHT} 60px ${BOARD_FONT_STACK}`;

/** Ink box of the board font, in em, measured on Molhim-Bold (ink, not the line box). */
export const INK_ABOVE_EM = 0.95;
export const INK_BELOW_EM = 0.55;
/** Baseline-to-baseline distance for stacked lines of board text. */
export const LINE_STEP_EM = 1.6;

type Ctx = CanvasRenderingContext2D;
let cachedCtx: Ctx | null | undefined;
const widthCache = new Map<string, number>();

function canvasContext(): Ctx | null {
  if (cachedCtx !== undefined) return cachedCtx;
  try {
    cachedCtx = typeof document !== 'undefined' && typeof document.createElement === 'function'
      ? document.createElement('canvas').getContext('2d')
      : null;
  } catch {
    cachedCtx = null;
  }
  return cachedCtx;
}

const AR = /[\u0600-\u06FF]/;
const ARABIC_MARKS = /[\u0640\u064B-\u0652\u0670]/;

/**
 * The face the player draws Latin runs in when the board is Arabic: monospace, so a formula or an
 * English term keeps its own left-to-right order. It is ~29% wider than the Arabic board font at the
 * same size, so a line measured in the board font and then drawn in this one runs past its column and
 * clips at the board edge. Measurement therefore has to follow the same rule as the drawing.
 */
export const LATIN_FONT_STACK = "ui-monospace, 'SF Mono', Menlo, Consolas, 'Courier New', monospace";

/** A run of Latin letters, digits, spaces and operators inside board text (one left-to-right object). */
export const LATIN_RUN = /[A-Za-z0-9](?:[A-Za-z0-9\s=+\-\u00d7\u00f7*/^<>\u2264\u2265\u2248().,%:;!?'"[\]]*[A-Za-z0-9)\]%])?/g;

export interface TextSegment { text: string; latin: boolean }

/**
 * How the player will draw this text, split into runs: Latin runs on an Arabic board (and Latin runs
 * inside Arabic text) are drawn in the monospace face, everything else in the board font.
 */
export function textSegments(text: string, rtl: boolean): TextSegment[] {
  if (!text) return [];
  if (!AR.test(text)) return [{ text, latin: rtl }];
  const out: TextSegment[] = [];
  let last = 0;
  for (const m of text.matchAll(LATIN_RUN)) {
    const i = m.index ?? 0;
    if (i > last) out.push({ text: text.slice(last, i), latin: false });
    out.push({ text: m[0], latin: true });
    last = i + m[0].length;
  }
  if (last < text.length) out.push({ text: text.slice(last), latin: false });
  return out;
}

/** Test seam: measure a run without a canvas, so the Latin/board font split can be exercised in node. */
let runMeasurer: ((text: string, fontSize: number, latin: boolean) => number) | null = null;
export function setRunMeasurer(fn: ((text: string, fontSize: number, latin: boolean) => number) | null): void {
  runMeasurer = fn;
  widthCache.clear();
  inkCache.clear();
}

/**
 * Calibrated advance width without a canvas: Arabic ~0.34em per letter (tashkeel and tatweel are
 * zero-width), Latin/digits ~0.58em, spaces 0.26em. Slightly generous so we never under-measure.
 */
export function estimateTextWidth(text: string, fontSize: number): number {
  let em = 0;
  for (const ch of text) {
    if (ARABIC_MARKS.test(ch)) continue;
    else if (ch === ' ') em += 0.26;
    else if (AR.test(ch)) em += 0.36;
    else if (/[0-9]/.test(ch)) em += 0.62;
    else if (/[A-Z]/.test(ch)) em += 0.7;
    else if (/[a-z]/.test(ch)) em += 0.58;
    else em += 0.6;
  }
  return em * fontSize;
}

/** Width of one run, in the face it will be drawn in. */
function runWidth(text: string, fontSize: number, latin: boolean): number {
  if (!text) return 0;
  if (runMeasurer) return runMeasurer(text, fontSize, latin);
  const ctx = canvasContext();
  if (!ctx) return estimateTextWidth(text, fontSize);
  try {
    ctx.font = `${BOARD_FONT_WEIGHT} ${fontSize}px ${latin ? LATIN_FONT_STACK : BOARD_FONT_STACK}`;
    const width = ctx.measureText(text).width;
    if (Number.isFinite(width) && width > 0) return width;
  } catch {
    /* fall through to the estimate */
  }
  return estimateTextWidth(text, fontSize);
}

/** Width of `text` drawn on the board at `fontSize`, measured with the real fonts when possible. */
export function measureTextWidth(text: string, fontSize: number, rtl = false): number {
  if (!text) return 0;
  const key = `${fontSize}\u0000${rtl ? 'r' : 'l'}\u0000${text}`;
  const hit = widthCache.get(key);
  if (hit !== undefined) return hit;
  const width = textSegments(text, rtl).reduce((sum, seg) => sum + runWidth(seg.text, fontSize, seg.latin), 0);
  if (widthCache.size > 5000) widthCache.clear();
  widthCache.set(key, width);
  return width;
}

/** Drop cached widths (tests, font changes). */
export function clearTextMetricsCache(): void {
  widthCache.clear();
  inkCache.clear();
}

/** Make sure the board font is ready before measuring, so the first generated lesson is laid out for real glyphs. */
export async function ensureBoardFonts(): Promise<void> {
  try {
    if (typeof document === 'undefined' || !document.fonts) return;
    await document.fonts.load(BOARD_FONT_SPEC);
    await document.fonts.ready;
  } catch {
    /* measuring falls back to the estimate */
  }
}

export function boardLineStep(fontSize: number): number {
  return Math.round(fontSize * LINE_STEP_EM);
}

export interface TextInk { width: number; ascent: number; descent: number }

/** Arabic letters whose tail reaches below the baseline; a line without one barely dips. */
const DESCENDERS = /[\u062C\u062D\u062E\u0639\u063A\u0645\u0646\u064A\u0631\u0648\u0632\u0644\u0642\u0634]/;

/** Ink box without a canvas: width from the calibrated table, height from whether the line descends. */
export function estimateTextInk(text: string, fontSize: number): TextInk {
  return {
    width: estimateTextWidth(text, fontSize),
    ascent: fontSize * INK_ABOVE_EM,
    descent: fontSize * (DESCENDERS.test(text) ? INK_BELOW_EM : 0.18),
  };
}

const inkCache = new Map<string, TextInk>();

/**
 * Measured ink box of one line of board text: its advance width and how far the glyphs really reach
 * above and below the baseline. Using the real ink (instead of a fixed em ratio) keeps collision
 * checks honest: a line of digits does not reach 0.55em below its baseline, a line ending in ج does.
 */
export function measureTextInk(text: string, fontSize: number, rtl = false): TextInk {
  const key = `${fontSize}\u0000${rtl ? 'r' : 'l'}\u0000${text}`;
  const hit = inkCache.get(key);
  if (hit) return hit;
  const ctx = canvasContext();
  let ink: TextInk = { ...estimateTextInk(text, fontSize), width: measureTextWidth(text, fontSize, rtl) };
  if (ctx) {
    let ascent = fontSize * INK_ABOVE_EM;
    let descent = fontSize * (DESCENDERS.test(text) ? INK_BELOW_EM : 0.18);
    for (const seg of textSegments(text, rtl)) {
      try {
        ctx.font = `${BOARD_FONT_WEIGHT} ${fontSize}px ${seg.latin ? LATIN_FONT_STACK : BOARD_FONT_STACK}`;
        const m = ctx.measureText(seg.text);
        ascent = Math.max(ascent, Number.isFinite(m.actualBoundingBoxAscent) ? m.actualBoundingBoxAscent : 0);
        descent = Math.max(descent, Number.isFinite(m.actualBoundingBoxDescent) ? m.actualBoundingBoxDescent : 0);
      } catch {
        /* keep the estimate for this run */
      }
    }
    ink = {
      width: measureTextWidth(text, fontSize, rtl),
      ascent: Math.max(ascent, fontSize * 0.5),
      descent: Math.max(descent, fontSize * 0.14),
    };
  }
  if (inkCache.size > 5000) inkCache.clear();
  inkCache.set(key, ink);
  return ink;
}

/**
 * Split board text into the lines the author actually wrote. A newline in the model's text is a line
 * break, never a space: two comparison items or two bullets must stay on two lines even when they
 * would fit together on one.
 */
export function splitSourceLines(text: string): string[] {
  return text
    .split(/\r?\n+/)
    .map(line => line.replace(/[ \t\u00a0]+/g, ' ').trim())
    .filter(Boolean);
}

/** Width of the widest line once `text` is wrapped at spaces to `maxWidth`; used to pick a font size. */
export function wrappedLines(text: string, fontSize: number, maxWidth: number, rtl = false): string[] {
  const words = text.split(/\s+/).filter(Boolean);
  const lines: string[] = [];
  let cur = '';
  for (const word of words) {
    const next = cur ? `${cur} ${word}` : word;
    if (cur && measureTextWidth(next, fontSize, rtl) > maxWidth) {
      lines.push(cur);
      cur = word;
    } else {
      cur = next;
    }
  }
  if (cur) lines.push(cur);
  return lines;
}

/**
 * A short formula or a run of Latin/digits must never be broken across lines: it is one object.
 * True when the text carries no Arabic letters and looks like maths, or is a single Latin token.
 */
export function isUnbreakableRun(text: string): boolean {
  if (AR.test(text)) return false;
  return /[=×÷+*/<>≤≥^]/.test(text) || !/\s/.test(text.trim());
}

/** Height of a text node's ink box. */
export function textInkHeight(fontSize: number): number {
  return fontSize * (INK_ABOVE_EM + INK_BELOW_EM);
}

/** True when a node carries text the layout has to measure. */
export function hasText(node: WhiteboardNode): boolean {
  return node.type === 'text' || !!node.text;
}
