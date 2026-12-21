import { describe, expect, it } from 'vitest';
import { renumberExtractedQuestions } from './renumberExtractedQuestions';

describe('one sequence of numbers for a set read by two passes', () => {
  it('orders p8\'s two passes by the paper\'s own labels and renumbers 1..N', () => {
    const rows = [
      { text: '١. البّأ غني بشكل أساسي بأي مكون؟' },
      { text: '٢. أي من هذه الحيوانات مبيض مستحث؟' },
      { text: '٦. أي هرمون يحفز عملية التبويض في الأبقار؟' },
      { text: '١١. البروستاجلاندين F2 ألفا يسبب أي تغير في المبيض؟' },
      { text: 'في قطيع من 240 بقرة، أظهرت 15% منهن شبقًا صامتًا.' },
    ];
    expect(renumberExtractedQuestions(rows).map(row => row.number)).toEqual([1, 2, 3, 4, 5]);
    expect(renumberExtractedQuestions(rows)[4].text).toContain('في قطيع');
  });

  it('keeps arrival order for rows with no label', () => {
    const rows = [{ text: 'أ' }, { text: 'ب' }, { text: 'ج' }];
    expect(renumberExtractedQuestions(rows).map(row => row.number)).toEqual([1, 2, 3]);
  });

  it('puts labelled rows first, in the paper\'s order, even when they arrived last', () => {
    const rows = [{ text: 'بلا رقم' }, { text: '٢) سؤال ثانٍ' }, { text: '١) سؤال أول' }];
    const out = renumberExtractedQuestions(rows);
    expect(out.map(row => row.text)).toEqual(['١) سؤال أول', '٢) سؤال ثانٍ', 'بلا رقم']);
    expect(out.map(row => row.number)).toEqual([1, 2, 3]);
  });
});
