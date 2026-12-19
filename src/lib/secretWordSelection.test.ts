import { describe, expect, it } from 'vitest';
import { dragPath, poolIndexAtCell, ribbonLine } from './secretWordSelection';

const at = (row: number, col: number) => ({ row, col });

describe('a drag across the board', () => {
  it('starts as one cell', () => {
    expect(dragPath(at(2, 3), at(2, 3), 6)).toEqual([at(2, 3)]);
  });

  it('walks the row when the drag leans sideways', () => {
    // Three columns across and one row down: a finger pulled along a row.
    expect(dragPath(at(1, 1), at(2, 4), 6)).toEqual([at(1, 1), at(1, 2), at(1, 3), at(1, 4)]);
    expect(dragPath(at(1, 4), at(2, 1), 6)).toEqual([at(1, 4), at(1, 3), at(1, 2), at(1, 1)]);
  });

  it('walks the column when the drag leans down', () => {
    expect(dragPath(at(0, 2), at(3, 3), 6)).toEqual([at(0, 2), at(1, 2), at(2, 2), at(3, 2)]);
    expect(dragPath(at(4, 2), at(0, 1), 6)).toEqual([at(4, 2), at(3, 2), at(2, 2), at(1, 2), at(0, 2)]);
  });

  it('walks the diagonal when the drag is square enough', () => {
    expect(dragPath(at(0, 0), at(2, 2), 6)).toEqual([at(0, 0), at(1, 1), at(2, 2)]);
    expect(dragPath(at(3, 3), at(1, 2), 6)).toEqual([at(3, 3), at(2, 2), at(1, 1)]);
    // Two across and one down is inside the lean, so it still reads as a diagonal.
    expect(dragPath(at(0, 0), at(1, 2), 6)).toEqual([at(0, 0), at(1, 1), at(2, 2)]);
  });

  it('keeps the row a word sits on when the finger drifts off it', () => {
    // The case that used to drop the selection: a horizontal word dragged with a
    // thumb that slipped a row. The path must stay on the word's own row.
    const path = dragPath(at(3, 5), at(4, 2), 6);
    expect(path.map((cell) => cell.row)).toEqual([3, 3, 3, 3]);
    expect(path.map((cell) => cell.col)).toEqual([5, 4, 3, 2]);
  });

  it('stops at the edge instead of leaving the board', () => {
    const path = dragPath(at(5, 5), at(8, 8), 6);
    expect(path).toEqual([at(5, 5)]);
    const row = dragPath(at(2, 5), at(2, 9), 6);
    expect(row.map((cell) => cell.col)).toEqual([5]);
  });

  it('never repeats a cell', () => {
    const path = dragPath(at(1, 1), at(1, 5), 6);
    expect(new Set(path.map((cell) => `${cell.row},${cell.col}`)).size).toBe(path.length);
  });
});

describe('tapping a leftover letter', () => {
  const leftovers = [at(0, 0), at(0, 2), at(4, 1)];

  it('finds the letter a leftover cell holds', () => {
    expect(poolIndexAtCell(leftovers, at(0, 2))).toBe(1);
    expect(poolIndexAtCell(leftovers, at(4, 1))).toBe(2);
  });

  it('answers nothing for a cell a word uses', () => {
    expect(poolIndexAtCell(leftovers, at(2, 3))).toBeNull();
  });
});

describe('the highlighter stroke on a found word', () => {
  it('runs between the two end cells, as wide as a letter is tall', () => {
    const line = ribbonLine({ x: 10, y: 10 }, { x: 130, y: 10 }, 40);
    expect({ x1: line.x1, y1: line.y1, x2: line.x2, y2: line.y2 }).toEqual({ x1: 10, y1: 10, x2: 130, y2: 10 });
    expect(line.width).toBeCloseTo(27.2, 5);
  });

  it('keeps a visible width on a small board', () => {
    expect(ribbonLine({ x: 0, y: 0 }, { x: 0, y: 20 }, 20).width).toBe(18);
  });
});
