import { describe, expect, it } from 'vitest';
import { mergeScannedFigureQuestions } from './mergeScannedFigureQuestions';

const q = (text: string, correctAnswer: string) => ({ text, correctAnswer, options: ['A', 'B', 'C', 'D'] });

describe('mergeScannedFigureQuestions', () => {
  it('drops a repeated fact across the text and figure sets but preserves distinct facts', () => {
    const page = [
      q('متى تم افتتاح السد العالي رسميًا؟', '15 يناير 1971'),
      q('ما تاريخ بدء تنفيذ مشروع السد العالي؟', '9 يناير 1960'),
    ];
    const figure = [
      q('متى افتتح السد العالي رسميًا؟', '15 يناير 1971'),
      q('ما الطاقة الكهربائية التي يولدها السد العالي؟', '10 مليارات كيلوواط ساعة'),
    ];

    const result = mergeScannedFigureQuestions(page, figure);

    expect(result.questions).toHaveLength(3);
    expect(result.duplicatesDropped).toBe(1);
    expect(result.questions.map(item => item.correctAnswer)).toContain('10 مليارات كيلوواط ساعة');
  });

  it('keeps similarly worded questions when their answers represent different facts', () => {
    const result = mergeScannedFigureQuestions(
      [q('ما سعة بحيرة ناصر؟', '169 مليار متر مكعب')],
      [q('ما سعة بحيرة ناصر؟', '31 مليار متر مكعب')],
    );
    expect(result.questions).toHaveLength(2);
    expect(result.duplicatesDropped).toBe(0);
  });
});
