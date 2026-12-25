import type { jsPDF } from 'jspdf';
import type { Question, Quiz } from '../types';
import { normalizeArabicText } from './arabicText';
import { hasArabicText, installLogicalTextLayer } from './pdfLogicalText';

/**
 * Professional quiz PDF layouts, drawn with jsPDF so the export stays a real
 * download (no print dialog, no server round-trip).
 *
 * Two shapes, both A4 portrait:
 *  - 'paper'   : formal exam sheet. Arabic chrome, serif English body, two
 *                sections, two-column options, no answers anywhere.
 *  - 'answers' : branded study booklet. One card per question, the correct
 *                option marked with a tick, the stored explanation underneath.
 *
 * Mixed-direction text is the whole difficulty here: the Arabic chrome is drawn
 * right-aligned and shaped by jsPDF's Arabic preprocessor, while every English
 * question and option is drawn left-aligned on its own baseline. Nothing is
 * positioned relative to a right-aligned English run, which is what made the
 * old export collide and run off the page edge.
 */

export type QuizPdfVariant = 'paper' | 'answers';

export interface QuizPdfProBranding {
  institutionName?: string | null;
  pdfTitle?: string | null;
  pdfDescription?: string | null;
  studentName?: string | null;
  examDate?: string | null;
  score?: number | null;
  essayAnswerHeight?: number | null;
}

type Rgb = [number, number, number];

const A4_W = 595.28;
const A4_H = 841.89;
const MX = 51; // 18mm
const TOP = 57; // 20mm
const BOTTOM = 51; // 18mm
const CW = A4_W - MX * 2;
const RIGHT = MX + CW;

const INK: Rgb = [15, 23, 42];
const SLATE_600: Rgb = [71, 85, 105];
const SLATE_700: Rgb = [51, 65, 85];
const MUTED: Rgb = [100, 116, 139];
const MUTED_LIGHT: Rgb = [148, 163, 184];
const RULE: Rgb = [148, 163, 184];
const HAIR: Rgb = [226, 232, 240];
const PANEL: Rgb = [248, 250, 252];
const WHITE: Rgb = [255, 255, 255];
const PURPLE: Rgb = [109, 40, 217];
const PURPLE_DEEP: Rgb = [76, 29, 149];
const PURPLE_SOFT: Rgb = [245, 243, 255];
const PURPLE_BORDER: Rgb = [237, 233, 254];
const PURPLE_LABEL: Rgb = [139, 92, 246];
const PURPLE_PALE: Rgb = [221, 214, 254];
const GOLD: Rgb = [251, 191, 36];
const GREEN: Rgb = [5, 150, 105];
const GREEN_BG: Rgb = [236, 253, 245];
const GREEN_BORDER: Rgb = [167, 243, 208];
const GREEN_TEXT: Rgb = [6, 95, 70];
const GRAY_TEXT: Rgb = [75, 85, 99];

const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F'];

interface Ctx {
  pdf: jsPDF;
  y: number;
  page: number;
  variant: QuizPdfVariant;
  headerLeft: string;
  headerRight: string;
  /** Brand mark as a data URL, or null when the asset could not be read. */
  markLight: string | null;
  markDark: string | null;
}

/**
 * Read the brand mark as a data URL so jsPDF can embed it. Returns null rather
 * than throwing: a missing asset must not stop a student exporting their paper.
 */
async function loadMarkDataUrl(theme: 'light' | 'dark'): Promise<string | null> {
  try {
    const base = (import.meta.env.BASE_URL || '/').replace(/\/?$/, '/');
    const response = await fetch(`${base}brand/marks/qs-trace-${theme}-512.png`);
    if (!response.ok) return null;
    const bytes = new Uint8Array(await response.arrayBuffer());
    let binary = '';
    for (let index = 0; index < bytes.length; index += 1) binary += String.fromCharCode(bytes[index]);
    return `data:image/png;base64,${btoa(binary)}`;
  } catch {
    return null;
  }
}

function font(ctx: Ctx, family: 'Cairo' | 'Caladea', style: 'normal' | 'bold', size: number) {
  ctx.pdf.setFont(family, style);
  ctx.pdf.setFontSize(size);
}

function wrap(ctx: Ctx, text: string, width: number): string[] {
  // Measure in the face the line will be drawn in: a Latin face has no Arabic glyphs, so wrapping an
  // Arabic stem in it measured every letter as a fallback width and broke the line in the wrong place.
  const current = ctx.pdf.getFont() as { fontName?: string; fontStyle?: string };
  const style = current.fontStyle === 'bold' ? 'bold' : 'normal';
  const family = hasArabicText(text) ? 'Cairo' : (current.fontName === 'Caladea' ? 'Caladea' : 'Cairo');
  if (family !== current.fontName) ctx.pdf.setFont(family, style);
  const lines = ctx.pdf.splitTextToSize(text, width) as string[];
  if (family !== current.fontName) ctx.pdf.setFont(String(current.fontName || 'Cairo'), style);
  return lines.length ? lines : [''];
}

function drawBlock(
  ctx: Ctx,
  lines: string[],
  x: number,
  baseline: number,
  lineHeight: number,
  align: 'left' | 'right' | 'center',
) {
  lines.forEach((line, index) => {
    ctx.pdf.text(line, x, baseline + index * lineHeight, { align });
  });
}

function dottedLine(ctx: Ctx, x1: number, x2: number, y: number) {
  const { pdf } = ctx;
  pdf.setLineDashPattern([1, 1.8], 0);
  pdf.setDrawColor(...RULE);
  pdf.setLineWidth(0.5);
  pdf.line(x1, y, x2, y);
  pdf.setLineDashPattern([], 0);
}

function rule(ctx: Ctx, y: number, thickness: number, color: Rgb = INK, width = CW) {
  const { pdf } = ctx;
  pdf.setFillColor(...color);
  pdf.rect(MX, y, width, thickness, 'F');
}

function checkMark(pdf: jsPDF, x: number, y: number, size: number, color: Rgb) {
  pdf.setDrawColor(...color);
  pdf.setLineWidth(1.3);
  pdf.setLineCap('round');
  pdf.lines([[size * 0.45, size * 0.45], [size * 0.9, -size * 0.95]], x, y, [1, 1], 'S', false);
  pdf.setLineCap('butt');
}

