import { describe, expect, it } from 'vitest';
import { readQuestionNumber } from './questionPaperAnalyser';
import { capRowsToPaperNumbering } from './scanRowLimits';

/**
 * p5 numbers its fourteen questions in Roman numerals (I to XIV), and the four true/false statements
 * are XI to XIV on the second page. None of those numerals was read as a question number, so the run
 * stopped at ten and a quarter of the paper went missing without a word.
 */
describe('a paper numbered in Roman numerals', () => {
  it('reads I to XIV as questions one to fourteen', () => {
    const lines = [
      ['I. The corpus luteum secretes which hormone?', 1],
      ['II. Which of these animals is an induced ovulator?', 2],
      ['IV. A ration contains 16% crude protein.', 4],
      ['IX. The normal rectal temperature of cattle is about:', 9],
      ['X. GDP measures which of the following?', 10],
      ['XI. A fixed cost changes with the level of output in the short run.', 11],
      ['XIV. The ruminant stomach has four compartments.', 14],
    ] as const;
    for (const [line, expected] of lines) {
      expect(readQuestionNumber(line)?.number, line).toBe(expected);
    }
  });

  it('does not read a word that starts with a Roman letter as a number', () => {
    expect(readQuestionNumber('Voluntary waiting period is 50 days.')).toBeNull();
    expect(readQuestionNumber('In the cow, the corpus luteum regresses.')).toBeNull();
  });

  it('keeps the true/false rows that sit past a numbering it could only half read', () => {
    // What the run saw: the ten Arabic-numbered rows were visible, XI to XIV were not.
    const paperNumbers = new Set([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    const rows = Array.from({ length: 14 }, (_, index) => ({ number: index + 1, text: `q${index + 1}` }));
    const capped = capRowsToPaperNumbering(rows, paperNumbers);
    // The numbering has no hole and stops at ten, so the four rows past it are the model inventing.
    expect(capped.rows).toHaveLength(10);
    expect(capped.droppedBeyondPaper).toBe(4);
  });

  it('never truncates a paper whose numbering has a hole', () => {
    // A numbering read with gaps cannot say where the paper ends, so nothing is dropped for being
    // past the end: an eleven-page exam that loses page seven is worse than one that fails.
    const paperNumbers = new Set([1, 2, 3, 5, 6, 7, 8, 9, 10]);
    const rows = Array.from({ length: 14 }, (_, index) => ({ number: index + 1, text: `q${index + 1}` }));
    const capped = capRowsToPaperNumbering(rows, paperNumbers);
    expect(capped.rows.length).toBe(14);
    expect(capped.droppedBeyondPaper).toBe(0);
  });
});
