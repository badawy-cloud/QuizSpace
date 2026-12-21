import { describe, expect, it } from 'vitest';
import { findLabeledStatements } from './labeledStatements';

/**
 * p6 prints six true/false statements, each with its own answer on the next line. On a page whose other
 * questions are headings there is no model call, so these six have to be read from the page or they are
 * lost while the eight essays arrive.
 */
const page = [
  { text: 'Reproduction - Written Paper' },
  { text: 'Section I: True or False' },
  { text: 'The mare is a seasonal polyestrous animal with long-day breeding.' },
  { text: 'Answer: True' },
  { text: 'Fertilization in the cow normally occurs in the uterus.' },
  { text: 'Answer: False' },
  { text: 'Section II: Write short answers' },
  { text: 'List the functions of estrogen in the female reproductive tract.' },
];

describe('statements that print their own answer', () => {
  it('reads each statement with the answer printed under it', () => {
    const statements = findLabeledStatements(page);
    expect(statements).toHaveLength(2);
    expect(statements[0].text).toContain('The mare is a seasonal polyestrous animal');
    expect(statements[0].correctIndex).toBe(0);
    expect(statements[0].correctAnswer).toBe('True');
    expect(statements[1].correctIndex).toBe(1);
    expect(statements[1].correctAnswer).toBe('False');
  });

  it('keeps the answer the file printed, not a guess', () => {
    expect(findLabeledStatements(page).every(statement => statement.answerSource === 'label')).toBe(true);
    expect(findLabeledStatements(page).every(statement => statement.reviewRequired === false)).toBe(true);
  });

  it('reads an Arabic statement with Arabic options', () => {
    const statements = findLabeledStatements([
      { text: 'الحيوان أحادي الشبق يدخل في حالة شبق أكثر من مرة في السنة.' },
      { text: 'الإجابة: صح' },
    ]);
    expect(statements).toHaveLength(1);
    expect(statements[0].options).toEqual(['صح', 'خطأ']);
    expect(statements[0].correctIndex).toBe(0);
  });

  it('reads nothing when the line under a statement is not an answer', () => {
    expect(findLabeledStatements([
      { text: 'The mare is a seasonal polyestrous animal with long-day breeding.' },
      { text: 'List the functions of estrogen in the female reproductive tract.' },
    ])).toEqual([]);
  });
});