function optionsOf(question: Question): string[] {
  if (question.type === 'essay') return [];
  if (question.type === 'tf') {
    if (question.options?.length) return question.options;
    return /[A-Za-z]/.test(question.text) && !/[\u0600-\u06ff]/u.test(question.text) ? ['True', 'False'] : ['صح', 'خطأ'];
  }
  return (question.options || []).filter((option) => String(option ?? '').trim().length > 0);
}

function essayHeightOf(value: number | null | undefined) {
  const requested = Number(value);
  if (!Number.isFinite(requested)) return 120;
  return Math.min(320, Math.max(56, Math.round(requested)));
}

function textOf(value: unknown) {
  return normalizeArabicText(value).trim();
}

function newPage(ctx: Ctx) {
  const { pdf } = ctx;
  pdf.addPage();
  ctx.page += 1;
  drawRunningHeader(ctx);
  ctx.y = TOP;
}

function drawRunningHeader(ctx: Ctx) {
  const { pdf } = ctx;
  font(ctx, 'Cairo', 'normal', 7.5);
  pdf.setTextColor(...MUTED);
  pdf.text(ctx.headerLeft, MX, TOP - 16, { align: 'left' });
  pdf.text(ctx.headerRight, RIGHT, TOP - 16, { align: 'right' });
  pdf.setDrawColor(...HAIR);
  pdf.setLineWidth(0.5);
  pdf.line(MX, TOP - 11, RIGHT, TOP - 11);
}

function drawFooters(ctx: Ctx) {
  const { pdf } = ctx;
  const total = pdf.getNumberOfPages();
  const first = ctx.variant === 'answers' ? 2 : 1;
  for (let index = first; index <= total; index += 1) {
    pdf.setPage(index);
    font(ctx, 'Cairo', 'normal', 7.5);
    pdf.setTextColor(...SLATE_700);
    pdf.text(`${index} / ${total}`, MX, A4_H - BOTTOM + 14, { align: 'left' });
    pdf.setTextColor(...MUTED_LIGHT);
    pdf.text('Quiz Space', RIGHT, A4_H - BOTTOM + 14, { align: 'right' });
  }
}

/* ------------------------------------------------------------------ */
/* Variant 1: formal exam paper                                        */
/* ------------------------------------------------------------------ */

function drawPaperCover(ctx: Ctx, quiz: Quiz, branding: QuizPdfProBranding, total: number) {
  const { pdf } = ctx;
  const institution = textOf(branding.institutionName || quiz.creatorName || 'Quiz Space');
  const title = textOf(branding.pdfTitle || quiz.title) || 'اختبار';
  const description = textOf(branding.pdfDescription ?? quiz.description ?? '');

  if (ctx.markLight) {
    const markSize = 34;
    pdf.addImage(ctx.markLight, 'PNG', (A4_W - markSize) / 2, ctx.y - 4, markSize, markSize, undefined, 'FAST');
    ctx.y += markSize + 2;
  }

  font(ctx, 'Cairo', 'bold', 7.5);
  pdf.setTextColor(...MUTED);
  pdf.setCharSpace(1.1);
  pdf.text(institution, A4_W / 2, ctx.y + 8, { align: 'center' });
  pdf.setCharSpace(0);
  ctx.y += 15;

  rule(ctx, ctx.y, 2.4);
  ctx.y += 2.4 + 22;

  font(ctx, 'Cairo', 'bold', 20);
  pdf.setTextColor(...INK);
  const titleLines = wrap(ctx, title, CW - 30);
  drawBlock(ctx, titleLines, A4_W / 2, ctx.y, 26, 'center');
  ctx.y += (titleLines.length - 1) * 26 + 22;

  if (description) {
    font(ctx, 'Cairo', 'normal', 9);
    pdf.setTextColor(...MUTED);
    const descLines = wrap(ctx, description, CW - 60);
    drawBlock(ctx, descLines, A4_W / 2, ctx.y, 13, 'center');
    ctx.y += (descLines.length - 1) * 13 + 16;
  }

  // Metadata table: name + seat on the first row, date / score / count below.
  const tableTop = ctx.y + 4;
  const rowHeight = 36;
  const seatWidth = CW * 0.36;
  const third = CW / 3;

  pdf.setDrawColor(...RULE);
  pdf.setLineWidth(0.6);
  pdf.rect(MX, tableTop, CW, rowHeight * 2, 'S');
  pdf.line(MX + seatWidth, tableTop, MX + seatWidth, tableTop + rowHeight);
  pdf.line(MX, tableTop + rowHeight, RIGHT, tableTop + rowHeight);
  pdf.line(MX + third, tableTop + rowHeight, MX + third, tableTop + rowHeight * 2);
  pdf.line(MX + third * 2, tableTop + rowHeight, MX + third * 2, tableTop + rowHeight * 2);

  const label = (text: string, cellRight: number, baseline: number) => {
    font(ctx, 'Cairo', 'normal', 7.5);
    pdf.setTextColor(...SLATE_600);
    pdf.text(text, cellRight - 7, baseline, { align: 'right' });
  };

  label('اسم الطالب', RIGHT - 7, tableTop + 14);
  dottedLine(ctx, MX + seatWidth + 7, RIGHT - 7, tableTop + 27);
  label('رقم الجلوس', MX + seatWidth - 7, tableTop + 14);
  dottedLine(ctx, MX + 7, MX + seatWidth - 7, tableTop + 27);

  label('التاريخ', RIGHT - 7, tableTop + rowHeight + 14);
  dottedLine(ctx, MX + third * 2 + 7, RIGHT - 7, tableTop + rowHeight + 27);
  label(`الدرجة (من ${total})`, MX + third * 2 - 7, tableTop + rowHeight + 14);
  dottedLine(ctx, MX + third + 7, MX + third * 2 - 7, tableTop + rowHeight + 27);
  label('عدد الأسئلة', MX + third - 7, tableTop + rowHeight + 14);
  font(ctx, 'Cairo', 'bold', 11);
  pdf.setTextColor(...INK);
  pdf.text(String(total), MX + third - 7, tableTop + rowHeight + 29, { align: 'right' });

  ctx.y = tableTop + rowHeight * 2 + 14;

  // Instructions
  const items = [
    'اقرأ السؤال كاملًا قبل اختيار الإجابة.',
    'لكل سؤال إجابة صحيحة واحدة فقط.',
    'ظلّل الحرف المقابل للإجابة الصحيحة في ورقة الإجابة.',
    `الدرجة النهائية ${total} درجة، بواقع درجة واحدة لكل سؤال.`,
  ];
  font(ctx, 'Cairo', 'normal', 8.5);
  const itemLines = items.map((item) => wrap(ctx, textOf(item), CW - 46));
  const instrHeight = 34 + itemLines.reduce((sum, lines) => sum + lines.length * 12.5 + 3, 0);
  pdf.setFillColor(...PANEL);
  pdf.setDrawColor(203, 213, 225);
  pdf.setLineWidth(0.6);
  pdf.roundedRect(MX, ctx.y, CW, instrHeight, 3, 3, 'FD');
  font(ctx, 'Cairo', 'bold', 9);
  pdf.setTextColor(...INK);
  pdf.text('تعليمات الاختبار', RIGHT - 12, ctx.y + 17, { align: 'right' });
  let itemY = ctx.y + 34;
  itemLines.forEach((lines, index) => {
    font(ctx, 'Cairo', 'bold', 8.5);
    pdf.setTextColor(...SLATE_600);
    pdf.text(`${index + 1}.`, RIGHT - 12, itemY, { align: 'right' });
    font(ctx, 'Cairo', 'normal', 8.5);
    pdf.setTextColor(...SLATE_700);
    drawBlock(ctx, lines, RIGHT - 20, itemY, 12.5, 'right');
    itemY += lines.length * 12.5 + 3;
  });
  ctx.y += instrHeight + 6;
}

