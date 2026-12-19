import { matchSelection, type GridCell, type PlacedWord } from './secretWordGrid';
import { dragPath } from './secretWordSelection';
import type { SecretWordStage } from './secretWordStages';

/**
 * The rules a stage's board has to keep, checked on the data itself.
 *
 * The owner stated the first of them plainly: a word never shares a letter with
 * another word. Each word sits on cells of its own, and the cells no word uses
 * are the ones that spell the password. That is not only how the reference game
 * looks, it is what the game can be played with: a selection only counts when
 * every cell in it is unused, so two words on one cell would make the second one
 * impossible to find.
 *
 * The other rules follow from the board: a word is one straight run of cells, a
 * drag over those cells really finds that word, and the leftovers are exactly the
 * password's letters. This module checks all of it, stage by stage, and the test
 * beside it holds every stage in the ladder to it so a later edit cannot quietly
 * break one.
 *
 * One thing it reports rather than enforces: how the leftover letters read. The
 * reference file deals them so that reading the empty cells spells the password,
 * which hands the answer over the moment the last word falls. This ladder shuffles
 * them instead, so the password phase stays a puzzle: the player arranges the
 * letters they are left with. The letters themselves are the password's, exactly,
 * and that part is enforced.
 */

export interface StageReport {
  stage: number;
  title: string;
  size: number;
  words: number;
  /** True when every rule below holds for this stage. */
  ok: boolean;
  /** Each word is one straight run of cells that spells it. */
  straight: boolean;
  /** No cell belongs to two words. */
  noSharedCells: boolean;
  /** A drag over each word's own cells finds that word, with the rest still open. */
  findable: boolean;
  /** The cells no word uses are the cells the stage calls the password's. */
  leftoversMatch: boolean;
  /** Those cells hold exactly the password's letters, repeats counted. */
  spellsPassword: boolean;
  /**
   * How those letters read, as a fact about the stage rather than a rule: in the
   * order the engine hands the cells over, in the board's own reading order, or
   * shuffled. The ladder is shuffled on purpose (see the note above), so this is
   * reported, not enforced.
   */
  leftoversRead: 'engine' | 'rtl' | 'shuffled';
  issues: string[];
}

const key = (cell: GridCell) => `${cell.row},${cell.col}`;

/** Every cell a word's placement runs through, or null when it is not a straight run. */
function straightRun(placed: { word: string; cells: GridCell[] }, grid: string[][]): GridCell[] | null {
  const { cells, word } = placed;
  if (cells.length !== word.length) return null;
  const letters = cells.map((cell) => grid[cell.row]?.[cell.col]).join('');
  if (letters !== word) return null;
  if (cells.length === 1) return cells;
  const step = { row: cells[1].row - cells[0].row, col: cells[1].col - cells[0].col };
  if (Math.abs(step.row) > 1 || Math.abs(step.col) > 1 || (step.row === 0 && step.col === 0)) return null;
  for (let index = 1; index < cells.length; index += 1) {
    const row = cells[index].row - cells[index - 1].row;
    const col = cells[index].col - cells[index - 1].col;
    if (row !== step.row || col !== step.col) return null;
  }
  return cells;
}

/** Every cell no word uses, row by row, in the order the engine hands them over. */
function unusedCells(stage: SecretWordStage, used: Set<string>): GridCell[] {
  const cells: GridCell[] = [];
  for (let row = 0; row < stage.size; row += 1) {
    for (let col = 0; col < stage.size; col += 1) {
      if (!used.has(`${row},${col}`)) cells.push({ row, col });
    }
  }
  return cells;
}

/** The same cells read the way the board reads: right to left, row by row. */
function readingOrder(stage: SecretWordStage, cells: GridCell[]): GridCell[] {
  return [...cells].sort((a, b) => (a.row === b.row ? b.col - a.col : a.row - b.row));
}

export function validateStage(stage: SecretWordStage): StageReport {
  const issues: string[] = [];
  const words: PlacedWord[] = stage.placed.map((entry) => ({
    word: entry.word,
    cells: entry.cells.map(([row, col]) => ({ row, col })),
  }));

  // One straight run of cells per word, spelling that word.
  let straight = true;
  for (const placed of words) {
    if (!straightRun(placed, stage.grid)) {
      straight = false;
      issues.push(`"${placed.word}" is not one straight run of cells spelling it`);
    }
    for (const cell of placed.cells) {
      if (cell.row < 0 || cell.col < 0 || cell.row >= stage.size || cell.col >= stage.size) {
        straight = false;
        issues.push(`"${placed.word}" leaves the board at ${key(cell)}`);
      }
    }
  }

  // No cell belongs to two words.
  const used = new Set<string>();
  let noSharedCells = true;
  for (const placed of words) {
    for (const cell of placed.cells) {
      const at = key(cell);
      if (used.has(at)) {
        noSharedCells = false;
        issues.push(`cell ${at} is used by more than one word ("${placed.word}")`);
      }
      used.add(at);
    }
  }

  // A drag over a word's own cells finds that word while the others are open.
  let findable = true;
  for (const placed of words) {
    if (placed.cells.length < 2) {
      findable = false;
      issues.push(`"${placed.word}" is too short to drag`);
      continue;
    }
    const path = dragPath(placed.cells[0], placed.cells[placed.cells.length - 1], stage.size);
    const open = words.map((entry) => entry.word).filter((word) => word !== placed.word);
    const match = matchSelection(path, stage.grid, words, open);
    if (!match || match.word !== placed.word) {
      findable = false;
      issues.push(`a drag over "${placed.word}" finds ${match ? `"${match.word}"` : 'nothing'}`);
    }
  }

  // The leftovers are the cells the stage calls the password's, and they spell it.
  const unused = unusedCells(stage, used);
  const declared = stage.passwordCells.map(([row, col]) => ({ row, col }));
  const unusedKeys = unused.map(key).sort();
  const declaredKeys = declared.map(key).sort();
  const leftoversMatch = unusedKeys.length === declaredKeys.length && unusedKeys.every((at, i) => at === declaredKeys[i]);
  if (!leftoversMatch) {
    issues.push(`the password cells are not the cells no word uses (${declared.length} declared, ${unused.length} unused)`);
  }

  const engineOrder = unused.map((cell) => stage.grid[cell.row][cell.col]).join('');
  const rtlOrder = readingOrder(stage, unused)
    .map((cell) => stage.grid[cell.row][cell.col])
    .join('');
  const leftoversRead =
    engineOrder === stage.password ? 'engine' : rtlOrder === stage.password ? 'rtl' : 'shuffled';
  const spellsPassword = [...engineOrder].sort().join('') === [...stage.password].sort().join('');
  if (!spellsPassword) {
    issues.push(`the unused letters are "${engineOrder}" and cannot spell "${stage.password}"`);
  }

  return {
    stage: stage.id,
    title: stage.title,
    size: stage.size,
    words: words.length,
    ok: straight && noSharedCells && findable && leftoversMatch && spellsPassword,
    straight,
    noSharedCells,
    findable,
    leftoversMatch,
    spellsPassword,
    leftoversRead,
    issues,
  };
}

export function validateStages(stages: SecretWordStage[]): StageReport[] {
  return stages.map(validateStage);
}
