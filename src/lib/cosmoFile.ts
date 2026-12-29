/**
 * Files Cosmo hands to the user. txt / md / csv are written as UTF-8 downloads. A PDF is drawn page by page on a
 * canvas (the browser shapes Arabic and handles right-to-left; jsPDF's own text path does not) and the pages are
 * placed into an A4 PDF, so the letters join and the lines run the right way. A chart is the exception: it is drawn
 * with jsPDF's own vector operations and the Cairo font, because a chart is shapes and numbers, not running text.
 *
 * The PDF layout is the styled reference design: a dark-green/gold cover, a coloured contents page when the document
 * has enough sections, a colour band per section, callout boxes and styled tables. The markdown conventions that feed
 * it (the model is told these in its prompt):
 *   # section (colour band)   ## subhead (gold bar)   ### smaller subhead
 *   | a | b |  +  |---|---|  + rows            -> styled table (blank line after it)
 *   > تعريف: …                                  -> green definition box
 *   > اسكيمة الحفظ — عنوان  (or للحفظ / خلاصة)  -> yellow dashed memorisation box
 *   > معادلة: …  (or قانون / Formula)           -> blue formula box
 *   > تنبيه امتحان: …  (or تنبيه / مهم / تحذير) -> red exam-tip box
 *   > أي كلام تاني                              -> definition box titled «ملحوظة»
 * Inside a callout, "- …" lines stay list items. English labels (Definition / Formula / Exam tip) work too.
 */
import type { CosmoChartSpec } from './cosmoChart';
export type CosmoFileFormat = 'txt' | 'md' | 'pdf' | 'csv';
/** A one-hour signed link to the stored copy. The worker deletes the stored file when the hour is up. */
export interface CosmoFileLink { url: string; path: string; expiresAt: string }
export interface CosmoFileSpec { format: CosmoFileFormat; title: string; content: string; link?: CosmoFileLink; chart?: CosmoChartSpec; textPdf?: boolean }

export type CalloutTone = 'def' | 'mem' | 'formula' | 'tip';
export interface CalloutItem { text: string; marker?: string }
export type DocBlock =
  | { kind: 'h1' | 'h2' | 'h3' | 'p'; text: string }
  | { kind: 'li'; text: string; marker: string }
  | { kind: 'callout'; tone: CalloutTone; title: string; items: CalloutItem[] }
  | { kind: 'table'; header: string[]; rows: string[][] };

const ARABIC = /[\u0600-\u06FF\u0750-\u077F\uFB50-\uFDFF\uFE70-\uFEFF]/;
export const hasArabic = (s: string) => ARABIC.test(s);

