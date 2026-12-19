import type { GridCell } from './secretWordGrid';

/**
 * How a drag across the board becomes a selection.
 *
 * The game the owner pointed at does not ask for a perfect line. A finger pulled
 * across a row never travels exactly along that row, so the board reads the
 * direction the drag leans in and walks that line from the cell the drag started
 * on: a drag that leans mostly down walks the column, one that leans mostly
 * sideways walks the row, and anything in between walks the diagonal. The result
 * is the same path the reference file builds, and it is what makes a word catch
 * on a phone.
 */

export interface Point {
  x: number;
  y: number;
}

/** A line drawn on the board: two end points and a stroke width. */
export interface RibbonStroke {
  x1: number;
  y1: number;
  x2: number;
  y2: number;
  width: number;
}

/** How far off a line a drag may lean before it is read as the other axis. */
const LEAN = 2;

/**
 * The cells a drag covers, snapped to the nearest straight line.
 *
 * `size` is the board's cells per side; a step that would leave the board is
 * dropped rather than clamped, so a drag past the edge stops at the edge.
 */
export function dragPath(from: GridCell, to: GridCell, size: number): GridCell[] {
  const rowSpan = to.row - from.row;
  const colSpan = to.col - from.col;
  if (rowSpan === 0 && colSpan === 0) return [from];

  const rows = Math.abs(rowSpan);
  const cols = Math.abs(colSpan);
  let stepRow = 0;
  let stepCol = 0;
  let steps = 0;

  if (rows > cols * LEAN) {
    stepRow = Math.sign(rowSpan);
    steps = rows;
  } else if (cols > rows * LEAN) {
    stepCol = Math.sign(colSpan);
    steps = cols;
  } else {
    stepRow = Math.sign(rowSpan);
    stepCol = Math.sign(colSpan);
    steps = Math.max(rows, cols);
  }

  const path: GridCell[] = [];
  for (let index = 0; index <= steps; index += 1) {
    const row = from.row + stepRow * index;
    const col = from.col + stepCol * index;
    if (row >= 0 && row < size && col >= 0 && col < size) path.push({ row, col });
  }
  return path;
}

/**
 * Where a board cell sits in the password's pool of letters, or null when a word
 * uses that cell. Only the letters no word took can spell the password, so only
 * those cells answer a tap in the second phase.
 */
export function poolIndexAtCell(leftovers: GridCell[], cell: GridCell): number | null {
  const index = leftovers.findIndex((entry) => entry.row === cell.row && entry.col === cell.col);
  return index >= 0 ? index : null;
}

/**
 * The highlighter stroke a found word gets: one line between the centres of its
 * two end cells, as wide as the letters are tall, with round ends so it reads as
 * a marker stroke rather than a rectangle. `cellSize` is one cell's width in
 * pixels; the floor keeps the stroke visible on a small board.
 */
export function ribbonLine(from: Point, to: Point, cellSize: number): RibbonStroke {
  return {
    x1: from.x,
    y1: from.y,
    x2: to.x,
    y2: to.y,
    width: Math.max(18, cellSize * 0.68),
  };
}