function drawSectionBar(ctx: Ctx, label: string, sub: string) {
  const { pdf } = ctx;
  ctx.y += 12;
  font(ctx, 'Cairo', 'bold', 10.5);
  pdf.setTextColor(...INK);
  pdf.text(label, RIGHT, ctx.y + 10, { align: 'right' });
  font(ctx, 'Cairo', 'normal', 7.5);
  pdf.setTextColor(...MUTED);
  pdf.text(sub, MX, ctx.y + 10, { align: 'left' });
  ctx.y += 14;
  rule(ctx, ctx.y, 1.1);
  ctx.y += 1.1 + 8;
}

function drawPaperQuestion(ctx: Ctx, question: Question, number: number, essayHeight: number) {
  const { pdf } = ctx;
  const questionText = textOf(question.text) || '—';
  const options = optionsOf(question);
  const textX = MX + 22;
  const textWidth = CW - 24;

  font(ctx, 'Caladea', 'normal', 10.5);
  const questionLines = wrap(ctx, questionText, textWidth);

  // Two columns keep the sheet short, but a wrapped option's second line lands between the other
  // column's lines, so a reader of the text gets both options interleaved. When an option needs more
  // than one line the row becomes one option wide and each option keeps its own words together.
  const gap = 14;
  font(ctx, 'Caladea', 'normal', 9.5);
  let columns = options.length === 3 ? 3 : 2;
  let columnWidth = (textWidth - gap * (columns - 1)) / columns;
  if (columns > 1 && options.some(option => wrap(ctx, String(option), columnWidth - 22).length > 1)) {
    columns = 1;
    columnWidth = textWidth;
  }
  const rows: { text: string; lines: string[]; index: number }[][] = [];
  for (let row = 0; row < Math.ceil(options.length / columns); row += 1) {
    const cells = options.slice(row * columns, row * columns + columns).map((option, offset) => {
      font(ctx, 'Caladea', 'normal', 9.5);
      return {
        text: option,
        lines: wrap(ctx, String(option), columnWidth - 22),
        index: row * columns + offset,
      };
    });
    rows.push(cells);
  }
  const optionHeights = rows.map((cells) => Math.max(16, Math.max(...cells.map((cell) => cell.lines.length)) * 12.5 + 4));
  const optionsHeight = optionHeights.reduce((sum, height) => sum + height + 1.5, 0);

  const blockHeight = 12 + (questionLines.length - 1) * 14.2 + 6 + optionsHeight + 12;

  if (ctx.y + blockHeight > A4_H - BOTTOM) newPage(ctx);

  const top = ctx.y;
  font(ctx, 'Cairo', 'bold', 9.5);
  pdf.setTextColor(...INK);
  pdf.text(String(number), MX, top + 10, { align: 'left' });

  font(ctx, 'Caladea', 'normal', 10.5);
  pdf.setTextColor(...INK);
  drawBlock(ctx, questionLines, textX, top + 10, 14.2, 'left');

  let optionY = top + 10 + (questionLines.length - 1) * 14.2 + 8;

  if (question.type === 'essay') {
    pdf.setFillColor(...PANEL);
    pdf.setDrawColor(203, 213, 225);
    pdf.setLineWidth(0.6);
    pdf.roundedRect(textX, optionY, textWidth, essayHeight, 3, 3, 'FD');
    font(ctx, 'Cairo', 'normal', 9);
    pdf.setTextColor(...MUTED_LIGHT);
    pdf.text('إجابة الطالب:', textX + textWidth - 10, optionY + 15, { align: 'right' });
    optionY += essayHeight;
  } else {
    rows.forEach((cells, rowIndex) => {
      const rowHeight = optionHeights[rowIndex];
      cells.forEach((cell, columnIndex) => {
        // An Arabic option starts at its letter, which is on the right: a sheet whose letter sits on the
        // left reads as «text letter» and every reader, human or machine, starts in the wrong place.
        const columnLeft = textX + columnIndex * (columnWidth + gap);
        const columnRight = columnLeft + columnWidth;
        pdf.setDrawColor(...HAIR);
        pdf.setLineWidth(0.5);
        pdf.roundedRect(columnRight - 13, optionY + 1, 13, 11, 2, 2, 'S');
        font(ctx, 'Cairo', 'bold', 8);
        pdf.setTextColor(...SLATE_700);
        pdf.text(LETTERS[cell.index] || String(cell.index + 1), columnRight - 6.5, optionY + 9.3, { align: 'center' });
        font(ctx, 'Caladea', 'normal', 9.5);
        pdf.setTextColor(31, 41, 55);
        drawBlock(ctx, cell.lines, columnRight - 19, optionY + 9.5, 12.5, 'right');
      });
      optionY += rowHeight + 1.5;
    });
  }

  ctx.y = top + blockHeight;
  pdf.setDrawColor(...HAIR);
  pdf.setLineWidth(0.5);
  pdf.line(MX, ctx.y - 6, RIGHT, ctx.y - 6);
}