const stripInline = (s: string) => s.replace(/\*\*(.+?)\*\*/g, '$1').replace(/__(.+?)__/g, '$1').replace(/`([^`]+)`/g, '$1').replace(/\*(.+?)\*/g, '$1').trim();

const LI_RE = /^(?:[-*•]|(\d+|[\u0660-\u0669]+)[.)\-])\s+(.*)$/;

/** One table row: outer pipes optional, "\|" is a literal pipe inside a cell. */
function splitRow(line: string): string[] {
  const body = line.trim().replace(/^\|/, '').replace(/\|$/, '');
  return body.split(/(?<!\\)\|/).map((c) => stripInline(c.replace(/\\\|/g, '|')));
}
const isSeparatorRow = (line: string) => {
  if (!line.includes('-')) return false;
  const cells = line.trim().replace(/^\|/, '').replace(/\|$/, '').split('|');
  return cells.length >= 2 && cells.every((c) => /^\s*:?-+:?\s*$/.test(c));
};

/** Leading label of a blockquote decides the box tone. Longest labels first so «تنبيه امتحان» wins over «تنبيه». */
const CALLOUT_LABELS: Array<{ tone: CalloutTone; re: RegExp }> = [
  { tone: 'tip', re: /^(تنبيه\s+امتحان|تنبيه|تحذير|مهم|exam\s*tip|warning|important)(?=$|[\s:：—–-])/i },
  { tone: 'mem', re: /^(اسكيمة\s+الحفظ|إسكيمة\s+الحفظ|للحفظ|خلاصة|memorisation|memorization|summary)(?=$|[\s:：—–-])/i },
  { tone: 'formula', re: /^(معادلة|قانون|formula|equation)(?=$|[\s:：—–-])/i },
  { tone: 'def', re: /^(التعريف|تعريف|definition)(?=$|[\s:：—–-])/i },
];

function parseCallout(rawLines: string[]): DocBlock {
  const lines = rawLines.map((l) => l.trim());
  const firstIdx = lines.findIndex(Boolean);
  const first = firstIdx >= 0 ? lines[firstIdx].replace(/\*\*/g, '').replace(/__/g, '') : '';
  const restLines = firstIdx >= 0 ? lines.slice(firstIdx + 1) : [];
  let tone: CalloutTone = 'def';
  let title = hasArabic(lines.join(' ')) ? 'ملحوظة' : 'Note';
  let bodyFirst = '';
  let labelled = false;
  for (const { tone: t, re } of CALLOUT_LABELS) {
    const m = re.exec(first);
    if (!m) continue;
    labelled = true;
    tone = t;
    const label = stripInline(m[1]);
    const rest = first.slice(m[0].length).trim();
    if (!rest) {
      title = label;
    } else if (/^[:：]/.test(rest)) {
      title = label;
      bodyFirst = rest.slice(1).trim();
    } else if (/^[—–-]/.test(rest)) {
      // «اسكيمة الحفظ — قواعد تصحيح الكثافة»: the dash part is the box's own title, body follows on later lines.
      const sub = stripInline(rest.slice(1));
      title = sub ? `${label} — ${sub}` : label;
    } else {
      // «تعريف الخلية: هي …» — a short phrase before the colon belongs to the title, the rest is body.
      const colon = rest.search(/[:：]/);
      if (colon > 0 && colon <= 50) {
        title = `${label} ${stripInline(rest.slice(0, colon))}`;
        bodyFirst = rest.slice(colon + 1).trim();
      } else {
        title = label;
        bodyFirst = rest;
      }
    }
    break;
  }
  const bodyLines = labelled ? [bodyFirst, ...restLines] : lines.slice(firstIdx >= 0 ? firstIdx : 0);
  const items: CalloutItem[] = [];
  let plain: string[] = [];
  const flushPlain = () => { if (plain.length) { items.push({ text: stripInline(plain.join(' ')) }); plain = []; } };
  for (const line of bodyLines) {
    if (!line) { flushPlain(); continue; }
    const li = LI_RE.exec(line);
    if (li) { flushPlain(); items.push({ marker: li[1] ? `${li[1]}.` : '•', text: stripInline(li[2]) }); continue; }
    plain.push(line);
  }
  flushPlain();
  return { kind: 'callout', tone, title, items: items.filter((i) => i.text) };
}

/**
 * Light markdown: # / ## / ### headings, "-", "*", "•" and "1." / "١." list items, blank-line paragraphs,
 * pipe tables with a separator row, and "> " blockquotes as callout boxes (see the file header for the labels).
 */
export function parseDocument(content: string): DocBlock[] {
  const blocks: DocBlock[] = [];
  let para: string[] = [];
  const flush = () => { if (para.length) { blocks.push({ kind: 'p', text: stripInline(para.join(' ')) }); para = []; } };
  const lines = content.replace(/\r/g, '').split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trim();
    if (!line) { flush(); continue; }
    if (/^[-*_]{3,}$/.test(line)) { flush(); continue; }
    if (line.startsWith('>')) {
      flush();
      const quote: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        quote.push(lines[i].trim().replace(/^>\s?/, ''));
        i++;
      }
      i--; // the for loop steps past the last quote line
      blocks.push(parseCallout(quote));
      continue;
    }
    // A table is a header row whose next line is all dashes and pipes; a lone "|" in prose stays prose.
    if (line.includes('|') && i + 1 < lines.length && isSeparatorRow(lines[i + 1].trim())) {
      const header = splitRow(line);
      if (header.length >= 2) {
        flush();
        const rows: string[][] = [];
        i += 2;
        while (i < lines.length) {
          const rowLine = lines[i].trim();
          if (!rowLine || !rowLine.includes('|') || rowLine.startsWith('>') || rowLine.startsWith('#')) break;
          const cells = splitRow(rowLine);
          rows.push(header.map((_, c) => cells[c] ?? ''));
          i++;
        }
        i--;
        blocks.push({ kind: 'table', header, rows });
        continue;
      }
    }
    const h = /^(#{1,6})\s+(.*)$/.exec(line);
    if (h) {
      flush();
      blocks.push({ kind: h[1].length === 1 ? 'h1' : h[1].length === 2 ? 'h2' : 'h3', text: stripInline(h[2]) });
      continue;
    }
    const li = LI_RE.exec(line);
    if (li) { flush(); blocks.push({ kind: 'li', marker: li[1] ? `${li[1]}.` : '•', text: stripInline(li[2]) }); continue; }
    para.push(line);
  }
  flush();
  return blocks;
}

export function safeFileName(title: string, ext: string): string {
  const base = title.replace(/[\\/:*?"<>|\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 60) || 'cosmo';
  return `${base}.${ext}`;
}

function saveBlob(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = name;
  document.body.appendChild(a);
  a.click();
  a.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 4000);
}

const PAGE_W = 1240;
const PAGE_H = 1754; // A4 portrait at 150 dpi
const MARGIN_X = 100;
const CONTENT_W = PAGE_W - MARGIN_X * 2;
const TOP = 92;
const BOTTOM = PAGE_H - 130; // footer (rule + title + page number) lives below this
const BODY_FONT = "'Cairo', 'Tajawal', 'Harmattan', 'Segoe UI', Arial, sans-serif";
/** The reference design's heading face; Cairo carries it when Noto Kufi Arabic is not on the device. */
const HEAD_FONT = "'Noto Kufi Arabic', 'Cairo', 'Tajawal', 'Segoe UI', Arial, sans-serif";
const SECTION_COLORS = ['#12805f', '#d9a72e', '#4a5fc1', '#c0392b', '#b9770e', '#6c3483', '#1a5276'];
const GOLD = '#d9a72e';
const GOLD_LIGHT = '#f0c75e';
const INK = '#1c2b28';
const MUTED = '#5c7169';

const TONES: Record<CalloutTone, { bg: string; bar: string; border: string; title: string; icon: string; dashed?: boolean }> = {
  def: { bg: '#e8f4ef', bar: '#12805f', border: '#bfe3d2', title: '#0d5c4c', icon: 'i' },
  mem: { bg: '#fff7e0', bar: GOLD, border: GOLD, title: '#8a6408', icon: '★', dashed: true },
  formula: { bg: '#eef1fb', bar: '#4a5fc1', border: '#ccd4f2', title: '#2c3a7d', icon: '=' },
  tip: { bg: '#fdeeee', bar: '#c0392b', border: '#f3c6c0', title: '#96281b', icon: '!' },
};

async function loadFonts() {
  try {
    await Promise.all([
      document.fonts.load("700 44px 'Noto Kufi Arabic'"),
      document.fonts.load("800 44px 'Noto Kufi Arabic'"),
      document.fonts.load("400 28px 'Cairo'"),
      document.fonts.load("700 28px 'Cairo'"),
      document.fonts.load("800 28px 'Cairo'"),
      document.fonts.load("28px 'Harmattan'"),
    ]);
  } catch { /* fall back to system fonts */ }
}

function wrap(ctx: CanvasRenderingContext2D, text: string, maxWidth: number): string[] {
  const words = text.split(/\s+/).filter(Boolean);
  const lines: string[] = [];
  let cur = '';
  for (const w of words) {
    if (ctx.measureText(w).width > maxWidth) {
      // One word wider than the column (a long formula or URL): break it by characters rather than overflow.
      if (cur) { lines.push(cur); cur = ''; }
      let chunk = '';
      for (const ch of w) {
        if (chunk && ctx.measureText(chunk + ch).width > maxWidth) { lines.push(chunk); chunk = ch; } else chunk += ch;
      }
      cur = chunk;
      continue;
    }
    const trial = cur ? `${cur} ${w}` : w;
    if (cur && ctx.measureText(trial).width > maxWidth) { lines.push(cur); cur = w; } else cur = trial;
  }
  if (cur) lines.push(cur);
  return lines;
}

/** Darken a #rrggbb colour by a factor (0..1) for gradient stops and table headers. */
function shade(hex: string, factor: number): string {
  const n = parseInt(hex.slice(1), 16);
  const ch = (v: number) => Math.max(0, Math.min(255, Math.round(v * factor))).toString(16).padStart(2, '0');
  return `#${ch((n >> 16) & 255)}${ch((n >> 8) & 255)}${ch(n & 255)}`;
}

function roundedRect(ctx: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  const rr = Math.min(r, w / 2, h / 2);
  ctx.beginPath();
  ctx.moveTo(x + rr, y);
  ctx.arcTo(x + w, y, x + w, y + h, rr);
  ctx.arcTo(x + w, y + h, x, y + h, rr);
  ctx.arcTo(x, y + h, x, y, rr);
  ctx.arcTo(x, y, x + w, y, rr);
  ctx.closePath();
}

function setLetterSpacing(ctx: CanvasRenderingContext2D, px: number) {
  (ctx as CanvasRenderingContext2D & { letterSpacing?: string }).letterSpacing = `${px}px`;
}

interface TextLine {
  text: string; font: string; size: number; color: string; rtl: boolean;
  lineH: number; indent: number; marker?: string; markerColor?: string; center?: boolean;
}

/**
 * One piece of the content flow. `height` excludes `before`. A flow that can break across pages offers `split`,
 * which returns a head that fits the given height and the rest; callouts and tables are `keepTogether`, so they
 * move whole to the next page when they fit on one, and only split when taller than a page.
 */
interface Flow {
  height: number;
  before: number;
  minHeight: number;
  keepWithNext?: boolean;
  keepTogether?: boolean;
  tag?: number;
  draw: (ctx: CanvasRenderingContext2D, y: number) => void;
  split?: (avail: number) => { head: Flow; rest: Flow } | null;
}

