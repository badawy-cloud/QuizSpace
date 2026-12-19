import { describe, expect, it } from 'vitest';
import { SECRET_WORD_STAGES, SECRET_WORD_STAGE_COUNT, stageById } from './secretWordStages';
import { buildAllStageBoards, buildStageBoard, canSpell } from './secretWordStageEngine';

// The ladder is data, so these hold the data to the rules the game relies on:
// the arithmetic closes on every stage, every word really sits on the board in
// one straight line, no two words share a cell, and the cells no word uses are
// the password's letters and nothing else.

describe('the thirty stages', () => {
  it('runs 1 to 30 with no gaps', () => {
    expect(SECRET_WORD_STAGE_COUNT).toBe(30);
    expect(SECRET_WORD_STAGES.map((stage) => stage.id)).toEqual(
      Array.from({ length: 30 }, (_, index) => index + 1),
    );
    expect(stageById(30)?.title).toBe('التحدي الأخير');
    expect(stageById(31)).toBeUndefined();
  });

  it('closes the arithmetic on every stage: the words leave exactly the password on the board', () => {
    for (const stage of SECRET_WORD_STAGES) {
      const wordCells = stage.words.reduce((total, word) => total + word.length, 0);
      expect(
        { stage: stage.id, cells: wordCells + stage.password.length },
        `stage ${stage.id} (${stage.title})`,
      ).toEqual({ stage: stage.id, cells: stage.size * stage.size });
    }
  });

  it('keeps each stage playable: real words, no repeats, no password hiding in the word list', () => {
    for (const stage of SECRET_WORD_STAGES) {
      expect(new Set(stage.words).size, `stage ${stage.id} repeats a word`).toBe(stage.words.length);
      expect(stage.words).not.toContain(stage.password);
      for (const word of stage.words) {
        expect(word.length, `stage ${stage.id}: "${word}"`).toBeGreaterThanOrEqual(3);
        expect(word.length, `stage ${stage.id}: "${word}"`).toBeLessThanOrEqual(stage.size);
        expect(word.trim()).toBe(word);
      }
      expect(stage.password.length).toBeLessThanOrEqual(stage.size);
      expect(stage.clue.length).toBeGreaterThan(8);
      expect(stage.accent).toMatch(/^#[0-9A-Fa-f]{6}$/);
      expect(['كلاسيك', 'أمثال']).toContain(stage.type);
      expect(['سهل', 'متوسط', 'متقدم', 'تحدي']).toContain(stage.difficulty);
      // The board is square and carries one letter per cell.
      expect(stage.grid).toHaveLength(stage.size);
      for (const row of stage.grid) expect(row).toHaveLength(stage.size);
    }
  });

  it('keeps the words as they were written: no word is a mangled one', () => {
    // Stage 2's حواوشي was reported as a typo; it is the word, and it is on the
    // board. This holds it there.
    expect(stageById(2)?.words).toContain('حواوشي');
    for (const stage of SECRET_WORD_STAGES) {
      for (const word of stage.words) {
        // A cell holds one letter: no spaces, no tatweel, no diacritics.
        expect(word, `stage ${stage.id}: "${word}"`).not.toMatch(/[\s\u0640\u064B-\u0652]/);
      }
    }
  });

  it('gets harder down the ladder, never easier', () => {
    const rank = { سهل: 0, متوسط: 1, متقدم: 2, تحدي: 3 } as const;
    let lastSize = 0;
    let lastRank = 0;
    for (const stage of SECRET_WORD_STAGES) {
      expect(stage.size).toBeGreaterThanOrEqual(lastSize);
      expect(rank[stage.difficulty]).toBeGreaterThanOrEqual(lastRank);
      lastSize = stage.size;
      lastRank = rank[stage.difficulty];
    }
    expect(SECRET_WORD_STAGES[0].size).toBe(6);
    expect(SECRET_WORD_STAGES[SECRET_WORD_STAGE_COUNT - 1].size).toBe(9);
  });
});

describe('every stage lays out', () => {
  const boards = buildAllStageBoards();

  it('builds all thirty', () => {
    expect(boards).toHaveLength(30);
  });

  it('puts each word on one straight line of its own cells', () => {
    for (const board of boards) {
      const used = new Set<string>();
      expect(board.words).toHaveLength(board.stage.words.length);
      for (const placed of board.words) {
        const letters = placed.cells.map((cell) => board.grid[cell.row][cell.col]).join('');
        expect(letters, `stage ${board.stage.id}: ${placed.word}`).toBe(placed.word);
        const steps = placed.cells.slice(1).map((cell, index) => ({
          row: cell.row - placed.cells[index].row,
          col: cell.col - placed.cells[index].col,
        }));
        for (const step of steps) {
          expect(Math.abs(step.row)).toBeLessThanOrEqual(1);
          expect(Math.abs(step.col)).toBeLessThanOrEqual(1);
          expect(step).toEqual(steps[0]);
        }
        for (const cell of placed.cells) {
          const key = `${cell.row},${cell.col}`;
          expect(used.has(key), `stage ${board.stage.id}: cell ${key} used twice`).toBe(false);
          used.add(key);
        }
      }
    }
  });

  it('leaves exactly the password on the board, letter for letter', () => {
    for (const board of boards) {
      const left = board.grid.flat().length - board.words.reduce((total, w) => total + w.word.length, 0);
      expect(left).toBe(board.stage.password.length);
      expect(board.leftovers).toHaveLength(board.stage.password.length);
      expect([...board.pool].sort()).toEqual([...board.stage.password].sort());
      expect(canSpell(board.pool, board.stage.password)).toBe(true);
      const used = new Set(board.words.flatMap((w) => w.cells.map((cell) => `${cell.row},${cell.col}`)));
      for (const cell of board.leftovers) {
        expect(used.has(`${cell.row},${cell.col}`)).toBe(false);
      }
      expect(
        board.grid.every((row) => row.every((letter) => typeof letter === 'string' && letter.length === 1)),
      ).toBe(true);
    }
  });

  it('reads the same board every time', () => {
    const once = buildStageBoard(SECRET_WORD_STAGES[16]);
    const twice = buildStageBoard(SECRET_WORD_STAGES[16]);
    expect(twice.grid).toEqual(once.grid);
    expect(twice.pool).toEqual(once.pool);
  });
});