function buildPaper(ctx: Ctx, quiz: Quiz, branding: QuizPdfProBranding) {
  const total = quiz.questions.length;
  const essayHeight = essayHeightOf(branding.essayAnswerHeight);
  drawPaperCover(ctx, quiz, branding, total);

  const mcq = quiz.questions.filter((question) => question.type === 'mcq').length;
  const tf = quiz.questions.filter((question) => question.type === 'tf').length;
  const firstTrueFalse = quiz.questions.findIndex((question) => question.type === 'tf');
  const splitAt = firstTrueFalse > 0 && mcq + tf === total ? firstTrueFalse : -1;

  drawSectionBar(
    ctx,
    'القسم الأول: اختيار من متعدد',
    splitAt > 0 ? `${mcq} سؤالًا - درجة لكل سؤال` : `${total} سؤالًا - درجة لكل سؤال`,
  );

  quiz.questions.forEach((question, index) => {
    if (index === splitAt) {
      if (ctx.y + 60 > A4_H - BOTTOM) newPage(ctx);
      drawSectionBar(ctx, 'القسم الثاني: صح أو خطأ', `${tf} سؤالًا - درجة لكل سؤال`);
    }
    drawPaperQuestion(ctx, question, index + 1, essayHeight);
  });

  font(ctx, 'Cairo', 'normal', 8.5);
  ctx.pdf.setTextColor(...MUTED);
  if (ctx.y + 40 < A4_H - BOTTOM) {
    ctx.pdf.text(`— انتهت الأسئلة - ${total} سؤالًا —`, A4_W / 2, ctx.y + 22, { align: 'center' });
  }

  drawAnswerKey(ctx, quiz);
  drawExplanations(ctx, quiz);
}

/* ------------------------------------------------------------------ */
/* Answer key and explanations, at the end of the paper                */
/* ------------------------------------------------------------------ */

/**
 * The paper ends with the same two blocks sample A ended with: a compact grid
 * of question number and correct letter, then the stored explanations. The
 * question pages themselves stay answer-free, so the sheet can be handed out.
 */
function drawAnswerKey(ctx: Ctx, quiz: Quiz) {
  const { pdf } = ctx;
  newPage(ctx);
  const answered = quiz.questions.filter((question) => {
    const options = optionsOf(question);
    return options.length > 0 && typeof question.correctIndex === 'number' && question.correctIndex >= 0;
  }).length;
  drawSectionBar(ctx, 'مفتاح الإجابات', `${answered} سؤالًا`);

  const cols = 10;
  const cellWidth = CW / cols;
  const rowHeight = 27;
  let rowY = ctx.y;

  quiz.questions.forEach((question, index) => {
    const col = index % cols;
    if (col === 0 && index > 0) {
      if (rowY + rowHeight > A4_H - BOTTOM) {
        newPage(ctx);
        rowY = ctx.y;
      } else {
        rowY += rowHeight;
      }
    }
    const centerX = RIGHT - col * cellWidth - cellWidth / 2;
    const options = optionsOf(question);
    const valid = options.length > 0 && typeof question.correctIndex === 'number' && question.correctIndex >= 0 && question.correctIndex < options.length;
    // Number and letter share a baseline: a key whose number and letter sit on separate lines loses the
    // pairing the moment the sheet is read as text, and the pairing is the whole answer.
    font(ctx, 'Cairo', 'normal', 8);
    pdf.setTextColor(...MUTED);
    pdf.text(`${index + 1}`, centerX - 4, rowY + 16, { align: 'right' });
    font(ctx, 'Cairo', 'bold', 10);
    pdf.setTextColor(...INK);
    pdf.text(valid ? LETTERS[question.correctIndex as number] : '—', centerX + 1, rowY + 16, { align: 'left' });
  });

  ctx.y = rowY + rowHeight;
}

function drawExplanations(ctx: Ctx, quiz: Quiz) {
  const { pdf } = ctx;
  const items = quiz.questions
    .map((question, index) => ({ number: index + 1, text: textOf(question.explanation || '') }))
    .filter((item) => item.text);
  if (!items.length) return;

  newPage(ctx);
  drawSectionBar(ctx, 'التعليلات', `${items.length} تعليلًا`);

  items.forEach((item) => {
    font(ctx, 'Cairo', 'normal', 8.5);
    const lines = wrap(ctx, item.text, CW - 26);
    const height = lines.length * 11.5 + 7;
    if (ctx.y + height > A4_H - BOTTOM) newPage(ctx);

    // An Arabic explanation reads from the right; an English one is a plain
    // left-to-right numbered line, the way sample A set them.
    const arabic = /[\u0600-\u06FF]/.test(item.text);
    font(ctx, 'Cairo', 'bold', 8.5);
    pdf.setTextColor(...INK);
    pdf.text(`${item.number}.`, arabic ? RIGHT : MX, ctx.y + 9, { align: arabic ? 'right' : 'left' });
    font(ctx, 'Cairo', 'normal', 8.5);
    pdf.setTextColor(...SLATE_700);
    if (arabic) drawBlock(ctx, lines, RIGHT - 18, ctx.y + 9, 11.5, 'right');
    else drawBlock(ctx, lines, MX + 18, ctx.y + 9, 11.5, 'left');
    ctx.y += height;
  });
}

/* ------------------------------------------------------------------ */
/* Variant 2: branded answer booklet                                   */
/* ------------------------------------------------------------------ */

