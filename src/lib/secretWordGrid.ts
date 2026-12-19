import { hashDateString, seededShuffle } from './miniGamesEngine';
import { SECRET_WORD_THEMES, themeById, themeForLevel, type LevelTheme } from '../data/gameLevels';

/**
 * «كلمة السر» — the level's words hidden in a grid of letters.
 *
 * A level is played in two steps, the way the game he pointed at plays it. First
 * the player finds every word in the grid by dragging across it, with no clock on
 * the board. What no word uses stays on the board, and when the last word is
 * found those leftover cells are the pool the secret is spelled from: the riddle
 * describes the word, and its letters are the ones still lying there.
 *
 * Three rules are built into the placer:
 *  - A cell belongs to one word only. No two words may share a letter, so a
 *    found word never has to be read through another one.
 *  - The board is sized to its contents. The words and the leftovers fill the
 *    grid exactly; there is no random filler, so every letter left over is one
 *    of the answer's letters or a decoy.
 *  - The leftovers always spell the answer, repeats included, so the last step
 *    is solvable from what the board shows.
 *
 * The answers and their riddles live in the level table (`SECRET_WORD_THEMES`),
 * so a new topic is a row there and nothing here changes.
 */

export interface GridCell {
  row: number;
  col: number;
}

export interface PlacedWord {
  word: string;
  /** The cells the word runs through, in reading order. */
  cells: GridCell[];
}

export interface SecretWordLevel {
  id: string;
  category: string;
  categoryId: string;
  /** 1-based level number, for the header. */
  level: number;
  /** Cells per side. The board is square, and sized so words plus leftovers fill it. */
  size: number;
  /** Row-major letters. Every cell carries one. */
  grid: string[][];
  words: PlacedWord[];
  /** The word the riddle describes. */
  secret: string;
  /** The line that describes the secret word. */
  clue: string;
  /**
   * The cells no word uses, in the order they read on the board (row by row,
   * right to left). These are the letters the answer is spelled from.
   */
  leftovers: GridCell[];
  /** The letters of those cells, in the same order. */
  pool: string[];
}

export const MIN_WORD_LENGTH = 3;
export const MAX_WORD_LENGTH = 6;

/** Decoys that sit in the leftover cells beside the answer's own letters. */
export const DECOY_COUNT = 4;

/** The board sizes a level may use. Six fits a phone; seven when six cannot hold the words. */
export const BOARD_SIZES = [6, 7] as const;

/** Points for one found word. */
export const WORD_POINTS = 25;
/** Points for the secret word, on top of the words that spell it. */
export const SECRET_BONUS = 150;
/** Points a hint takes off the level. */
export const HINT_COST_POINTS = 20;

const DIRECTIONS: ReadonlyArray<GridCell> = [
  { row: 0, col: 1 },
  { row: 0, col: -1 },
  { row: 1, col: 0 },
  { row: -1, col: 0 },
  { row: 1, col: 1 },
  { row: 1, col: -1 },
  { row: -1, col: 1 },
  { row: -1, col: -1 },
];

/** The words a level can ask for, each with its riddle. */
export function answersFor(theme: LevelTheme): Array<{ word: string; clue: string }> {
  const clues = theme.clues ?? {};
  return Object.keys(clues)
    .filter((word) => word.length >= MIN_WORD_LENGTH && word.length <= MAX_WORD_LENGTH)
    .map((word) => ({ word, clue: clues[word] }));
}

/** Every topic that can ask a word, with the words it can ask for. */
export const SECRET_WORD_CATEGORIES = SECRET_WORD_THEMES.map((theme) => ({
  id: theme.id,
  name: theme.name,
  answers: answersFor(theme),
})).filter((category) => category.answers.length > 0);

/** A small deterministic generator, so a level is the same on every device. */
function makeRandom(seed: number): () => number {
  let state = Math.abs(Math.trunc(seed)) % 2147483647;
  if (state <= 0) state += 2147483646;
  return () => {
    state = (state * 16807) % 2147483647;
    return state / 2147483647;
  };
}

function emptyGrid(size: number): Array<Array<string | null>> {
  return Array.from({ length: size }, () => Array.from({ length: size }, () => null));
}

/** The cells a word would take, or null when it does not fit or would share a cell. */
function cellsForPlacement(
  grid: Array<Array<string | null>>,
  word: string,
  start: GridCell,
  direction: GridCell,
): GridCell[] | null {
  const size = grid.length;
  const cells: GridCell[] = [];
  for (let i = 0; i < word.length; i += 1) {
    const row = start.row + direction.row * i;
    const col = start.col + direction.col * i;
    if (row < 0 || col < 0 || row >= size || col >= size) return null;
    // A cell belongs to one word only, so a word never runs through another one.
    if (grid[row][col] !== null) return null;
    cells.push({ row, col });
  }
  return cells;
}

