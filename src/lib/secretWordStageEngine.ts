import type { GridCell, PlacedWord } from './secretWordGrid';
import { SECRET_WORD_STAGES, type SecretWordStage } from './secretWordStages';

/**
 * Reads a stage's board.
 *
 * The layout is part of the stage row (a printed puzzle, not a search at
 * runtime): the words are already laid on their cells and the cells no word
 * uses already carry the password's letters. This module only puts that into
 * the shape the game plays with, so the web game, the tests and a Flutter port
 * all read the same board.
 */

export interface StageBoard {
  stage: SecretWordStage;
  /** Row-major letters, every cell carrying one. */
  grid: string[][];
  /** The words, each with the cells it runs through in reading order. */
  words: PlacedWord[];
  /** The cells no word uses, row by row. They spell the password. */
  leftovers: GridCell[];
  /** Those cells' letters, in the same order: what the player spells from. */
  pool: string[];
}

/** Whether the letters in hand can spell a word, counting repeats. */
export function canSpell(pool: string[], word: string): boolean {
  const counts = new Map<string, number>();
  pool.forEach((letter) => counts.set(letter, (counts.get(letter) ?? 0) + 1));
  for (const letter of word) {
    const left = counts.get(letter) ?? 0;
    if (left <= 0) return false;
    counts.set(letter, left - 1);
  }
  return true;
}

/** One stage's board, ready to play. */
export function buildStageBoard(stage: SecretWordStage): StageBoard {
  const words: PlacedWord[] = stage.placed.map((entry) => ({
    word: entry.word,
    cells: entry.cells.map(([row, col]) => ({ row, col })),
  }));
  const leftovers: GridCell[] = stage.passwordCells.map(([row, col]) => ({ row, col }));
  return {
    stage,
    grid: stage.grid,
    words,
    leftovers,
    pool: leftovers.map((cell) => stage.grid[cell.row][cell.col]),
  };
}

/** Every stage's board, in ladder order. */
export function buildAllStageBoards(): StageBoard[] {
  return SECRET_WORD_STAGES.map((stage) => buildStageBoard(stage));
}