function drawBookletCover(ctx: Ctx, quiz: Quiz, branding: QuizPdfProBranding) {
  const { pdf } = ctx;
  const title = textOf(branding.pdfTitle || quiz.title) || 'اختبار';
  const description = textOf(branding.pdfDescription ?? quiz.description ?? '');
  const author = textOf(branding.institutionName || quiz.creatorName || '');
  const total = quiz.questions.length;
  const mcq = quiz.questions.filter((question) => question.type === 'mcq').length;
  const tf = quiz.questions.filter((question) => question.type === 'tf').length;
  const explained = quiz.questions.filter((question) => String(question.explanation || '').trim()).length;

  const bandHeight = Math.round(A4_H * 0.615);
  pdf.setFillColor(...PURPLE);
  pdf.rect(0, 0, A4_W, bandHeight, 'F');

  let y = bandHeight * 0.33;
  const markSize = 20;
  if (ctx.markDark) {
    pdf.addImage(ctx.markDark, 'PNG', MX, y - markSize + 5, markSize, markSize, undefined, 'FAST');
  } else {
    pdf.setFillColor(...GOLD);
    pdf.circle(MX + 3, y - 3, 3.2, 'F');
  }
  font(ctx, 'Cairo', 'bold', 8.5);
  pdf.setTextColor(...PURPLE_PALE);
  pdf.setCharSpace(1.7);
  pdf.text('QUIZ SPACE', MX + (ctx.markDark ? markSize + 6 : 12), y, { align: 'left' });
  pdf.setCharSpace(0);

  y += 46;
  font(ctx, 'Cairo', 'bold', 29);
  pdf.setTextColor(...WHITE);
  const titleLines = wrap(ctx, title, CW - 10);
  drawBlock(ctx, titleLines, MX, y, 35, 'left');
  y += (titleLines.length - 1) * 35 + 26;

  if (description) {
    font(ctx, 'Cairo', 'normal', 10);
    pdf.setTextColor(...PURPLE_BORDER);
    const descLines = wrap(ctx, description, CW - 80);
    drawBlock(ctx, descLines, MX, y, 15, 'left');
    y += (descLines.length - 1) * 15 + 34;
  }

  if (author) {
    font(ctx, 'Cairo', 'normal', 8.5);
    pdf.setTextColor(...PURPLE_PALE);
    pdf.text('إعداد', RIGHT, y, { align: 'right' });
    font(ctx, 'Cairo', 'bold', 11);
    pdf.setTextColor(...WHITE);
    pdf.text(author, RIGHT, y + 15, { align: 'right' });
  }

  y = bandHeight + 40;

  // Stats chips
  const stats = [
    { value: String(total), label: 'سؤالًا' },
    { value: String(mcq), label: 'اختيار من متعدد' },
    { value: String(tf), label: 'صح / خطأ' },
    { value: String(explained), label: 'شرحًا مسجَّلًا' },
  ];
  const chipGap = 7;
  const chipWidth = (CW - chipGap * (stats.length - 1)) / stats.length;
  const chipHeight = 46;
  stats.forEach((stat, index) => {
    const x = RIGHT - chipWidth - index * (chipWidth + chipGap);
    pdf.setFillColor(250, 245, 255);
    pdf.setDrawColor(...PURPLE_BORDER);
    pdf.setLineWidth(0.8);
    pdf.roundedRect(x, y, chipWidth, chipHeight, 8, 8, 'FD');
    font(ctx, 'Cairo', 'bold', 16);
    pdf.setTextColor(...PURPLE_DEEP);
    pdf.text(stat.value, x + chipWidth / 2, y + 24, { align: 'center' });
    font(ctx, 'Cairo', 'normal', 7.5);
    pdf.setTextColor(...PURPLE);
    pdf.text(stat.label, x + chipWidth / 2, y + 37, { align: 'center' });
  });
  y += chipHeight + 24;

  // How to use
  pdf.setFillColor(...PURPLE);
  pdf.rect(RIGHT - 3, y - 4, 3, 42, 'F');
  font(ctx, 'Cairo', 'bold', 9.5);
  pdf.setTextColor(...PURPLE_DEEP);
  pdf.text('طريقة استخدام الكراسة', RIGHT - 10, y + 6, { align: 'right' });
  font(ctx, 'Cairo', 'normal', 8.5);
  pdf.setTextColor(...GRAY_TEXT);
  const howLines = wrap(
    ctx,
    textOf('هذه نسخة المراجعة: الإجابة الصحيحة معلَّمة داخل كل سؤال، ومعها الشرح إن وُجد. غطِّ الإجابة بيدك أو بورقة، أجب بنفسك، ثم تحقَّق. مقاس A4 وتصلح للطباعة على الوجهين.'),
    CW - 20,
  );
  drawBlock(ctx, howLines, RIGHT - 10, y + 22, 13, 'right');
  y += 22 + (howLines.length - 1) * 13 + 26;

  // Contents
  const tocHeight = 52;
  pdf.setFillColor(...WHITE);
  pdf.setDrawColor(...PURPLE_BORDER);
  pdf.setLineWidth(0.8);
  pdf.roundedRect(MX, y, CW, tocHeight, 8, 8, 'FD');
  font(ctx, 'Cairo', 'bold', 9);
  pdf.setTextColor(...PURPLE_DEEP);
  pdf.text('المحتويات', RIGHT - 11, y + 16, { align: 'right' });
  const rows = [
    { label: 'القسم الأول - اختيار من متعدد', value: `${mcq} سؤالًا` },
    { label: 'القسم الثاني - صح أو خطأ', value: `${tf} سؤالًا` },
  ];
  rows.forEach((row, index) => {
    const rowY = y + 30 + index * 15;
    font(ctx, 'Cairo', 'normal', 9);
    pdf.setTextColor(55, 65, 81);
    pdf.text(textOf(row.label), RIGHT - 11, rowY, { align: 'right' });
    font(ctx, 'Cairo', 'bold', 8.5);
    const valueWidth = pdf.getTextWidth(row.value);
    pdf.setTextColor(...PURPLE);
    pdf.text(row.value, MX + 11, rowY, { align: 'left' });
    dottedLine(ctx, MX + 18 + valueWidth, RIGHT - 11 - pdf.getTextWidth(textOf(row.label)) - 8, rowY - 2.5);
  });
  y += tocHeight + 18;

  // Legend
  const legendText = textOf('الإجابة الصحيحة');
  font(ctx, 'Cairo', 'bold', 8);
  const chipW = pdf.getTextWidth(legendText) + 26;
  pdf.setFillColor(...GREEN_BG);
  pdf.setDrawColor(...GREEN_BORDER);
  pdf.setLineWidth(0.8);
  pdf.roundedRect(RIGHT - chipW, y, chipW, 17, 6, 6, 'FD');
  checkMark(pdf, RIGHT - chipW + 9, y + 10, 5, GREEN);
  font(ctx, 'Cairo', 'bold', 8);
  pdf.setTextColor(...GREEN_TEXT);
  pdf.text(legendText, RIGHT - 7, y + 11.5, { align: 'right' });
  font(ctx, 'Cairo', 'normal', 8.5);
  pdf.setTextColor(...GRAY_TEXT);
  pdf.text(textOf('الأسئلة مرقَّمة بالتسلسل الأصلي في الاختبار.'), RIGHT - chipW - 8, y + 11.5, { align: 'right' });

  // Footer
  const footY = A4_H - 40;
  pdf.setDrawColor(...PURPLE_BORDER);
  pdf.setLineWidth(0.5);
  pdf.line(MX, footY - 8, RIGHT, footY - 8);
  font(ctx, 'Cairo', 'normal', 7.5);
  pdf.setTextColor(156, 163, 175);
  const defaultDate = new Date().toLocaleDateString('en-GB', { day: '2-digit', month: 'long', year: 'numeric' });
  const dateText = textOf(branding.examDate || defaultDate);
  pdf.text(dateText, MX, footY + 4, { align: 'left' });
  pdf.text('quiz-space.live', RIGHT, footY + 4, { align: 'right' });
}

