import type { WhiteboardNode } from './lessonSchema';
import { boardLineStep, measureTextInk } from './textMetrics';

/**
 * Geometry for a table drawn on the board. The table is a board node, not a picture: its rules are
 * strokes drawn with the same pen as everything else, and its cells are board text, so it writes in
 * with the lesson and stays crisp at any size.
 *
 * Columns are in reading order: column 0 is the first column of the content, which in an Arabic
 * lesson is the rightmost one on the board.
 */
export const TABLE_CELL_PAD = 20;
export const TABLE_MIN_COL = 96;

export interface TableGeometry {
  fontSize: number;
  /** Width of each column in reading order. */
  colWidths: number[];
  /** Height of each row, header included. */
  rowHeights: number[];
  width: number;
  height: number;
}

/** Cell type is smaller than body type: a table is scanned, not read, and the header still has to lead it. */
export function tableFontSize(bodySize: number): number {
  return Math.max(24, Math.min(30, Math.round(bodySize * 0.8)));
}

const columnWidths = (rows: string[][], fontSize: number, rtl: boolean): number[] => {
  const cols = Math.max(...rows.map(r => r.length));
  const widths: number[] = [];
  for (let c = 0; c < cols; c += 1) {
    const widest = Math.max(...rows.map(r => measureTextInk(r[c] ?? '', fontSize, rtl).width), 0);
    widths.push(Math.max(TABLE_MIN_COL, Math.ceil(widest) + TABLE_CELL_PAD * 2));
  }
  return widths;
};

/**
 * Size a table to its own content, then shrink it to the width it is given. A table never spills
 * outside the space the layout handed it: the type comes down until the columns fit.
 */
export function tableGeometry(rows: string[][], fontSize: number, maxWidth: number, rtl = false): TableGeometry {
  const usable = rows.filter(r => r.some(c => c.trim() !== ''));
  if (!usable.length) return { fontSize, colWidths: [], rowHeights: [], width: 0, height: 0 };
  let size = fontSize;
  let widths = columnWidths(usable, size, rtl);
  while (size > 20 && widths.reduce((a, b) => a + b, 0) > maxWidth) {
    size -= 1;
    widths = columnWidths(usable, size, rtl);
  }
  const total = widths.reduce((a, b) => a + b, 0);
  if (total > maxWidth && total > 0) {
    // Narrow board: give every column its share of the width instead of letting the table overflow.
    const scale = maxWidth / total;
    widths = widths.map(w => Math.floor(w * scale));
    widths[widths.length - 1] += maxWidth - widths.reduce((a, b) => a + b, 0);
  } else if (maxWidth - total > 40) {
    // A table sized only to its own words covered a fifth of the board and left the rest blank. When
    // the caller gives it more room than the words need, the columns share that room.
    const surplus = maxWidth - total;
    const each = Math.floor(surplus / widths.length);
    widths = widths.map((w, i) => w + each + (i === widths.length - 1 ? surplus - each * widths.length : 0));
  }
  const rowHeight = Math.round(boardLineStep(size) + TABLE_CELL_PAD);
  const rowHeights = usable.map(() => rowHeight);
  return {
    fontSize: size,
    colWidths: widths,
    rowHeights,
    width: widths.reduce((a, b) => a + b, 0),
    height: rowHeights.reduce((a, b) => a + b, 0),
  };
}

export interface TableCellBox {
  row: number;
  col: number;
  text: string;
  /** Cell rectangle on the board. */
  x: number;
  y: number;
  w: number;
  h: number;
  /** Where the cell's text is anchored, and how it is aligned. */
  anchorX: number;
  baseline: number;
  align: 'start' | 'center';
  header: boolean;
}

/** Left edge of each column on the board: reading order runs right to left in Arabic. */
export function columnEdges(node: WhiteboardNode, geom: TableGeometry, rtl: boolean): number[] {
  const edges: number[] = [];
  let cursor = rtl ? node.x + geom.width : node.x;
  for (const w of geom.colWidths) {
    edges.push(rtl ? cursor - w : cursor);
    cursor = rtl ? cursor - w : cursor + w;
  }
  return edges;
}

