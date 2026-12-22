import { describe, expect, it } from 'vitest';
import { reconcileWithPrintedKey } from './printedKeyReconcile';

const opts = (a: string, b: string, c: string, d: string) => [a, b, c, d];

describe('the paper key applied to the paper questions', () => {
  it('corrects a mark that disagrees with the printed key, and records both', () => {
    const questions = [{ number: 1, correctIndex: 3, options: opts('1948', '1945', '1954', '1966') }];
    const result = reconcileWithPrintedKey(questions, new Map([[1, 0]]));
    expect(result.corrected).toBe(1);
    expect(result.conflicts).toEqual([{ number: 1, read: 3, key: 0 }]);
    expect(result.questions[0].correctIndex).toBe(0);
    expect(result.questions[0].correctAnswer).toBe('1948');
  });

  it('fills a row whose mark was never attached to a chip', () => {
    const questions = [{ number: 14, options: opts('تسعة', 'خمسة', 'سبعة', 'اثنا عشر') }];
    const result = reconcileWithPrintedKey(questions, new Map([[14, 0]]));
    expect(result.filled).toBe(1);
    expect(result.corrected).toBe(0);
    expect(result.questions[0].correctIndex).toBe(0);
  });

  it('leaves a row the key says nothing about exactly as it was read', () => {
    const questions = [{ number: 9, correctIndex: 2, options: opts('أ', 'ب', 'ج', 'د') }];
    const result = reconcileWithPrintedKey(questions, new Map([[1, 0]]));
    expect(result.questions[0]).toEqual(questions[0]);
    expect(result.corrected + result.filled).toBe(0);
  });

  it('leaves a row that already agrees alone', () => {
    const questions = [{ number: 3, correctIndex: 2, options: opts('أ', 'ب', 'ج', 'د') }];
    const result = reconcileWithPrintedKey(questions, new Map([[3, 2]]));
    expect(result.corrected).toBe(0);
    expect(result.conflicts).toEqual([]);
  });

  it('does nothing at all without a key', () => {
    const questions = [{ number: 1, correctIndex: 3, options: opts('a', 'b', 'c', 'd') }];
    expect(reconcileWithPrintedKey(questions, null).questions).toEqual(questions);
    expect(reconcileWithPrintedKey(questions, new Map()).questions).toEqual(questions);
  });

  it('never invents an answer beyond the chips the row has', () => {
    const questions = [{ number: 5, correctIndex: 1, options: opts('أ', 'ب', 'ج', 'د') }];
    const result = reconcileWithPrintedKey(questions, new Map([[5, 7]]));
    expect(result.questions[0].correctIndex).toBe(7);
    expect(result.questions[0].correctAnswer).toBeUndefined();
  });
});
