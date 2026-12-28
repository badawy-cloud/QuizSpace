import { describe, expect, it } from 'vitest';
import { isArabicText, paginateQuestions, wrapLines } from './cosmoQuestionPages';

describe('designed question pages', () => {
  it('paginates 4 per page', () => {
    const qs = Array.from({ length: 9 }, (_, i) => ({ text: `Q${i + 1}` }));
    expect(paginateQuestions(qs).map(p => p.length)).toEqual([4, 4, 1]);
    expect(paginateQuestions([])).toEqual([[]]);
  });
  it('detects Arabic for RTL and wraps exact text', () => {
    expect(isArabicText('ما هي المعدة الحقيقية؟')).toBe(true);
    expect(isArabicText('What is the true stomach?')).toBe(false);
    expect(wrapLines('one two three four five', 7)).toEqual(['one two', 'three', 'four', 'five']);
  });
});