function drawSectionBand(ctx: Ctx, label: string, sub: string) {
  const { pdf } = ctx;
  if (ctx.y + 70 > A4_H - BOTTOM) newPage(ctx);
  pdf.setFillColor(...PURPLE_SOFT);
  pdf.setDrawColor(...PURPLE_BORDER);
  pdf.setLineWidth(0.8);
  pdf.roundedRect(MX, ctx.y, CW, 22, 7, 7, 'FD');
  font(ctx, 'Cairo', 'bold', 10);
  pdf.setTextColor(91, 33, 182);
  pdf.text(label, RIGHT - 11, ctx.y + 14.5, { align: 'right' });
  font(ctx, 'Cairo', 'normal', 7.5);
  pdf.setTextColor(...PURPLE);
  pdf.text(sub, MX + 11, ctx.y + 14.5, { align: 'left' });
  ctx.y += 22 + 8;
}

function drawBookletCard(ctx: Ctx, question: Question, number: number, essayHeight: number) {
  const { pdf } = ctx;
  const pad = 10;
  const innerLeft = MX + pad;
  const innerRight = RIGHT - pad;
  const innerWidth = innerRight - innerLeft;
  const questionText = textOf(question.text) || '—';
  const options = optionsOf(question);
  const explanation = textOf(question.explanation || '');
  const typeLabel = question.type === 'tf' ? 'صح / خطأ' : question.type === 'essay' ? 'سؤال مقالي' : 'اختيار من متعدد';

  font(ctx, 'Cairo', 'bold', 10.5);
  const questionLines = wrap(ctx, questionText, innerWidth);

  const gap = 6;
  // Same rule as the paper: an option that wraps gets a row of its own, so its words stay together in
  // the text a reader gets back instead of being split around the neighbouring option.
  font(ctx, 'Cairo', 'normal', 8.5);
  let columns = 2;
  let columnWidth = (innerWidth - gap) / 2;
  if (options.some(option => wrap(ctx, String(option), columnWidth - 34).length > 1)) {
    columns = 1;
    columnWidth = innerWidth;
  }
  const rows: { text: string; lines: string[]; index: number; correct: boolean }[][] = [];
  for (let row = 0; row < Math.ceil(options.length / columns); row += 1) {
    const cells = options.slice(row * columns, row * columns + columns).map((option, offset) => {
      font(ctx, 'Cairo', 'normal', 8.5);
      return {
        text: String(option),
        lines: wrap(ctx, String(option), columnWidth - 34),
        index: row * columns + offset,
        correct: row * columns + offset === question.correctIndex,
      };
    });
    rows.push(cells);
  }
  const rowHeights = rows.map((cells) => Math.max(19, Math.max(...cells.map((cell) => cell.lines.length)) * 11.5 + 7));
  const optionsHeight = rowHeights.reduce((sum, height) => sum + height + 4, 0);

  font(ctx, 'Cairo', 'normal', 8);
  const explanationLines = explanation ? wrap(ctx, explanation, innerWidth - 62) : [];
  const explanationHeight = explanation ? 10 + (explanationLines.length - 1) * 11.5 + 6 : 0;

  // The answer, spelled out under the options. A green box and a drawn tick say nothing to a machine
  // reading the sheet back, and nothing to a reader who cannot separate the green; the words and the
  // letter say it to both.
  const answerLetter = options.length && typeof question.correctIndex === 'number' && question.correctIndex >= 0 && question.correctIndex < options.length
    ? LETTERS[question.correctIndex]
    : '';
  // The letter and the option's own words, together: «الإجابة الصحيحة: (A) 1948». A bare letter is not
  // a key a machine can attach - the extractor binds a printed label to an option by that option's
  // wording, and once a transcription drops the letters printed beside the options, "A" names nothing.
  // On a 50-question export every printed key was dropped that way and 14 rows came back with the last
  // option chosen. The reference sheet the owner sent prints both, and so does this.
  font(ctx, 'Cairo', 'bold', 7.5);
  const answerText = answerLetter ? String(options[question.correctIndex] ?? '').trim() : '';
  const answerLine = answerLetter
    ? `${textOf('الإجابة الصحيحة')}: (${answerLetter})${answerText ? ` ${answerText}` : ''}`
    : '';
  const answerLines = answerLine ? wrap(ctx, answerLine, innerWidth) : [];
  const answerLabelHeight = answerLines.length ? 6 + (answerLines.length - 1) * 9.5 + 7 : 0;

  const cardHeight =
    20 + (questionLines.length - 1) * 15 + 8 + (options.length ? optionsHeight : essayHeight + 8) + answerLabelHeight + explanationHeight + 14;

  if (ctx.y + cardHeight > A4_H - BOTTOM) newPage(ctx);

  const top = ctx.y;
  pdf.setFillColor(...WHITE);
  pdf.setDrawColor(236, 231, 249);
  pdf.setLineWidth(0.8);
  pdf.roundedRect(MX, top, CW, cardHeight, 9, 9, 'FD');

  // Number chip (right, RTL start) and type label (left)
  const chipLabel = String(number);
  font(ctx, 'Cairo', 'bold', 8.5);
  const chipWidth = Math.max(22, pdf.getTextWidth(chipLabel) + 14);
  pdf.setFillColor(...PURPLE);
  pdf.roundedRect(innerRight - chipWidth, top + 8, chipWidth, 13, 6, 6, 'F');
  pdf.setTextColor(...WHITE);
  pdf.text(chipLabel, innerRight - chipWidth / 2, top + 17.3, { align: 'center' });
  font(ctx, 'Cairo', 'normal', 7.5);
  pdf.setTextColor(...PURPLE_LABEL);
  pdf.text(typeLabel, innerLeft, top + 17.3, { align: 'left' });

  let y = top + 22;
  font(ctx, 'Cairo', 'bold', 10.5);
  pdf.setTextColor(30, 27, 75);
  drawBlock(ctx, questionLines, innerLeft, y + 8, 15, 'left');
  y += (questionLines.length - 1) * 15 + 8 + 8;

  if (question.type === 'essay') {
    pdf.setFillColor(...PANEL);
    pdf.setDrawColor(203, 213, 225);
    pdf.setLineWidth(0.6);
    pdf.roundedRect(innerLeft, y, innerWidth, essayHeight, 4, 4, 'FD');
    font(ctx, 'Cairo', 'normal', 8);
    pdf.setTextColor(...MUTED_LIGHT);
    pdf.text('إجابة الطالب:', innerRight - 8, y + 13, { align: 'right' });
    y += essayHeight + 8;
  } else {
    rows.forEach((cells, rowIndex) => {
      const rowHeight = rowHeights[rowIndex];
      cells.forEach((cell, columnIndex) => {
        const cellLeft = innerLeft + columnIndex * (columnWidth + gap);
        if (cell.correct) {
          pdf.setFillColor(...GREEN_BG);
          pdf.setDrawColor(...GREEN_BORDER);
        } else {
          pdf.setFillColor(251, 251, 254);
          pdf.setDrawColor(238, 240, 246);
        }
        pdf.setLineWidth(0.7);
        pdf.roundedRect(cellLeft, y, columnWidth, rowHeight, 6, 6, 'FD');

        const circleX = cellLeft + columnWidth - 11;
        const circleY = y + rowHeight / 2;
        pdf.setFillColor(...(cell.correct ? GREEN : WHITE));
        pdf.setDrawColor(...(cell.correct ? GREEN : [196, 181, 253] as Rgb));
        pdf.setLineWidth(0.8);
        pdf.circle(circleX, circleY, 6, 'FD');
        font(ctx, 'Cairo', 'bold', 7);
        pdf.setTextColor(...(cell.correct ? WHITE : PURPLE));
        pdf.text(LETTERS[cell.index] || String(cell.index + 1), circleX, circleY + 2.4, { align: 'center' });

        font(ctx, 'Cairo', cell.correct ? 'bold' : 'normal', 8.5);
        pdf.setTextColor(...(cell.correct ? GREEN_TEXT : [55, 65, 81] as Rgb));
        const textBaseline = y + rowHeight / 2 - ((cell.lines.length - 1) * 11.5) / 2 + 3;
        drawBlock(ctx, cell.lines, cellLeft + columnWidth - 21, textBaseline, 11.5, 'right');

        if (cell.correct) checkMark(pdf, cellLeft + 12, y + rowHeight / 2 + 1, 5, GREEN);
      });
      y += rowHeight + 4;
    });
  }

  if (answerLines.length) {
    font(ctx, 'Cairo', 'bold', 7.5);
    pdf.setTextColor(...GREEN_TEXT);
    drawBlock(ctx, answerLines, innerRight - 2, y + 7, 9.5, 'right');
    y += answerLabelHeight;
  }

  if (explanation) {
    pdf.setDrawColor(...PURPLE_BORDER);
    pdf.setLineWidth(0.5);
    pdf.setLineDashPattern([1.6, 1.6], 0);
    pdf.line(innerLeft, y + 2, innerRight, y + 2);
    pdf.setLineDashPattern([], 0);

    const labelText = textOf('الشرح');
    font(ctx, 'Cairo', 'bold', 6.5);
    const pillWidth = pdf.getTextWidth(labelText) + 12;
    pdf.setFillColor(...PURPLE_SOFT);
    pdf.roundedRect(innerRight - pillWidth, y + 8, pillWidth, 11, 4, 4, 'F');
    pdf.setTextColor(124, 58, 237);
    pdf.text(labelText, innerRight - pillWidth / 2, y + 16, { align: 'center' });

    font(ctx, 'Cairo', 'normal', 8);
    pdf.setTextColor(...GRAY_TEXT);
    drawBlock(ctx, explanationLines, innerLeft, y + 17, 11.5, 'left');
  }

  ctx.y = top + cardHeight + 8;
}