export async function renderPdfPages(spec: CosmoFileSpec): Promise<HTMLCanvasElement[]> {
  await loadFonts();
  const blocks = parseDocument(spec.content);
  // The cover already says it: drop a first heading that repeats the title.
  const norm = (t: string) => t.replace(/[\s:：\-–]+/g, '').toLowerCase();
  if (blocks[0]?.kind === 'h1' && (norm(blocks[0].text).includes(norm(spec.title)) || norm(spec.title).includes(norm(blocks[0].text)))) blocks.shift();
  const docRtl = hasArabic(spec.title) || hasArabic(spec.content);
  const measure = document.createElement('canvas').getContext('2d')!;
  const rtlOf = (text: string) => (hasArabic(text) ? true : docRtl && !/[A-Za-z]/.test(text));
  const wrapText = (text: string, font: string, rtl: boolean, maxW: number) => {
    measure.font = font;
    measure.direction = rtl ? 'rtl' : 'ltr';
    return wrap(measure, text, maxW);
  };

  const drawTextLine = (ctx: CanvasRenderingContext2D, l: TextLine, y: number, inset: number) => {
    const ty = y + Math.max(0, (l.lineH - l.size) / 2) - 2;
    if (l.marker) {
      const cx = l.rtl ? PAGE_W - MARGIN_X - inset - 20 : MARGIN_X + inset + 20;
      const cy = y + l.lineH / 2 - 2;
      ctx.fillStyle = l.markerColor ?? '#12805f';
      if (l.marker === '•') {
        ctx.beginPath();
        ctx.arc(cx, cy, 7, 0, Math.PI * 2);
        ctx.fill();
      } else {
        ctx.beginPath();
        ctx.arc(cx, cy, 19, 0, Math.PI * 2);
        ctx.fill();
        ctx.fillStyle = '#ffffff';
        ctx.font = `700 21px ${BODY_FONT}`;
        ctx.direction = 'ltr';
        ctx.textAlign = 'center';
        ctx.fillText(l.marker.replace(/\.$/, ''), cx, cy - 11);
      }
    }
    ctx.font = l.font;
    ctx.fillStyle = l.color;
    ctx.direction = l.rtl ? 'rtl' : 'ltr';
    if (l.center) {
      ctx.textAlign = 'center';
      ctx.fillText(l.text, PAGE_W / 2, ty);
    } else if (l.rtl) {
      ctx.textAlign = 'right';
      ctx.fillText(l.text, PAGE_W - MARGIN_X - inset - l.indent, ty);
    } else {
      ctx.textAlign = 'left';
      ctx.fillText(l.text, MARGIN_X + inset + l.indent, ty);
    }
  };

  /** A block of wrapped lines (paragraph, list item, subhead) that may split between lines. */
  const textFlow = (lines: TextLine[], before: number, extra?: (ctx: CanvasRenderingContext2D, y: number, h: number) => void): Flow => {
    const height = lines.reduce((s, l) => s + l.lineH, 0);
    return {
      height,
      before,
      minHeight: lines[0]?.lineH ?? 0,
      draw: (ctx, y) => {
        extra?.(ctx, y, height);
        let cy = y;
        for (const l of lines) { drawTextLine(ctx, l, cy, 0); cy += l.lineH; }
      },
      split: (avail) => {
        let n = 0;
        let used = 0;
        while (n < lines.length && used + lines[n].lineH <= avail) { used += lines[n].lineH; n++; }
        if (n === 0 || n >= lines.length) return null;
        if (lines.length - n === 1 && n > 1) n--; // never leave a single widow line on the next page
        return { head: textFlow(lines.slice(0, n), before, extra), rest: textFlow(lines.slice(n), 0) };
      },
    };
  };

  const paraLines = (text: string, size: number, color: string, lineH: number, indent = 0, marker?: string, markerColor?: string): TextLine[] => {
    const rtl = rtlOf(text);
    const font = `400 ${size}px ${BODY_FONT}`;
    return wrapText(text, font, rtl, CONTENT_W - indent).map((t, i) => ({
      text: t, font, size, color, rtl, lineH, indent, marker: i === 0 ? marker : undefined, markerColor,
    }));
  };

  const calloutFlow = (block: Extract<DocBlock, { kind: 'callout' }>, before: number): Flow => {
    const tone = TONES[block.tone];
    const padX = 36;
    const padTop = 24;
    const padBottom = 24;
    const innerW = CONTENT_W - padX * 2 - 16;
    const titleRtl = rtlOf(block.title);
    const titleFont = `800 30px ${HEAD_FONT}`;
    const titleLines = wrapText(block.title, titleFont, titleRtl, innerW - 58);
    const body: TextLine[] = [];
    for (const item of block.items) {
      const indent = item.marker ? 42 : 0;
      // A formula line with no Arabic reads left-to-right, centred and bold, like the reference's blue boxes.
      if (block.tone === 'formula' && !hasArabic(item.text)) {
        const font = `700 30px ${BODY_FONT}`;
        for (const t of wrapText(item.text, font, false, innerW)) {
          body.push({ text: t, font, size: 30, color: tone.title, rtl: false, lineH: 52, indent: 0, center: true });
        }
      } else {
        const rtl = rtlOf(item.text);
        const font = `400 28px ${BODY_FONT}`;
        wrapText(item.text, font, rtl, innerW - indent).forEach((t, i) => {
          body.push({ text: t, font, size: 28, color: INK, rtl, lineH: 48, indent, marker: i === 0 ? item.marker : undefined, markerColor: tone.bar });
        });
      }
    }
    const make = (withTitle: boolean, lines: TextLine[], flowBefore: number): Flow => {
      const titleH = withTitle ? titleLines.length * 46 + (lines.length ? 8 : 0) : 0;
      const height = padTop + titleH + lines.reduce((s, l) => s + l.lineH, 0) + padBottom;
      return {
        height,
        before: flowBefore,
        minHeight: padTop + titleH + (lines[0]?.lineH ?? 0) + padBottom,
        keepTogether: true,
        draw: (ctx, y) => {
          roundedRect(ctx, MARGIN_X, y, CONTENT_W, height, 20);
          ctx.fillStyle = tone.bg;
          ctx.fill();
          ctx.save();
          roundedRect(ctx, MARGIN_X, y, CONTENT_W, height, 20);
          ctx.clip();
          ctx.fillStyle = tone.bar;
          // The thick bar sits on the reading-start side: right for Arabic, left otherwise.
          if (docRtl) ctx.fillRect(PAGE_W - MARGIN_X - 10, y, 10, height);
          else ctx.fillRect(MARGIN_X, y, 10, height);
          ctx.restore();
          roundedRect(ctx, MARGIN_X, y, CONTENT_W, height, 20);
          ctx.strokeStyle = tone.border;
          ctx.lineWidth = tone.dashed ? 3 : 2;
          if (tone.dashed) ctx.setLineDash([12, 9]);
          ctx.stroke();
          ctx.setLineDash([]);
          let cy = y + padTop;
          if (withTitle) {
            const iconCx = titleRtl ? PAGE_W - MARGIN_X - padX - 22 : MARGIN_X + padX + 22;
            ctx.fillStyle = tone.bar;
            ctx.beginPath();
            ctx.arc(iconCx, cy + 21, 21, 0, Math.PI * 2);
            ctx.fill();
            ctx.fillStyle = '#ffffff';
            ctx.font = `800 24px ${BODY_FONT}`;
            ctx.direction = 'ltr';
            ctx.textAlign = 'center';
            ctx.fillText(tone.icon, iconCx, cy + 9);
            for (const t of titleLines) {
              ctx.font = titleFont;
              ctx.fillStyle = tone.title;
              ctx.direction = titleRtl ? 'rtl' : 'ltr';
              ctx.textAlign = titleRtl ? 'right' : 'left';
              ctx.fillText(t, titleRtl ? PAGE_W - MARGIN_X - padX - 58 : MARGIN_X + padX + 58, cy + 4);
              cy += 46;
            }
            if (lines.length) cy += 8;
          }
          for (const l of lines) {
            // Body text is inset from the box edge; drawTextLine measures from the page margin.
            drawTextLine(ctx, l, cy, padX + 8);
            cy += l.lineH;
          }
        },
        split: (avail) => {
          const overhead = padTop + titleH + padBottom;
          let n = 0;
          let used = overhead;
          while (n < lines.length && used + lines[n].lineH <= avail) { used += lines[n].lineH; n++; }
          if (n === 0 || n >= lines.length) return null;
          return { head: make(withTitle, lines.slice(0, n), flowBefore), rest: make(false, lines.slice(n), 18) };
        },
      };
    };
    return make(true, body, before);
  };

  const tableFlow = (block: Extract<DocBlock, { kind: 'table' }>, before: number, headerColor: string): Flow => {
    const tableRtl = hasArabic(block.header.join(' ')) || docRtl;
    const cols = block.header.length;
    const padX = 18;
    const lineH = 40;
    const padY = 13;
    const headFont = `700 27px ${HEAD_FONT}`;
    const cellFont = `400 27px ${BODY_FONT}`;
    // Column widths follow the longest content in each column, capped so one wide column cannot starve the rest.
    const weights = block.header.map((h, c) => {
      let w = 0;
      for (const text of [h, ...block.rows.map((r) => r[c] ?? '')]) {
        measure.font = cellFont;
        measure.direction = rtlOf(text) ? 'rtl' : 'ltr';
        w = Math.max(w, Math.min(measure.measureText(text).width, 430));
      }
      return w + padX * 2 + 24;
    });
    const totalWeight = weights.reduce((s, w) => s + w, 0);
    let widths = weights.map((w) => (w / totalWeight) * CONTENT_W);
    const minW = Math.min(120, CONTENT_W / cols);
    if (widths.some((w) => w < minW)) {
      const fixed = widths.map((w) => Math.max(w, minW));
      const scale = CONTENT_W / fixed.reduce((s, w) => s + w, 0);
      widths = fixed.map((w) => w * scale);
    }
    const cellLines = (text: string, c: number, font: string) =>
      wrapText(text || ' ', font, rtlOf(text), widths[c] - padX * 2);
    const headerCells = block.header.map((h, c) => cellLines(h, c, headFont));
    const headerH = Math.max(...headerCells.map((l) => l.length)) * lineH + padY * 2;
    const rowCells = block.rows.map((row) => row.map((cell, c) => cellLines(cell, c, cellFont)));
    const rowHeights = rowCells.map((cells) => Math.max(...cells.map((l) => l.length)) * lineH + padY * 2);
    // Visual left edge of each column: in an Arabic table the first column is the rightmost.
    const colX: number[] = [];
    let acc = 0;
    for (let c = 0; c < cols; c++) {
      colX.push(tableRtl ? PAGE_W - MARGIN_X - acc - widths[c] : MARGIN_X + acc);
      acc += widths[c];
    }
    const drawCell = (ctx: CanvasRenderingContext2D, lines: string[], c: number, y: number, font: string, color: string) => {
      ctx.font = font;
      ctx.fillStyle = color;
      lines.forEach((t, i) => {
        const ty = y + padY + i * lineH + 4;
        if (hasArabic(t)) {
          ctx.direction = 'rtl';
          ctx.textAlign = 'right';
          ctx.fillText(t, colX[c] + widths[c] - padX, ty);
        } else if (/^[\d\s.,%+\-/=()°×x:]+$/i.test(t.trim())) {
          ctx.direction = 'ltr';
          ctx.textAlign = 'center';
          ctx.fillText(t, colX[c] + widths[c] / 2, ty);
        } else {
          ctx.direction = 'ltr';
          ctx.textAlign = tableRtl ? 'right' : 'left';
          ctx.fillText(t, tableRtl ? colX[c] + widths[c] - padX : colX[c] + padX, ty);
        }
      });
    };
    const make = (fromRow: number, toRow: number, flowBefore: number): Flow => {
      const rowsH = rowHeights.slice(fromRow, toRow).reduce((s, h) => s + h, 0);
      const height = headerH + rowsH;
      return {
        height,
        before: flowBefore,
        minHeight: headerH + (rowHeights[fromRow] ?? 0),
        keepTogether: true,
        draw: (ctx, y) => {
          ctx.save();
          roundedRect(ctx, MARGIN_X, y, CONTENT_W, height, 16);
          ctx.clip();
          ctx.fillStyle = '#ffffff';
          ctx.fillRect(MARGIN_X, y, CONTENT_W, height);
          ctx.fillStyle = headerColor;
          ctx.fillRect(MARGIN_X, y, CONTENT_W, headerH);
          let cy = y + headerH;
          for (let r = fromRow; r < toRow; r++) {
            if ((r - fromRow) % 2 === 1) {
              ctx.fillStyle = '#f4f8f5';
              ctx.fillRect(MARGIN_X, cy, CONTENT_W, rowHeights[r]);
            }
            cy += rowHeights[r];
          }
          ctx.restore();
          // Grid lines over the fills, then the text.
          ctx.strokeStyle = '#d7e4dd';
          ctx.lineWidth = 2;
          cy = y + headerH;
          for (let r = fromRow; r < toRow; r++) {
            ctx.beginPath();
            ctx.moveTo(MARGIN_X, cy);
            ctx.lineTo(PAGE_W - MARGIN_X, cy);
            ctx.stroke();
            cy += rowHeights[r];
          }
          for (let c = 0; c < cols; c++) {
            ctx.beginPath();
            ctx.moveTo(colX[c], y);
            ctx.lineTo(colX[c], y + height);
            ctx.stroke();
          }
          roundedRect(ctx, MARGIN_X, y, CONTENT_W, height, 16);
          ctx.stroke();
          headerCells.forEach((lines, c) => drawCell(ctx, lines, c, y, headFont, '#ffffff'));
          cy = y + headerH;
          for (let r = fromRow; r < toRow; r++) {
            rowCells[r].forEach((lines, c) => drawCell(ctx, lines, c, cy, cellFont, INK));
            cy += rowHeights[r];
          }
        },
        split: (avail) => {
          let n = fromRow;
          let used = headerH;
          while (n < toRow && used + rowHeights[n] <= avail) { used += rowHeights[n]; n++; }
          if (n === fromRow || n >= toRow) return null;
          // The rest repeats the header row, so a split table never loses its column names.
          return { head: make(fromRow, n, flowBefore), rest: make(n, toRow, 18) };
        },
      };
    };
    return make(0, block.rows.length, before);
  };

  // Contents entries: sections when there are at least three, else subheads when there are at least four of them.
  const h1Count = blocks.filter((b) => b.kind === 'h1').length;
  const h2Count = blocks.filter((b) => b.kind === 'h2').length;
  const tocKind: 'h1' | 'h2' | null = h1Count >= 3 ? 'h1' : h1Count === 0 && h2Count >= 4 ? 'h2' : null;
  const tocEntries = tocKind ? blocks.filter((b) => b.kind === tocKind).map((b) => (b as { text: string }).text) : [];

  const flows: Flow[] = [];
  let sectionIdx = -1;
  let sectionColor = '#0d5c4c';
  let tocTag = 0;
  for (const b of blocks) {
    if (b.kind === 'h1') {
      sectionIdx++;
      sectionColor = SECTION_COLORS[sectionIdx % SECTION_COLORS.length];
      const color = sectionColor;
      const rtl = rtlOf(b.text);
      const font = `800 44px ${HEAD_FONT}`;
      const titleLines = wrapText(b.text, font, rtl, CONTENT_W - 76).slice(0, 3);
      const height = 44 + titleLines.length * 64 + 30;
      const label = `SECTION ${String(sectionIdx + 1).padStart(2, '0')}`;
      flows.push({
        height,
        before: 40,
        minHeight: height,
        keepWithNext: true,
        tag: tocKind === 'h1' ? tocTag++ : undefined,
        draw: (ctx, y) => {
          const grad = ctx.createLinearGradient(MARGIN_X, y, PAGE_W - MARGIN_X, y + height);
          grad.addColorStop(0, shade(color, 0.62));
          grad.addColorStop(1, color);
          roundedRect(ctx, MARGIN_X, y, CONTENT_W, height, 22);
          ctx.fillStyle = grad;
          ctx.fill();
          ctx.fillStyle = 'rgba(255,255,255,0.14)';
          ctx.beginPath();
          ctx.arc(rtl ? MARGIN_X + 30 : PAGE_W - MARGIN_X - 30, y + height - 10, 74, 0, Math.PI * 2);
          ctx.fill();
          ctx.direction = 'ltr';
          ctx.textAlign = rtl ? 'right' : 'left';
          ctx.fillStyle = 'rgba(255,255,255,0.85)';
          ctx.font = `700 21px ${BODY_FONT}`;
          setLetterSpacing(ctx, 6);
          ctx.fillText(label, rtl ? PAGE_W - MARGIN_X - 38 : MARGIN_X + 38, y + 26);
          setLetterSpacing(ctx, 0);
          ctx.fillStyle = '#ffffff';
          ctx.font = font;
          ctx.direction = rtl ? 'rtl' : 'ltr';
          titleLines.forEach((t, i) => ctx.fillText(t, rtl ? PAGE_W - MARGIN_X - 38 : MARGIN_X + 38, y + 62 + i * 64));
        },
      });
    } else if (b.kind === 'h2') {
      const rtl = rtlOf(b.text);
      const font = `800 36px ${HEAD_FONT}`;
      const lines: TextLine[] = wrapText(b.text, font, rtl, CONTENT_W - 34).map((t) => ({
        text: t, font, size: 36, color: '#0d4f43', rtl, lineH: 58, indent: 34,
      }));
      const flow = textFlow(lines, 34, (ctx, y, h) => {
        ctx.fillStyle = GOLD;
        roundedRect(ctx, rtl ? PAGE_W - MARGIN_X - 9 : MARGIN_X, y + 6, 9, h - 12, 5);
        ctx.fill();
      });
      flow.keepWithNext = true;
      if (tocKind === 'h2') flow.tag = tocTag++;
      flows.push(flow);
    } else if (b.kind === 'h3') {
      const rtl = rtlOf(b.text);
      const font = `700 31px ${HEAD_FONT}`;
      const lines: TextLine[] = wrapText(b.text, font, rtl, CONTENT_W - 30).map((t) => ({
        text: t, font, size: 31, color: shade(sectionColor, 0.85), rtl, lineH: 50, indent: 30,
      }));
      const flow = textFlow(lines, 26, (ctx, y) => {
        ctx.fillStyle = GOLD;
        ctx.beginPath();
        ctx.arc(rtl ? PAGE_W - MARGIN_X - 9 : MARGIN_X + 9, y + 24, 8, 0, Math.PI * 2);
        ctx.fill();
      });
      flow.keepWithNext = true;
      flows.push(flow);
    } else if (b.kind === 'li') {
      flows.push(textFlow(paraLines(b.text, 29, INK, 50, 52, b.marker, shade(sectionColor, 0.9)), 7));
    } else if (b.kind === 'callout') {
      flows.push(calloutFlow(b, 22));
    } else if (b.kind === 'table') {
      flows.push(tableFlow(b, 22, shade(sectionColor, 0.82)));
    } else {
      flows.push(textFlow(paraLines(b.text, 29, INK, 52), 15));
    }
  }

  // Pagination. Headings keep with what follows; callouts/tables stay whole when they fit on one page.
  const fullAvail = BOTTOM - TOP;
  const contentPages: Array<Array<{ flow: Flow; y: number }>> = [[]];
  const tagPage = new Map<number, number>();
  let cursor = TOP;
  const newPage = () => { contentPages.push([]); cursor = TOP; };
  const place = (flowIn: Flow) => {
    let flow: Flow | null = flowIn;
    while (flow) {
      const page = contentPages[contentPages.length - 1];
      const empty = page.length === 0;
      const before = empty ? 0 : flow.before;
      const avail = BOTTOM - cursor;
      if (before + flow.height <= avail) {
        if (flow.tag !== undefined) tagPage.set(flow.tag, contentPages.length - 1);
        page.push({ flow, y: cursor + before });
        cursor += before + flow.height;
        return;
      }
      if (!empty && flow.keepTogether && flow.height <= fullAvail) { newPage(); continue; }
      const split = flow.split?.(avail - before);
      if (split) {
        page.push({ flow: split.head, y: cursor + before });
        newPage();
        flow = split.rest;
        continue;
      }
      if (!empty) { newPage(); continue; }
      // Taller than a page and unsplittable (a single huge row): draw it anyway rather than loop forever.
      if (flow.tag !== undefined) tagPage.set(flow.tag, contentPages.length - 1);
      page.push({ flow, y: cursor });
      cursor = BOTTOM;
      return;
    }
  };
  flows.forEach((flow, idx) => {
    if (flow.keepWithNext && contentPages[contentPages.length - 1].length) {
      // A heading is never the last thing on a page: it moves with the next block's first chunk.
      let need = flow.before + flow.height;
      for (let j = idx + 1; j < flows.length; j++) {
        need += flows[j].before + (flows[j].keepWithNext ? flows[j].height : Math.min(flows[j].minHeight, 170));
        if (!flows[j].keepWithNext) break;
      }
      if (cursor + need > BOTTOM) newPage();
    }
    place(flow);
  });

  const tocPerPage = 13;
  const tocPages = tocEntries.length ? Math.ceil(tocEntries.length / tocPerPage) : 0;
  const totalPages = 1 + tocPages + contentPages.length;
  const date = new Date().toLocaleDateString(docRtl ? 'ar-EG-u-nu-latn' : 'en-GB', { year: 'numeric', month: 'long', day: 'numeric' });

  const newCanvas = () => {
    const c = document.createElement('canvas');
    c.width = PAGE_W;
    c.height = PAGE_H;
    const ctx = c.getContext('2d')!;
    ctx.textBaseline = 'top';
    return { c, ctx };
  };
  const startX = (inset = 0) => (docRtl ? PAGE_W - MARGIN_X - inset : MARGIN_X + inset);

  const drawCover = (): HTMLCanvasElement => {
    const { c, ctx } = newCanvas();
    const grad = ctx.createLinearGradient(0, 0, PAGE_W * 0.7, PAGE_H);
    grad.addColorStop(0, '#07332b');
    grad.addColorStop(0.55, '#0d5c4c');
    grad.addColorStop(1, '#12805f');
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, PAGE_W, PAGE_H);
    ctx.strokeStyle = 'rgba(240,199,94,0.35)';
    ctx.lineWidth = 3;
    for (const r of [190, 320, 460]) {
      ctx.beginPath();
      ctx.arc(PAGE_W - 60, 90, r, 0, Math.PI * 2);
      ctx.stroke();
    }
    ctx.fillStyle = 'rgba(240,199,94,0.08)';
    ctx.beginPath();
    ctx.arc(-40, PAGE_H - 120, 360, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = 'rgba(240,199,94,0.28)';
    for (const r of [240, 380]) {
      ctx.beginPath();
      ctx.arc(-40, PAGE_H - 120, r, 0, Math.PI * 2);
      ctx.stroke();
    }
    // Kicker, gold rule, title, subtitle, badge, date — all on the reading-start side.
    ctx.direction = 'ltr';
    ctx.textAlign = docRtl ? 'right' : 'left';
    ctx.fillStyle = GOLD_LIGHT;
    ctx.font = `700 27px ${BODY_FONT}`;
    setLetterSpacing(ctx, 10);
    ctx.fillText('COSMO · QUIZ SPACE', startX(), 168);
    setLetterSpacing(ctx, 0);
    ctx.fillStyle = GOLD_LIGHT;
    ctx.fillRect(docRtl ? PAGE_W - MARGIN_X - 130 : MARGIN_X, 232, 130, 6);
    let size = 88;
    let titleLines: string[] = [];
    for (;;) {
      ctx.font = `800 ${size}px ${HEAD_FONT}`;
      titleLines = wrap(ctx, spec.title, CONTENT_W);
      if (titleLines.length <= 4 || size <= 46) break;
      size -= 6;
    }
    ctx.direction = docRtl ? 'rtl' : 'ltr';
    ctx.textAlign = docRtl ? 'right' : 'left';
    ctx.fillStyle = '#fdf6e3';
    titleLines.slice(0, 4).forEach((t, i) => ctx.fillText(t, startX(), 300 + i * (size + 26)));
    const afterTitle = 300 + Math.min(titleLines.length, 4) * (size + 26) + 26;
    ctx.fillStyle = '#d9efe4';
    ctx.font = `400 37px ${BODY_FONT}`;
    ctx.fillText(docRtl ? 'ملخص من إعداد كوزمو' : 'A summary prepared by Cosmo', startX(), afterTitle);
    const badgeText = h1Count >= 2
      ? (docRtl ? `${h1Count} أقسام` : `${h1Count} sections`)
      : (docRtl ? 'ملخص مذاكرة' : 'Study summary');
    ctx.font = `700 30px ${HEAD_FONT}`;
    const badgeW = ctx.measureText(badgeText).width + 72;
    const badgeY = afterTitle + 84;
    roundedRect(ctx, docRtl ? PAGE_W - MARGIN_X - badgeW : MARGIN_X, badgeY, badgeW, 64, 32);
    ctx.fillStyle = GOLD_LIGHT;
    ctx.fill();
    ctx.fillStyle = '#07332b';
    ctx.textAlign = 'center';
    ctx.fillText(badgeText, docRtl ? PAGE_W - MARGIN_X - badgeW / 2 : MARGIN_X + badgeW / 2, badgeY + 13);
    ctx.fillStyle = GOLD_LIGHT;
    ctx.fillRect(docRtl ? PAGE_W - MARGIN_X - 70 : MARGIN_X, PAGE_H - 262, 70, 5);
    ctx.direction = docRtl ? 'rtl' : 'ltr';
    ctx.textAlign = docRtl ? 'right' : 'left';
    ctx.fillStyle = '#bfe3d2';
    ctx.font = `400 29px ${BODY_FONT}`;
    ctx.fillText(date, startX(), PAGE_H - 228);
    ctx.fillStyle = 'rgba(191,227,210,0.75)';
    ctx.font = `400 25px ${BODY_FONT}`;
    ctx.fillText(docRtl ? 'كوزمو · Quiz Space' : 'Cosmo · Quiz Space', startX(), PAGE_H - 178);
    return c;
  };

  const drawFooter = (ctx: CanvasRenderingContext2D, pageNum: number) => {
    ctx.strokeStyle = '#d7e4dd';
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(MARGIN_X, PAGE_H - 112);
    ctx.lineTo(PAGE_W - MARGIN_X, PAGE_H - 112);
    ctx.stroke();
    ctx.direction = 'ltr';
    ctx.textAlign = 'left';
    ctx.fillStyle = '#7a8a86';
    ctx.font = `400 23px ${BODY_FONT}`;
    ctx.fillText(`${pageNum} / ${totalPages}`, MARGIN_X, PAGE_H - 92);
    // Document title centred, trimmed so it never collides with the page number.
    ctx.font = `400 23px ${BODY_FONT}`;
    let title = spec.title;
    const maxW = CONTENT_W - 320;
    while (title.length > 4 && ctx.measureText(title).width > maxW) title = title.slice(0, -2);
    if (title !== spec.title) title = `${title.trim()}…`;
    ctx.direction = docRtl ? 'rtl' : 'ltr';
    ctx.textAlign = 'center';
    ctx.fillText(title, PAGE_W / 2, PAGE_H - 92);
  };

  const drawPageShell = (pageNum: number) => {
    const { c, ctx } = newCanvas();
    ctx.fillStyle = '#ffffff';
    ctx.fillRect(0, 0, PAGE_W, PAGE_H);
    const strip = ctx.createLinearGradient(0, 0, PAGE_W, 0);
    strip.addColorStop(0, '#0d5c4c');
    strip.addColorStop(0.7, '#12805f');
    strip.addColorStop(1, GOLD_LIGHT);
    ctx.fillStyle = strip;
    ctx.fillRect(0, 0, PAGE_W, 12);
    drawFooter(ctx, pageNum);
    return { c, ctx };
  };

  const canvases: HTMLCanvasElement[] = [drawCover()];

  for (let p = 0; p < tocPages; p++) {
    const { c, ctx } = drawPageShell(2 + p);
    ctx.direction = docRtl ? 'rtl' : 'ltr';
    ctx.textAlign = docRtl ? 'right' : 'left';
    ctx.fillStyle = '#0d4f43';
    ctx.font = `800 50px ${HEAD_FONT}`;
    ctx.fillText(docRtl ? 'المحتويات' : 'Contents', startX(), TOP);
    ctx.fillStyle = GOLD_LIGHT;
    ctx.fillRect(docRtl ? PAGE_W - MARGIN_X - CONTENT_W : MARGIN_X, TOP + 82, CONTENT_W, 5);
    ctx.fillStyle = '#12805f';
    ctx.fillRect(docRtl ? PAGE_W - MARGIN_X - 220 : MARGIN_X, TOP + 82, 220, 5);
    let y = TOP + 128;
    const slice = tocEntries.slice(p * tocPerPage, (p + 1) * tocPerPage);
    slice.forEach((entry, i) => {
      const idx = p * tocPerPage + i;
      const color = SECTION_COLORS[idx % SECTION_COLORS.length];
      roundedRect(ctx, MARGIN_X, y, CONTENT_W, 88, 16);
      ctx.fillStyle = '#f4f8f5';
      ctx.fill();
      const chipW = 68;
      const chipX = docRtl ? PAGE_W - MARGIN_X - 22 - chipW : MARGIN_X + 22;
      roundedRect(ctx, chipX, y + 20, chipW, 48, 12);
      ctx.fillStyle = color;
      ctx.fill();
      ctx.direction = 'ltr';
      ctx.textAlign = 'center';
      ctx.fillStyle = '#ffffff';
      ctx.font = `800 26px ${HEAD_FONT}`;
      ctx.fillText(String(idx + 1).padStart(2, '0'), chipX + chipW / 2, y + 29);
      // Entry title beside the chip, trimmed to one line; page number on the opposite side.
      const entryRtl = rtlOf(entry);
      ctx.font = `700 31px ${HEAD_FONT}`;
      let text = entry;
      const maxW = CONTENT_W - chipW - 190;
      while (text.length > 4 && ctx.measureText(text).width > maxW) text = text.slice(0, -2);
      if (text !== entry) text = `${text.trim()}…`;
      ctx.direction = entryRtl ? 'rtl' : 'ltr';
      ctx.textAlign = entryRtl ? 'right' : 'left';
      ctx.fillStyle = INK;
      ctx.fillText(text, entryRtl ? PAGE_W - MARGIN_X - 118 : MARGIN_X + 118, y + 26);
      const contentIdx = tagPage.get(idx);
      if (contentIdx !== undefined) {
        ctx.direction = 'ltr';
        ctx.textAlign = docRtl ? 'left' : 'right';
        ctx.fillStyle = MUTED;
        ctx.font = `700 27px ${BODY_FONT}`;
        ctx.fillText(String(1 + tocPages + contentIdx + 1), docRtl ? MARGIN_X + 30 : PAGE_W - MARGIN_X - 30, y + 28);
      }
      y += 102;
    });
    canvases.push(c);
  }

  contentPages.forEach((page, i) => {
    const { c, ctx } = drawPageShell(1 + tocPages + i + 1);
    for (const { flow, y } of page) flow.draw(ctx, y);
    canvases.push(c);
  });

  return canvases;
}

