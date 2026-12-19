import { describe, expect, it } from 'vitest';
import { isQuestionRow } from './questionRowShape';

describe('isQuestionRow', () => {
  it('keeps an essay whose model answer was removed as unsupported', () => {
    expect(isQuestionRow({ text: 'اشرح كيف تتكون الفصول الأربعة', type: 'essay', options: [], correctIndex: 0 })).toBe(true);
  });

  it('keeps a true/false row with no key yet', () => {
    expect(isQuestionRow({ text: 'الشمس كوكب في المجموعة الشمسية', type: 'tf', options: ['صح', 'خطأ'], correctIndex: -1 })).toBe(true);
  });

  it('keeps an essay that starts with a question word', () => {
    expect(isQuestionRow({ text: 'ما هي وظيفة الجذور في النبات', type: 'essay' })).toBe(true);
  });

  it('still drops a bare descriptive line with no type, no options and no answer', () => {
    expect(isQuestionRow({ text: 'الفصل الأول: الخلية وحدة البناء' })).toBe(false);
  });

  it('keeps a row that has choices', () => {
    expect(isQuestionRow({ text: 'أي مما يلي صحيح', type: 'mcq', options: ['أ', 'ب'], correctIndex: 0 })).toBe(true);
  });

  it('drops an empty row', () => {
    expect(isQuestionRow({ text: '   ', type: 'essay' })).toBe(false);
  });
});