function buildBooklet(ctx: Ctx, quiz: Quiz, branding: QuizPdfProBranding) {
  const essayHeight = essayHeightOf(branding.essayAnswerHeight);
  drawBookletCover(ctx, quiz, branding);
  newPage(ctx);

  const mcq = quiz.questions.filter((question) => question.type === 'mcq').length;
  const tf = quiz.questions.filter((question) => question.type === 'tf').length;
  const firstTrueFalse = quiz.questions.findIndex((question) => question.type === 'tf');
  const splitAt = firstTrueFalse > 0 && mcq + tf === quiz.questions.length ? firstTrueFalse : -1;

  drawSectionBand(ctx, 'القسم الأول: اختيار من متعدد', `${splitAt > 0 ? mcq : quiz.questions.length} سؤالًا`);

  quiz.questions.forEach((question, index) => {
    if (index === splitAt) drawSectionBand(ctx, 'القسم الثاني: صح أو خطأ', `${tf} سؤالًا`);
    drawBookletCard(ctx, question, index + 1, essayHeight);
  });
}

/* ------------------------------------------------------------------ */
/* Entry points                                                        */
/* ------------------------------------------------------------------ */

export async function createQuizPdfPro(
  quiz: Quiz,
  options: { variant: QuizPdfVariant; branding?: QuizPdfProBranding | null },
): Promise<Uint8Array> {
  const [{ jsPDF }, { cairoArabicFonts }, { caladeaSerifFont }] = await Promise.all([
    import('jspdf'),
    import('./pdfFonts/cairoArabicFonts'),
    import('./pdfFonts/caladeaSerifFont'),
  ]);

  const pdf = new jsPDF({
    orientation: 'portrait',
    unit: 'pt',
    format: 'a4',
    compress: true,
    putOnlyUsedFonts: true,
  });

  pdf.addFileToVFS('Cairo-Regular.ttf', cairoArabicFonts.regular);
  pdf.addFont('Cairo-Regular.ttf', 'Cairo', 'normal');
  pdf.addFileToVFS('Cairo-Bold.ttf', cairoArabicFonts.bold);
  pdf.addFont('Cairo-Bold.ttf', 'Cairo', 'bold');
  pdf.addFileToVFS('Caladea-Regular.ttf', caladeaSerifFont.regular);
  pdf.addFont('Caladea-Regular.ttf', 'Caladea', 'normal');
  pdf.setFont('Cairo', 'normal');
  // Keep logical order: jsPDF shapes Arabic itself, and forcing visual RTL
  // reverses mixed Arabic/Latin runs.
  pdf.setR2L(false);
  // Every line of the export goes out in logical order, so the file's own text layer can be read
  // back. See pdfLogicalText.ts for why jsPDF's default order cannot be.
  installLogicalTextLayer(pdf);

  const [markLight, markDark] = await Promise.all([loadMarkDataUrl('light'), loadMarkDataUrl('dark')]);

  const branding = options.branding || {};
  const title = textOf(branding.pdfTitle || quiz.title) || 'اختبار';
  const ctx: Ctx = {
    pdf,
    y: TOP,
    page: 1,
    variant: options.variant,
    markLight,
    markDark,
    headerLeft:
      options.variant === 'paper'
        ? `ورقة أسئلة - ${quiz.questions.length} سؤالًا`
        : 'كراسة مراجعة - الإجابات معلَّمة',
    headerRight: title,
  };

  if (options.variant === 'paper') {
    buildPaper(ctx, quiz, branding);
  } else {
    buildBooklet(ctx, quiz, branding);
  }

  drawFooters(ctx);
  return new Uint8Array(pdf.output('arraybuffer') as ArrayBuffer);
}