export interface PdfReview { ok: boolean; pages: number; ink: number[]; problem?: string }

/** Thrown when a drawn page came out with nothing on it. Carries the page numbers so the model can be told which one. */
export class PdfReviewError extends Error {
  constructor(public emptyPages: number[], public totalPages: number) {
    super(`PDF review failed: page ${emptyPages.join(', ')} has no drawn content`);
    this.name = 'PdfReviewError';
  }
}

/**
 * One repair attempt for a file that failed its own review. The build runs again from a rebuilt spec; the caller owns
 * the rebuild (a worker round trip naming the empty page). Returns the problem text when it still fails, so the user
 * gets an honest warning instead of a broken file.
 */
export async function buildWithRepair<T>(
  build: (spec: CosmoFileSpec) => Promise<T>,
  spec: CosmoFileSpec,
  repair: (problem: string) => Promise<CosmoFileSpec | null>,
): Promise<{ value: T; spec: CosmoFileSpec; repaired: boolean }> {
  try {
    return { value: await build(spec), spec, repaired: false };
  } catch (error) {
    if (!(error instanceof PdfReviewError)) throw error;
    const problem = `الصفحة ${error.emptyPages.join(' و ')} من ${error.totalPages} طلعت فاضية من غير أي محتوى`;
    const next = await repair(problem);
    if (!next) throw error;
    try {
      return { value: await build(next), spec: next, repaired: true };
    } catch (again) {
      throw again instanceof PdfReviewError ? again : error;
    }
  }
}
const MIN_INK_PIXELS = 400;

