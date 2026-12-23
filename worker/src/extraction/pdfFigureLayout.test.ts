import { describe, expect, it } from 'vitest';
import { ownedFigures, sequenceStarts } from './pdfFigureLayout';

describe('ownedFigures (shared worker/browser layout)', () => {
  it('gives each figure to the question whose block it falls in, largest wins', () => {
    const starts = sequenceStarts([
      { page: 1, y: 780, paperNumber: 1 },
      { page: 1, y: 700, paperNumber: 2 },
      { page: 1, y: 430, paperNumber: 3 },
      { page: 2, y: 780, paperNumber: 4 },
    ]);
    const figures = ownedFigures(starts, [
      // Inside Q2's block, the apparatus figure.
      { page: 1, rect: { name: 'a', x: 150, y: 520, width: 300, height: 150 } },
      // A smaller image also inside Q2 loses to the largest.
      { page: 1, rect: { name: 'b', x: 60, y: 460, width: 100, height: 60 } },
      // On page 2 below Q4's stem.
      { page: 2, rect: { name: 'c', x: 100, y: 500, width: 200, height: 120 } },
      // Above every stem: nobody's figure.
      { page: 1, rect: { name: 'd', x: 60, y: 800, width: 200, height: 30 } },
    ]);
    expect(figures.map(figure => [figure.paperNumber, figure.rect.name])).toEqual([[2, 'a'], [4, 'c']]);
  });
});