export function rowEdges(node: WhiteboardNode, geom: TableGeometry): number[] {
  const edges: number[] = [];
  let cursor = node.y;
  for (const h of geom.rowHeights) { edges.push(cursor); cursor += h; }
  return edges;
}

export function tableGeometryOf(node: WhiteboardNode, rtl = false): TableGeometry {
  const rows = (node.rows ?? []).filter(r => r.some(c => c.trim() !== ''));
  const size = node.fontSize ?? 30;
  const base = tableGeometry(rows, size, Math.max(node.w ?? 900, TABLE_MIN_COL * 2), rtl);
  // The layout gives the table a height; spare height is shared over the rows so the table reads as a
  // board object rather than a strip. The rule lives here so the player and the layout agree.
  const spare = Math.max(0, (node.h ?? base.height) - base.height);
  if (spare <= 0 || !base.rowHeights.length) return base;
  const extra = Math.min(46, Math.floor(spare / base.rowHeights.length));
  const rowHeights = base.rowHeights.map(h => h + extra);
  return { ...base, rowHeights, height: rowHeights.reduce((a, b) => a + b, 0) };
}

export function tableCells(node: WhiteboardNode, geom: TableGeometry, rtl: boolean): TableCellBox[] {
  const rows = (node.rows ?? []).filter(r => r.some(c => c.trim() !== ''));
  const colX = columnEdges(node, geom, rtl);
  const rowY = rowEdges(node, geom);
  const out: TableCellBox[] = [];
  rows.forEach((row, r) => {
    row.forEach((text, c) => {
      const w = geom.colWidths[c] ?? 0;
      const h = geom.rowHeights[r] ?? 0;
      const x = colX[c] ?? node.x;
      const y = rowY[r] ?? node.y;
      const header = r === 0;
      out.push({
        row: r,
        col: c,
        text,
        x,
        y,
        w,
        h,
        // A header is centred over its column; a cell reads from its own reading edge.
        anchorX: header ? x + w / 2 : (rtl ? x + w - TABLE_CELL_PAD : x + TABLE_CELL_PAD),
        baseline: Math.round(y + h / 2 + geom.fontSize * 0.32),
        align: header ? 'center' : 'start',
        header,
      });
    });
  });
  return out;
}

export interface TableRule { x1: number; y1: number; x2: number; y2: number; header: boolean }

/** The rules of the table: an outer border, a heavier line under the header, then the row and column rules. */
export function tableRules(node: WhiteboardNode, geom: TableGeometry, rtl: boolean): TableRule[] {
  const colX = columnEdges(node, geom, rtl);
  const rowY = rowEdges(node, geom);
  if (!colX.length || !rowY.length) return [];
  const left = rtl ? node.x : node.x;
  const right = left + geom.width;
  const top = node.y;
  const bottom = top + geom.height;
  const rules: TableRule[] = [
    { x1: left, y1: top, x2: right, y2: top, header: true },
    { x1: left, y1: bottom, x2: right, y2: bottom, header: false },
    { x1: left, y1: top, x2: left, y2: bottom, header: false },
    { x1: right, y1: top, x2: right, y2: bottom, header: false },
  ];
  // Every row boundary below the header, and every column boundary inside the border.
  rowY.slice(1).forEach((y, i) => rules.push({ x1: left, y1: y, x2: right, y2: y, header: i === 0 }));
  // In Arabic the reading order runs right to left, so the first edge is already an inner boundary
  // and the last one is the left border, which the outer border already draws.
  const inner = rtl ? colX.slice(0, -1) : colX.slice(1);
  inner.forEach(x => rules.push({ x1: x, y1: top, x2: x, y2: bottom, header: false }));
  return rules;
}