/**
 * Self-review of a drawn PDF. The pages are canvases, so there is no text layer to read: count pixels instead.
 * Page 1 is the dark cover, where "dark pixels" alone would pass even with no title drawn, so the cover must show
 * both its dark ground and light title pixels — a blank white page has no dark, a bare gradient has no light text,
 * and either failure drops the count under the threshold. Every later page is counted in the content band only
 * (the top strip and the footer are outside it), so a truly blank content page still fails.
 */
export function reviewPdfPages(canvases: HTMLCanvasElement[], expectedPages = canvases.length): PdfReview {
  const ink = canvases.map((c, i) => {
    const ctx = c.getContext('2d');
    if (!ctx) return 0;
    if (i === 0) {
      const { data } = ctx.getImageData(0, 0, c.width, c.height);
      let dark = 0;
      let light = 0;
      for (let k = 0; k < data.length; k += 4) {
        const sum = data[k] + data[k + 1] + data[k + 2];
        if (sum < 480) dark++;
        else if (sum > 600) light++;
      }
      return Math.min(dark, light);
    }
    const y0 = 40;
    const y1 = PAGE_H - 140;
    const { data } = ctx.getImageData(0, y0, c.width, Math.max(1, y1 - y0));
    let n = 0;
    for (let k = 0; k < data.length; k += 4) if (data[k] + data[k + 1] + data[k + 2] < 480) n++;
    return n;
  });
  if (!canvases.length) return { ok: false, pages: 0, ink, problem: 'no pages were drawn' };
  if (canvases.length !== expectedPages) return { ok: false, pages: canvases.length, ink, problem: `expected ${expectedPages} pages but drew ${canvases.length}` };
  const blank = ink.map((n, i) => (n < MIN_INK_PIXELS ? i + 1 : 0)).filter(Boolean);
  if (blank.length) return { ok: false, pages: canvases.length, ink, problem: `page ${blank.join(', ')} has no drawn content` };
  return { ok: true, pages: canvases.length, ink };
}

