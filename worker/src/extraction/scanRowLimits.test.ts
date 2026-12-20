import { describe, expect, it } from 'vitest';
import { capRowsToPaperNumbering, dropFailedOptionRows } from './scanRowLimits';

const row = (number: number, text: string, options: string[]) => ({ number, text, options, correctAnswer: options[0] });

describe('dropFailedOptionRows', () => {
  it('drops a row whose four options are the same text', () => {
    const result = dropFailedOptionRows([row(1, 'س', ['مليون/كجم', 'مليون/كجم', 'مليون/كجم', 'مليون/كجم'])]);
    expect(result.rows).toHaveLength(0);
    expect(result.droppedRepeatedOptions).toBe(1);
  });

  it('keeps a normal row and a numeric row, because numbers are a real choice', () => {
    const result = dropFailedOptionRows([
      row(1, 'س', ['الكبد', 'الطحال', 'الكلية', 'الرئة']),
      row(2, 'س', ['35.8 ملجم/كجم', '36.2 ملجم/كجم', '35.2 ملجم/كجم', '36.0 ملجم/كجم']),
    ]);
    expect(result.rows).toHaveLength(2);
    expect(result.droppedRepeatedOptions).toBe(0);
  });
});

describe('capRowsToPaperNumbering', () => {
  const paper = new Set(Array.from({ length: 80 }, (_, index) => index + 1));

  it('keeps one row per paper number and drops the repeats a second section produces', () => {
    const rows = [row(1, 'أ', ['1', 'ب']), row(2, 'ب', ['1', 'ب']), row(1, 'أ مكرر', ['1', 'ب']), row(2, 'ب مكرر', ['1', 'ب'])];
    const result = capRowsToPaperNumbering(rows, paper);
    expect(result.rows).toHaveLength(2);
    expect(result.droppedRepeatedNumber).toBe(2);
  });

  it('drops rows past the end of the paper', () => {
    const rows = Array.from({ length: 95 }, (_, index) => row((index % 80) + 1, `س${index}`, ['1', '2']));
    const result = capRowsToPaperNumbering(rows, paper);
    expect(result.rows).toHaveLength(80);
    expect(result.droppedRepeatedNumber + result.droppedBeyondPaper).toBe(15);
  });

  it('leaves an unnumbered text alone', () => {
    const rows = Array.from({ length: 9 }, (_, index) => row(index + 1, `س${index}`, ['1', '2']));
    const result = capRowsToPaperNumbering(rows, new Set([1, 2, 3]));
    expect(result.rows).toHaveLength(9);
    expect(result.droppedBeyondPaper).toBe(0);
  });
});