function placeWord(
  grid: Array<Array<string | null>>,
  word: string,
  random: () => number,
): PlacedWord | null {
  const size = grid.length;
  for (let attempt = 0; attempt < 1200; attempt += 1) {
    const direction = DIRECTIONS[Math.floor(random() * DIRECTIONS.length)];
    const start = {
      row: Math.floor(random() * size),
      col: Math.floor(random() * size),
    };
    const cells = cellsForPlacement(grid, word, start, direction);
    if (!cells) continue;
    cells.forEach((cell, index) => {
      grid[cell.row][cell.col] = word[index];
    });
    return { word, cells };
  }
  return null;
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

/**
 * The words a level hides: a set that covers the answer's letters, whose lengths
 * add up to exactly the cells the board has for words. Nothing is padded, so the
 * cells left over are the answer's letters and the decoys and nothing else.
 */
function findWordSet(
  candidates: string[],
  secret: string,
  targetCells: number,
  minWords: number,
  maxWords: number,
): string[] | null {
  const walk = (
    index: number,
    chosen: string[],
    used: number,
    missing: string[],
  ): string[] | null => {
    if (chosen.length > maxWords) return null;
    if (index >= candidates.length) {
      if (used !== targetCells) return null;
      if (missing.length > 0) return null;
      return chosen.length >= minWords ? chosen : null;
    }
    const word = candidates[index];
    if (used + word.length <= targetCells) {
      const nextMissing = [...missing];
      for (const letter of word) {
        const at = nextMissing.indexOf(letter);
        if (at >= 0) nextMissing.splice(at, 1);
      }
      const taken = walk(index + 1, [...chosen, word], used + word.length, nextMissing);
      if (taken) return taken;
    }
    return walk(index + 1, chosen, used, missing);
  };
  return walk(0, [], 0, secret.split(''));
}

/** The cells no word uses, read the way the board reads: row by row, right to left. */
function leftoverCells(grid: Array<Array<string | null>>): GridCell[] {
  const size = grid.length;
  const cells: GridCell[] = [];
  for (let row = 0; row < size; row += 1) {
    for (let col = 0; col < size; col += 1) {
      if (grid[row][col] === null) cells.push({ row, col });
    }
  }
  return cells;
}

/** Decoys for the leftover cells: letters of the level's own words the answer does not need. */
function pickDecoys(words: string[], secret: string, count: number, seed: number): string[] {
  const spare = words.flatMap((word) => word.split(''));
  for (const letter of secret) {
    const at = spare.indexOf(letter);
    if (at >= 0) spare.splice(at, 1);
  }
  return seededShuffle(spare, seed).slice(0, Math.max(0, count));
}

/**
 * Builds one level for a date, a slot in the run and (optionally) a topic.
 * Levels cycle through the released topics, and a topic's words are dealt in a
 * fixed shuffled order, so the same level asks the same words on every device.
 */
export function buildSecretWordLevel(
  dateString: string,
  levelIndex: number,
  categoryId?: string,
): SecretWordLevel {
  const theme =
    (categoryId ? themeById(SECRET_WORD_THEMES, categoryId) : undefined) ??
    themeForLevel(SECRET_WORD_THEMES, levelIndex, dateString);
  return buildLevel(theme, dateString, levelIndex);
}

function buildLevel(theme: LevelTheme, dateString: string, levelIndex: number): SecretWordLevel {
  const answers = answersFor(theme);
  if (!answers.length) {
    // The level table is the only source of words; an empty topic is a data bug.
    throw new Error(`No words for the "${theme.id}" topic`);
  }

  const deck = seededShuffle(answers, hashDateString(`${dateString}#kalimet-el-ser#${theme.id}`));
  const baseSeed = hashDateString(`${dateString}#kalimet-el-ser#${levelIndex}`);
  const offset = Math.abs(levelIndex) % deck.length;
  const order = [...deck.slice(offset), ...deck.slice(0, offset)];

  for (const entry of order) {
    const secret = entry.word;
    // The leftovers are the answer's letters plus a few decoys, so the board has
    // exactly this many cells for words and no filler anywhere.
    const leftoverCount = secret.length + DECOY_COUNT;
    // The words that carry the answer's letters first, so a set that covers it is
    // found before the walk gives up.
    const candidates = [...order]
      .filter((candidate) => candidate.word !== secret)
      .sort((a, b) => {
        const hits = (word: string) => secret.split('').filter((letter) => word.includes(letter)).length;
        return hits(b.word) - hits(a.word);
      })
      .map((candidate) => candidate.word);

    for (const size of BOARD_SIZES) {
      const targetCells = size * size - leftoverCount;
      if (targetCells < MIN_WORD_LENGTH * 4) continue;
      const set = findWordSet(candidates, secret, targetCells, 4, 8);
      if (!set) continue;

      // Longest first: the long words are the hard ones to fit.
      const words = [...set].sort((a, b) => b.length - a.length);
      for (let attempt = 0; attempt < 8; attempt += 1) {
        const grid = emptyGrid(size);
        const random = makeRandom(baseSeed + attempt * 7919 + secret.length * 104729 + size * 31);
        const placed: PlacedWord[] = [];
        for (const word of words) {
          const result = placeWord(grid, word, random);
          if (result) placed.push(result);
        }
        if (placed.length !== words.length) continue;

        const leftovers = leftoverCells(grid);
        if (leftovers.length !== leftoverCount) continue;

        const decoys = pickDecoys(words, secret, DECOY_COUNT, baseSeed + attempt * 13 + size);
        const fillers = [...secret.split(''), ...decoys];
        const shuffledFillers = seededShuffle(fillers, baseSeed + attempt * 17 + size * 3);
        leftovers.forEach((cell, index) => {
          grid[cell.row][cell.col] = shuffledFillers[index];
        });

        const pool = leftovers.map((cell) => grid[cell.row][cell.col] as string);
        if (!canSpell(pool, secret)) continue;

        return {
          id: `${theme.id}-${levelIndex}-${secret}`,
          category: theme.name,
          categoryId: theme.id,
          level: levelIndex + 1,
          size,
          grid: grid as string[][],
          words: placed.sort((a, b) => a.word.localeCompare(b.word)),
          secret,
          clue: entry.clue,
          leftovers,
          pool,
        };
      }
    }
  }

  throw new Error(`Could not lay out the "${theme.id}" topic`);
}

/** The cells between two corners of a straight line, or null when it is not straight. */
export function lineCells(from: GridCell, to: GridCell): GridCell[] | null {
  const rowSpan = Math.abs(to.row - from.row);
  const colSpan = Math.abs(to.col - from.col);
  if (rowSpan !== 0 && colSpan !== 0 && rowSpan !== colSpan) return null;
  const steps = Math.max(rowSpan, colSpan);
  if (steps === 0) return [from];
  const rowStep = Math.sign(to.row - from.row);
  const colStep = Math.sign(to.col - from.col);
  return Array.from({ length: steps + 1 }, (_, index) => ({
    row: from.row + rowStep * index,
    col: from.col + colStep * index,
  }));
}

/** The letters a line of cells reads, left to right as the grid holds them. */
export function cellsText(cells: GridCell[], grid: string[][]): string {
  return cells.map((cell) => grid[cell.row][cell.col]).join('');
}

/**
 * The word a selection spells, in either reading direction, or null when it is
 * not one of the words still to find. A word laid right to left is the same
 * word as one laid left to right: the player is not asked to know which.
 */
export function matchSelection(
  cells: GridCell[],
  grid: string[][],
  words: PlacedWord[],
  found: string[],
): PlacedWord | null {
  if (cells.length < MIN_WORD_LENGTH) return null;
  const text = cellsText(cells, grid);
  const reversed = [...text].reverse().join('');
  return (
    words.find(
      (placed) =>
        !found.includes(placed.word) && (placed.word === text || placed.word === reversed),
    ) ?? null
  );
}

/** Points for a finished level: the words found, the secret, less the hints. */
export function scoreSecretWordLevel(input: {
  wordsFound: number;
  secretSolved: boolean;
  hintsUsed: number;
}): number {
  const words = Math.max(0, input.wordsFound) * WORD_POINTS;
  const secret = input.secretSolved ? SECRET_BONUS : 0;
  const penalty = Math.max(0, input.hintsUsed) * HINT_COST_POINTS;
  return Math.max(0, words + secret - penalty);
}

/** Stars for a finished level: clean, one hint, or more. */
export function starsForLevel(input: { secretSolved: boolean; hintsUsed: number }): number {
  if (!input.secretSolved) return 0;
  if (input.hintsUsed <= 0) return 3;
  if (input.hintsUsed === 1) return 2;
  return 1;
}
