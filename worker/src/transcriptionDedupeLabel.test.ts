import { describe, expect, it } from 'vitest';
import { dedupeOnStem } from './transcriptionQuestionDedup';

/**
 * p4's two-column sheet came back with every question twice: once carrying the paper's label and cut at
 * the column edge, once clean and complete. They are one question read twice, and a paper read twice is
 * worse than one cut in half - a cut stem looks broken, a duplicate looks like the paper said it twice.
 */
describe('the same question read twice collapses to one row', () => {
  it('collapses a labelled, truncated copy into the complete one', () => {
    const rows = [
      { text: '(5) In a herd of 240 cows, 15% showed silent heat.', correctIndex: 1, options: ['24', '30', '36', '48'] },
      { text: 'In a herd of 240 cows, 15% showed silent heat. How many cows is that?', correctIndex: 1, options: ['24', '30', '36', '48'] },
    ];
    const result = dedupeOnStem(rows);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toBe(1);
    expect(result.questions[0].text).toContain('How many cows is that?');
  });

  it('collapses a copy that carries two labels', () => {
    const rows = [
      { text: '(5) In a herd of 240 cows, 15% showed silent heat. How many cows is that?', correctIndex: 1 },
      { text: '4. (5) In a herd of 240 cows, 15% showed silent heat. How many cows is that?', correctIndex: 1 },
    ];
    expect(dedupeOnStem(rows).questions).toHaveLength(1);
  });

  it('keeps two genuinely different questions that share a beginning', () => {
    const rows = [
      { text: 'The corpus luteum secretes which hormone?', correctIndex: 1 },
      { text: 'The corpus luteum is formed from which structure after ovulation?', correctIndex: 2 },
    ];
    expect(dedupeOnStem(rows).questions).toHaveLength(2);
  });
});