export async function buildPdfBlob(spec: CosmoFileSpec): Promise<Blob> {
  const { jsPDF } = await import('jspdf');
  let pages = await renderPdfPages(spec);
  let review = reviewPdfPages(pages);
  // A blank page is usually a font that had not loaded yet: draw once more before giving up.
  if (!review.ok) { pages = await renderPdfPages(spec); review = reviewPdfPages(pages); }
  if (!review.ok) {
    const empty = review.ink.map((n, i) => (n < MIN_INK_PIXELS ? i + 1 : 0)).filter(Boolean);
    throw new PdfReviewError(empty.length ? empty : [1], pages.length);
  }
  const pdf = new jsPDF({ orientation: 'portrait', unit: 'mm', format: 'a4' });
  pdf.setProperties({ title: spec.title, creator: 'Cosmo · Quiz Space' });
  pages.forEach((c, i) => {
    if (i > 0) pdf.addPage('a4', 'portrait');
    pdf.addImage(c.toDataURL('image/jpeg', 0.92), 'JPEG', 0, 0, 210, 297);
  });
  if (pdf.getNumberOfPages() !== pages.length) throw new PdfReviewError([pdf.getNumberOfPages() + 1], pages.length);
  return pdf.output('blob');
}

export async function buildCosmoBlob(spec: CosmoFileSpec): Promise<Blob> {
  // A converted Word or Excel file is drawn as real text, not as a picture of a page: the words have to stay
  // selectable and searchable, which is what a person means by a copy of their text.
  if (spec.format === 'pdf' && spec.textPdf) {
    const { buildOfficeTextPdf } = await import('./cosmoOfficePdf');
    return buildOfficeTextPdf({ title: spec.title, content: spec.content });
  }
  // A chart is drawn as vectors with the Arabic font, not as a screenshot of a page: same format, different drawing.
  if (spec.chart) {
    const { buildChartPdf } = await import('./cosmoChart');
    return buildChartPdf(spec.chart, spec.title);
  }
  if (spec.format === 'pdf') return buildPdfBlob(spec);
  const mime = spec.format === 'csv' ? 'text/csv' : spec.format === 'md' ? 'text/markdown' : 'text/plain';
  const body = spec.format === 'md' ? spec.content : spec.content.replace(/\r?\n/g, '\r\n');
  // The BOM makes Windows Notepad and Excel read the Arabic as UTF-8.
  return new Blob(['\uFEFF', body], { type: `${mime};charset=utf-8` });
}

