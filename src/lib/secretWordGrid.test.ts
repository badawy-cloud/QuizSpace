import { describe, expect, it } from 'vitest';
import {
  DECOY_COUNT,
  buildSecretWordLevel,
  canSpell,
  cellsText,
  lineCells,
  matchSelection,
  scoreSecretWordLevel,
  starsForLevel,
} from './secretWordGrid';

const DATES = ['2026-12-11', '2026-12-12', '2026-12-13'];
const LEVELS = 10;
// Each property builds 30 boards. Shared CI workers can take longer than the default 5s,
// even though the results are deterministic. Keep a finite budget for the four exhaustive cases.
const EXHAUSTIVE_CHECK_TIMEOUT_MS = 30_000;

describe('the secret word grid', () => {
  it('lays every word it asks for, with no cell shared between two words', () => {
    for (const date of DATES) {
      for (let level = 0; level < LEVELS; level += 1) {
        const board = buildSecretWordLevel(date, level);
        expect(board.words.length).toBeGreaterThanOrEqual(4);

        const seen = new Set<string>();
        for (const placed of board.words) {
          // The grid reads back the word it was placed as.
          expect(cellsText(placed.cells, board.grid)).toBe(placed.word);
          for (const cell of placed.cells) {
            const key = `${cell.row}-${cell.col}`;
            // Each letter belongs to one word only.
            expect(seen.has(key)).toBe(false);
            seen.add(key);
          }
        }
      }
    }
  }, EXHAUSTIVE_CHECK_TIMEOUT_MS);

  it('asks for a word only once and never asks for the secret as one of the words', () => {
    for (const date of DATES) {
      for (let level = 0; level < LEVELS; level += 1) {
        const board = buildSecretWordLevel(date, level);
        const words = board.words.map((placed) => placed.word);
        expect(new Set(words).size).toBe(words.length);
        expect(words).not.toContain(board.secret);
      }
    }
  }, EXHAUSTIVE_CHECK_TIMEOUT_MS);

  it('sizes the board to its contents: words plus leftovers fill it exactly', () => {
    for (const date of DATES) {
      for (let level = 0; level < LEVELS; level += 1) {
        const board = buildSecretWordLevel(date, level);
        const wordCells = board.words.reduce((total, placed) => total + placed.cells.length, 0);
        // No padding anywhere: what the words do not take is exactly what is left over.
        expect(wordCells + board.leftovers.length).toBe(board.size * board.size);
        // And the leftovers are the answer's own letters plus the decoys.
        expect(board.leftovers.length).toBe(board.secret.length + DECOY_COUNT);
        // Every cell carries a letter.
        expect(board.grid.length).toBe(board.size);
        for (const row of board.grid) {
          expect(row.length).toBe(board.size);
          for (const letter of row) expect(letter.length).toBe(1);
        }
      }
    }
  }, EXHAUSTIVE_CHECK_TIMEOUT_MS);

  it('leaves cells that no word uses, and the pool is exactly those cells', () => {
    for (const date of DATES) {
      for (let level = 0; level < LEVELS; level += 1) {
        const board = buildSecretWordLevel(date, level);
        const inWord = new Set(board.words.flatMap((placed) => placed.cells.map((c) => `${c.row}-${c.col}`)));

        // Every leftover cell is one no word runs through.
        for (const cell of board.leftovers) {
          expect(inWord.has(`${cell.row}-${cell.col}`)).toBe(false);
        }
        // And every cell no word runs through is a leftover.
        const onBoard: string[] = [];
        for (let row = 0; row < board.size; row += 1) {
          for (let col = 0; col < board.size; col += 1) {
            if (!inWord.has(`${row}-${col}`)) onBoard.push(`${row}-${col}`);
          }
        }
        expect(board.leftovers.map((c) => `${c.row}-${c.col}`).sort()).toEqual(onBoard.sort());

        // The pool is those cells' letters, in the order they sit on the board.
        expect(board.pool).toEqual(board.leftovers.map((cell) => board.grid[cell.row][cell.col]));
        // And it can always spell the answer, repeats included.
        expect(canSpell(board.pool, board.secret)).toBe(true);
      }
    }
  }, EXHAUSTIVE_CHECK_TIMEOUT_MS);

  it('builds the same board on every device', () => {
    const first = buildSecretWordLevel(DATES[0], 2);
    const second = buildSecretWordLevel(DATES[0], 2);
    expect(second.grid).toEqual(first.grid);
    expect(second.secret).toBe(first.secret);
    expect(second.size).toBe(first.size);
    expect(second.words.map((w) => w.word)).toEqual(first.words.map((w) => w.word));
    expect(second.pool).toEqual(first.pool);
  });

  it('reads a drag as a straight line in any of the eight directions', () => {
    expect(lineCells({ row: 1, col: 1 }, { row: 1, col: 3 })).toHaveLength(3);
    expect(lineCells({ row: 1, col: 3 }, { row: 3, col: 1 })).toHaveLength(3);
    expect(lineCells({ row: 0, col: 0 }, { row: 0, col: 0 })).toHaveLength(1);
    // A bend is not a word.
    expect(lineCells({ row: 0, col: 0 }, { row: 2, col: 1 })).toBeNull();
  });

  it('takes a word the player drags in either reading direction', () => {
    const board = buildSecretWordLevel(DATES[0], 0);
    const placed = board.words[0];
    const forward = matchSelection(placed.cells, board.grid, board.words, []);
    expect(forward?.word).toBe(placed.word);
    const backward = matchSelection([...placed.cells].reverse(), board.grid, board.words, []);
    expect(backward?.word).toBe(placed.word);
    // A word already found is not counted twice.
    expect(matchSelection(placed.cells, board.grid, board.words, [placed.word])).toBeNull();
  });

  it('pays for the words and the secret, and takes the hints off', () => {
    expect(scoreSecretWordLevel({ wordsFound: 6, secretSolved: true, hintsUsed: 0 })).toBe(6 * 25 + 150);
    expect(scoreSecretWordLevel({ wordsFound: 6, secretSolved: true, hintsUsed: 2 })).toBe(6 * 25 + 150 - 40);
    expect(scoreSecretWordLevel({ wordsFound: 4, secretSolved: false, hintsUsed: 0 })).toBe(100);
  });

  it('gives three stars clean, two with one hint, one with more', () => {
    expect(starsForLevel({ secretSolved: true, hintsUsed: 0 })).toBe(3);
    expect(starsForLevel({ secretSolved: true, hintsUsed: 1 })).toBe(2);
    expect(starsForLevel({ secretSolved: true, hintsUsed: 3 })).toBe(1);
    expect(starsForLevel({ secretSolved: false, hintsUsed: 0 })).toBe(0);
  });
});
