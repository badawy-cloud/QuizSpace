/**
 * Arabic text for the PDF exports, written so the file's text layer is in logical order.
 *
 * jsPDF shapes Arabic into presentation forms and then reorders the string into visual order, which is
 * what a renderer needs. The text layer inherits that order: a line is stored right-to-left backwards,
 * so pdftotext, pdf.js and the site's own extractor read «ما هو التعريف» as «فيرعتلا وه ام». An Arabic
 * question bank exported by the site could not be read back by the site.
 *
 * Here every glyph is placed at the position it occupies in the shaped, bidi-ordered line, but the
 * glyphs are written to the page in logical order. The page looks the same and the text layer reads as
 * it was written: a word, then the next word, then the next.
 */
import type { jsPDF } from 'jspdf';

/** Any Arabic-script character, including presentation forms. */
const ARABIC_SCRIPT = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/;
/** A letter that makes the line read right to left (marks and punctuation alone do not). */
const ARABIC_LETTER = /[\u0621-\u064A\u066E-\u06D3\u06FA-\u06FF]/;
const LATIN_LETTER = /[A-Za-z\u00C0-\u024F]/;
const ARABIC_DIGIT = /[\u0660-\u0669\u06F0-\u06F9]/;
const ASCII_DIGIT = /[0-9]/;

/** The family that carries Arabic glyphs in both exports. */
const ARABIC_FAMILY = 'Cairo';

export type TextDirection = 'rtl' | 'ltr';

export interface BidiRun {
  dir: TextDirection;
  text: string;
}

export interface LogicalTextOptions {
  align?: 'left' | 'right' | 'center';
  [key: string]: unknown;
}

export function hasArabicText(value: unknown): boolean {
  return ARABIC_SCRIPT.test(String(value ?? ''));
}

function classify(char: string): TextDirection | 'neutral' {
  if (ARABIC_DIGIT.test(char)) return 'ltr';
  if (ARABIC_SCRIPT.test(char)) return 'rtl';
  if (LATIN_LETTER.test(char) || ASCII_DIGIT.test(char)) return 'ltr';
  return 'neutral';
}

/**
 * Splits a line into runs that each read in one direction.
 *
 * A neutral character takes the direction of what it sits against: a bracket or full stop touching a
 * number or a Latin word stays with it («1)» keeps its bracket on the right of the digit), and a
 * separator between two runs takes the paragraph direction. A space never pulls a word out of the
 * paragraph, so «صفحة 1 من 7» keeps its spaces around the digits instead of gluing «من7» together.
 */
export function splitBidiRuns(value: string): { base: TextDirection; runs: BidiRun[] } {
  const chars = Array.from(String(value ?? ''));
  const base: TextDirection = chars.some(char => ARABIC_LETTER.test(char)) ? 'rtl' : 'ltr';
  const classes = chars.map(classify);
  const resolved: TextDirection[] = classes.map(kind => (kind === 'neutral' ? base : kind));
  chars.forEach((char, index) => {
    if (classes[index] !== 'neutral') return;
    if (!/\s/.test(char)) {
      const before = classes[index - 1];
      const after = classes[index + 1];
      if (before === 'ltr' || after === 'ltr') {
        resolved[index] = 'ltr';
        return;
      }
    }
    let previous: TextDirection | null = null;
    for (let i = index - 1; i >= 0; i -= 1) {
      if (classes[i] !== 'neutral') { previous = resolved[i]; break; }
    }
    let next: TextDirection | null = null;
    for (let i = index + 1; i < classes.length; i += 1) {
      if (classes[i] !== 'neutral') { next = resolved[i]; break; }
    }
    resolved[index] = previous && next && previous === next ? previous : base;
  });

  const runs: BidiRun[] = [];
  chars.forEach((char, index) => {
    const dir = resolved[index];
    const last = runs[runs.length - 1];
    if (last && last.dir === dir) last.text += char;
    else runs.push({ dir, text: char });
  });
  return { base, runs };
}

function normaliseStyle(style: string | undefined): 'normal' | 'bold' {
  return style === 'bold' ? 'bold' : 'normal';
}

/**
 * Draws one line, glyph by glyph, in logical order. Returns the width the line occupies, in the
 * document's units, so a caller can position what follows it.
 */
type Emit = (glyph: string, x: number, y: number, options: LogicalTextOptions) => void;