export async function downloadCosmoFile(spec: CosmoFileSpec): Promise<void> {
  saveBlob(await buildCosmoBlob(spec), safeFileName(spec.title, spec.format));
}

export const isLinkLive = (link?: CosmoFileLink | null) => Boolean(link && Date.parse(link.expiresAt) > Date.now() + 5_000);

/** Builds the file and stores it for an hour through the worker. Throws when storage is unavailable. */
export async function uploadCosmoFile(spec: CosmoFileSpec): Promise<CosmoFileLink> {
  return uploadBlob(await buildCosmoBlob(spec), spec.format, spec.textPdf === true);
}

/** Builds with one repair attempt, then stores the file for an hour. Throws PdfReviewError when it is still broken. */
export async function uploadCosmoFileWithRepair(
  spec: CosmoFileSpec,
  repair: (problem: string) => Promise<CosmoFileSpec | null>,
): Promise<{ link: CosmoFileLink; spec: CosmoFileSpec; repaired: boolean }> {
  const built = await buildWithRepair(buildCosmoBlob, spec, repair);
  return { link: await uploadBlob(built.value, built.spec.format, built.spec.textPdf === true), spec: built.spec, repaired: built.repaired };
}

async function uploadBlob(blob: Blob, format: string, textPdf = false): Promise<CosmoFileLink> {
  const [{ fetchWithAuth }, { getApiUrl }] = await Promise.all([import('./authFetch'), import('./origin')]);
  // text=1 asks the worker to rewrite the ToUnicode map, so a copied sentence comes out as letters.
  const res = await fetchWithAuth(getApiUrl(`/api/ai/cosmo-file?format=${format}${textPdf ? '&text=1' : ''}`), { method: 'POST', headers: { 'Content-Type': 'application/octet-stream' }, body: blob });
  if (!res.ok) throw new Error(`upload failed (${res.status})`);
  const data = await res.json() as Partial<CosmoFileLink>;
  if (!data.url || !data.path || !data.expiresAt) throw new Error('bad upload response');
  return { url: data.url, path: data.path, expiresAt: data.expiresAt };
}

