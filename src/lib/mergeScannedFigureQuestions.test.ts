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

  it('keeps one row when the same stem comes back with a different answer', () => {
    // This used to keep both, on the theory that two answers to one stem are two facts. They are not:
    // the same question marked two different ways is a contradiction on the page, and the reader cannot
    // tell which the paper meant. One row stays - the first, unless the other is the one the file
    // supports - and the drop is counted.
    const result = mergeScannedFigureQuestions(
      [q('ما سعة بحيرة ناصر؟', '169 مليار متر مكعب')],
      [q('ما سعة بحيرة ناصر؟', '31 مليار متر مكعب')],
    );
    expect(result.questions).toHaveLength(1);
    expect(result.duplicatesDropped).toBe(1);
  });

  it('keeps the answer the file supports when the two reads disagree', () => {
    const result = mergeScannedFigureQuestions(
      [{ text: 'ما سعة بحيرة ناصر؟', correctAnswer: '31 مليار متر مكعب', answerSource: 'reviewed' }],
      [{ text: 'ما سعة بحيرة ناصر؟', correctAnswer: '169 مليار متر مكعب', answerSource: 'marked' }],
    );
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].correctAnswer).toBe('169 مليار متر مكعب');
  });
});

describe('a figure read that repeats a page question', () => {
  it('keeps one row when the same question comes back with a different answer', () => {
    // p5: the page read answered the ration question 8 kg, the figure read answered it 10 kg.
    const page = [{ text: 'A ration contains 16% crude protein. How much crude protein is in 50 kg of it?', options: ['6 kg', '8 kg', '10 kg', '12 kg'], correctIndex: 1, correctAnswer: '8 kg' }];
    const figure = [{ text: 'A ration contains 16% crude protein. How much crude protein is in 50 kg of it?', options: ['6 kg', '8 kg', '10 kg', '12 kg'], correctIndex: 2, correctAnswer: '10 kg' }];
    const merged = mergeScannedFigureQuestions(page as any, figure as any);
    expect(merged.questions).toHaveLength(1);
    expect(merged.questions[0].correctAnswer).toBe('8 kg');
  });

  it('still keeps a figure question the page did not have', () => {
    const page = [{ text: 'The corpus luteum secretes which hormone?' }];
    const figure = [{ text: 'In the diagram, which chamber receives blood from the lungs?' }];
    const merged = mergeScannedFigureQuestions(page as any, figure as any);
    expect(merged.questions).toHaveLength(2);
  });
});