export function drawLogicalText(
  pdf: jsPDF,
  value: string,
  x: number,
  y: number,
  options: LogicalTextOptions = {},
  emit?: Emit,
): number {
  const text = String(value ?? '');
  const align = options.align || 'left';
  const show: Emit = emit || ((glyph, gx, gy, opts) => { pdf.text(glyph, gx, gy, opts); });
  if (!hasArabicText(text)) {
    show(text, x, y, options);
    return pdf.getTextWidth(text);
  }

  const current = pdf.getFont();
  const family = String((current as { fontName?: string }).fontName || ARABIC_FAMILY);
  const style = normaliseStyle((current as { fontStyle?: string }).fontStyle);
  const { base, runs } = splitBidiRuns(text);

  const measured = runs.map(run => {
    const runFamily = run.dir === 'rtl' ? ARABIC_FAMILY : family;
    if (runFamily !== family) pdf.setFont(runFamily, style);
    const glyphs = Array.from(run.dir === 'rtl' ? String(pdf.processArabic(run.text)) : run.text);
    const widths = glyphs.map(glyph => pdf.getTextWidth(glyph));
    if (runFamily !== family) pdf.setFont(family, style);
    return { dir: run.dir, glyphs, widths, width: widths.reduce((sum, width) => sum + width, 0) };
  });

  const total = measured.reduce((sum, run) => sum + run.width, 0);
  const placed: Array<{ glyph: string; x: number; dir: TextDirection }> = [];
  if (base === 'rtl') {
    let right = align === 'right' ? x : align === 'center' ? x + total / 2 : x + total;
    for (const run of measured) {
      const left = right - run.width;
      if (run.dir === 'rtl') {
        let cursor = right;
        run.glyphs.forEach((glyph, index) => {
          placed.push({ glyph, x: cursor - run.widths[index], dir: 'rtl' });
          cursor -= run.widths[index];
        });
      } else {
        let cursor = left;
        run.glyphs.forEach((glyph, index) => {
          placed.push({ glyph, x: cursor, dir: 'ltr' });
          cursor += run.widths[index];
        });
      }
      right = left;
    }
  } else {
    let left = align === 'right' ? x - total : align === 'center' ? x - total / 2 : x;
    for (const run of measured) {
      let cursor = left;
      run.glyphs.forEach((glyph, index) => {
        placed.push({ glyph, x: cursor, dir: run.dir });
        cursor += run.widths[index];
      });
      left += run.width;
    }
  }

  // A space drawn on its own disappears from the text layer: jsPDF writes nothing for a blank string, and
  // a reader that joins the items then sees «ماﻫﻮﺍﻟﺘﻌﺮﻳﻒ». Carrying the space on the glyph before it keeps
  // the word breaks in the file without moving anything on the page.
  const shaped: Array<{ glyph: string; x: number; dir: TextDirection }> = [];
  for (const item of placed) {
    const last = shaped[shaped.length - 1];
    if (/^\s+$/.test(item.glyph) && last) {
      last.glyph += item.glyph;
      continue;
    }
    shaped.push({ ...item });
  }

  const drawOptions = { ...options, align: 'left' as const };
  for (const item of shaped) {
    const runFamily = item.dir === 'rtl' ? ARABIC_FAMILY : family;
    if (runFamily !== family) pdf.setFont(runFamily, style);
    show(item.glyph, item.x, y, drawOptions);
    if (runFamily !== family) pdf.setFont(family, style);
  }
  return total;
}

/**
 * Makes every `pdf.text` call on this document go through `drawLogicalText`.
 *
 * The exports call `pdf.text` in a few dozen places and each one would have to remember this. Taking
 * over the method keeps the call sites as they are, and gives every one of them the same font rule:
 * Arabic runs are drawn in Cairo, so a line the layout set in the Latin serif face still shows its
 * Arabic instead of blank space.
 */
export function installLogicalTextLayer(pdf: jsPDF): void {
  const original = pdf.text.bind(pdf);
  const patched = (text: unknown, x: number, y: number, options: LogicalTextOptions = {}, ...rest: unknown[]) => {
    const emit: Emit = (glyph, gx, gy, opts) => { original(glyph as never, gx, gy, opts as never); };
    if (typeof text === 'string') {
      drawLogicalText(pdf, text, x, y, options, emit);
      return pdf;
    }
    if (Array.isArray(text)) {
      const lineHeight = pdf.getLineHeight();
      text.forEach((line, index) => drawLogicalText(pdf, String(line ?? ''), x, y + index * lineHeight, options, emit));
      return pdf;
    }
    return original(text as never, x, y, options as never, ...(rest as never[]));
  };
  pdf.text = patched as typeof pdf.text;
}