/** Downloads the stored copy. Returns false when the link is dead (expired or already deleted). */
export async function downloadFromLink(spec: { title: string; format: string; link?: CosmoFileLink }): Promise<boolean> {
  if (!isLinkLive(spec.link)) return false;
  return downloadUrlAsFile((spec.link as CosmoFileLink).url, safeFileName(spec.title, spec.format));
}

/**
 * Downloads a stored file without ever navigating to its signed URL: the bytes are fetched and saved
 * through a blob object URL with a real filename, so a phone saves the file instead of opening the
 * raw Supabase link in the address bar. Returns false when the fetch fails (dead link).
 */
export async function downloadUrlAsFile(url: string, filename: string): Promise<boolean> {
  try {
    const res = await fetch(url);
    if (!res.ok) return false;
    saveBlob(await res.blob(), filename);
    return true;
  } catch {
    return false;
  }
}

/** Opens a stored file in a new tab through a blob URL, never the signed URL itself. */
export async function openUrlAsBlob(url: string): Promise<boolean> {
  const win = window.open('', '_blank');
  try {
    const res = await fetch(url);
    if (!res.ok) { win?.close(); return false; }
    const objectUrl = URL.createObjectURL(await res.blob());
    if (win) {
      win.location.href = objectUrl;
      window.setTimeout(() => URL.revokeObjectURL(objectUrl), 60_000);
    } else {
      // Popup blocked: fall back to saving the file rather than exposing the signed link.
      const a = document.createElement('a');
      a.href = objectUrl;
      a.download = '';
      document.body.appendChild(a);
      a.click();
      a.remove();
      window.setTimeout(() => URL.revokeObjectURL(objectUrl), 4000);
    }
    return true;
  } catch {
    win?.close();
    return false;
  }
}

/** Extension of a stored file URL/path, for naming the downloaded original. */
export function fileExtension(urlOrPath: string, fallback = 'bin'): string {
  try {
    const path = new URL(urlOrPath, 'https://quiz-space.live').pathname;
    const ext = path.split('.').pop()?.toLowerCase() || '';
    return /^[a-z0-9]{2,5}$/.test(ext) ? ext : fallback;
  } catch {
    return fallback;
  }
}

/**
 * A compressed preview of a generated image for the chat: at most 800px wide, WebP (JPEG where WebP
 * encoding is missing). The original stays stored untouched and is what the download button delivers.
 * Returns null when the original is already small or cannot be decoded here.
 */
export async function makeImagePreview(original: Blob): Promise<Blob | null> {
  if (original.size < 150_000) return null;
  try {
    const bitmap = await createImageBitmap(original);
    const scale = Math.min(1, 800 / bitmap.width);
    const width = Math.max(1, Math.round(bitmap.width * scale));
    const height = Math.max(1, Math.round(bitmap.height * scale));
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext('2d');
    if (!ctx) return null;
    ctx.drawImage(bitmap, 0, 0, width, height);
    bitmap.close?.();
    const webp = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, 'image/webp', 0.72));
    const preview = webp && webp.type === 'image/webp'
      ? webp
      : await new Promise<Blob | null>(resolve => canvas.toBlob(resolve, 'image/jpeg', 0.75));
    return preview && preview.size < original.size ? preview : null;
  } catch {
    return null;
  }
}

/** Stores a chat image preview beside the original (same 3-day window, no file quota). */
export async function uploadCosmoPreview(blob: Blob): Promise<CosmoFileLink | null> {
  try {
    const format = blob.type.includes('webp') ? 'webp' : 'jpg';
    const [{ fetchWithAuth }, { getApiUrl }] = await Promise.all([import('./authFetch'), import('./origin')]);
    const res = await fetchWithAuth(getApiUrl(`/api/ai/cosmo-file?format=${format}&preview=1`), {
      method: 'POST', headers: { 'Content-Type': 'application/octet-stream' }, body: blob,
    });
    if (!res.ok) return null;
    const data = await res.json() as Partial<CosmoFileLink>;
    return data.url && data.path && data.expiresAt ? { url: data.url, path: data.path, expiresAt: data.expiresAt } : null;
  } catch {
    return null;
  }
}