export function getQuizPdfProFileName(quiz: Quiz, variant: QuizPdfVariant) {
  const base = String(quiz.title || 'quiz')
    .replace(/[\\/:*?"<>|\n\r]+/g, '_')
    .replace(/\s+/g, '_')
    .slice(0, 90);
  return variant === 'answers' ? `إجابات_${base}.pdf` : `اختبار_${base}.pdf`;
}

/* ------------------------------------------------------------------ */
/* Defaults and printing                                               */
/* ------------------------------------------------------------------ */

/** Branding built from a quiz alone, for one-tap export and print. */
export function quizPdfProBranding(quiz: Quiz): QuizPdfProBranding {
  return {
    institutionName: quiz.creatorName || '',
    pdfTitle: quiz.title,
    pdfDescription: quiz.description || '',
    examDate: new Date().toLocaleDateString('en-GB', { day: '2-digit', month: 'long', year: 'numeric' }),
  };
}

/**
 * Prints the exam-paper layout. The browser prints the generated PDF itself, so
 * the sheet on paper is the same document the download gives. iOS cannot print a
 * PDF from a hidden frame, so there the file is opened for the share sheet.
 */
export type QuizPdfPrintResult = 'printed' | 'downloaded' | 'opened';

/**
 * Hands the paper to the printer.
 *
 * A phone cannot print a PDF from a hidden frame, and a window opened after the
 * PDF has been built is usually blocked as a popup, which is why tapping print
 * on a phone used to do nothing at all. So on a touch device the file is
 * downloaded to the device instead, and the caller tells the reader where it
 * went and what to tap next. On a desktop the browser prints the generated PDF
 * itself, so the sheet on paper is the same document the download gives.
 */
export async function printQuizPdfPro(
  quiz: Quiz,
  options: { branding?: QuizPdfProBranding | null } = {},
): Promise<QuizPdfPrintResult> {
  const bytes = await createQuizPdfPro(quiz, { variant: 'paper', branding: options.branding });
  const buffer = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(buffer).set(bytes);
  const url = URL.createObjectURL(new Blob([buffer], { type: 'application/pdf' }));
  const release = () => window.setTimeout(() => URL.revokeObjectURL(url), 90000);

  const isTouch = (navigator.maxTouchPoints ?? 0) > 0
    || /Android|iPad|iPhone|iPod|Mobile/i.test(navigator.userAgent);

  if (isTouch) {
    const link = document.createElement('a');
    link.href = url;
    link.download = getQuizPdfProFileName(quiz, 'paper');
    link.rel = 'noopener';
    document.body.appendChild(link);
    link.click();
    link.remove();
    release();
    return 'downloaded';
  }

  const frame = document.createElement('iframe');
  frame.setAttribute('aria-hidden', 'true');
  frame.style.cssText = 'position:fixed;right:0;bottom:0;width:1px;height:1px;border:0;opacity:0;pointer-events:none';
  frame.src = url;
  document.body.appendChild(frame);
  release();

  let opened = false;
  await new Promise<void>((resolve) => {
    let fired = false;
    const fire = () => {
      if (fired) return;
      fired = true;
      try {
        frame.contentWindow?.focus();
        frame.contentWindow?.print();
      } catch {
        opened = true;
        window.open(url, '_blank');
      }
      window.setTimeout(() => frame.remove(), 60000);
      resolve();
    };
    frame.onload = () => window.setTimeout(fire, 350);
    window.setTimeout(fire, 3000);
  });

  return opened ? 'opened' : 'printed';
}
