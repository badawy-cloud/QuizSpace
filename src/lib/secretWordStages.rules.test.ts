import { describe, expect, it } from 'vitest';
import { SECRET_WORD_STAGES } from './secretWordStages';
import { validateStage, validateStages } from './secretWordStageValidator';

// The rules a stage's board must keep, held to the whole ladder. The game can
// only be played if these hold: a selection counts only when every cell in it is
// unused, so two words on one cell would make the second word impossible to find.
// A stage edit that breaks one of these fails here rather than in a player's hand.

const reports = validateStages(SECRET_WORD_STAGES);

const failing = (rule: keyof (typeof reports)[number]) =>
  reports.filter((report) => report[rule] === false).map((report) => report.stage);

describe('the thirty stage boards', () => {
  it('gives every word one straight run of cells that spells it', () => {
    expect(failing('straight')).toEqual([]);
  });

  it('never lets two words share a cell', () => {
    expect(failing('noSharedCells')).toEqual([]);
  });

  it('makes every word findable by a drag across its own cells', () => {
    // This runs the game's own drag and matching rules, so it catches a word that
    // is on the board but cannot be selected, which is what an overlap used to do.
    expect(failing('findable')).toEqual([]);
  });

  it('leaves the password in the cells no word uses', () => {
    expect(failing('leftoversMatch')).toEqual([]);
    expect(failing('spellsPassword')).toEqual([]);
  });

  it('deals exactly the password letters into those cells, repeats counted', () => {
    // A permutation, not a sample: every letter of the password, as many times as it
    // appears, and nothing else, so the password can always be spelled from the board.
    expect(failing('spellsPassword')).toEqual([]);
  });

  it('never deals them in the answer order, which would hand the password over', () => {
    // The reference file lays the leftovers so that reading the empty cells spells the
    // password, and the last phase becomes a formality. This ladder shuffles them on
    // purpose: the slots and the wrong-place marks exist so that arranging the letters
    // is the puzzle. Reading in order means the answer is free, so it fails here
    // rather than being a matter of taste. Both orders a player can read the board in
    // are checked: the tray's own order and the board's right-to-left order.
    expect(reports.filter((report) => report.leftoversRead !== 'shuffled').map((report) => report.stage)).toEqual([]);
  });

  it('would catch a stage that deals them in order', () => {
    // A guard that never bites is not a guard. Take a real stage, re-letter its
    // leftover cells in the answer's order in memory, and watch the rule above fail.
    const stage = SECRET_WORD_STAGES[0];
    const inOrder = { ...stage, grid: stage.grid.map((row) => [...row]) };
    stage.passwordCells.forEach(([row, col], index) => {
      inOrder.grid[row][col] = stage.password[index];
    });
    const report = validateStage(inOrder);
    // Which of the two reading orders it lands on depends on how the cells are
    // stored; either way it is no longer shuffled, which is what the guard watches.
    expect(report.leftoversRead).not.toBe('shuffled');
    // Everything else about that stage is still sound, so the order alone is what the
    // guard above is watching.
    expect(report.straight && report.noSharedCells && report.findable && report.leftoversMatch).toBe(true);
  });

  it('has no stage with an open issue', () => {
    expect(reports.flatMap((report) => report.issues.map((issue) => `stage ${report.stage}: ${issue}`))).toEqual([]);
  });

  it('reports every stage as sound, and all thirty of them', () => {
    expect(reports).toHaveLength(30);
    expect(reports.filter((report) => !report.ok).map((report) => report.stage)).toEqual([]);
  });
});
