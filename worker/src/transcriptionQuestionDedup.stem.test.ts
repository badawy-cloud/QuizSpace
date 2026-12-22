import { describe, expect, it } from 'vitest';
import { dedupeOnStem } from './transcriptionQuestionDedup';

describe('dedupeOnStem', () => {
  it('drops a second row with the same stem, keeping the first', () => {
    const rows = [
      { number: 1, text: 'المدة الطبيعية لدورة الشبق في الأبقار؟', options: ['21', '15'], correctIndex: 0 },
      { number: 1, text: 'المدة الطبيعية لدورة الشبق في الأبقار', options: ['21', '15'], correctIndex: 0 },
    ];
    const result = dedupeOnStem(rows);
    expect(result.questions).toHaveLength(1);
    expect(result.dropped).toBe(1);
  });

  it('keeps the copy that carries an answer', () => {
    const rows = [
      { number: 1, text: 'نسبة الدهون في لبن الأبقار؟', options: ['3.5', '5'], correctIndex: null },
      { number: 2, text: 'نسبة الدهون في لبن الأبقار؟', options: ['3.5', '5'], correctIndex: 0 },
    ];
    const result = dedupeOnStem(rows);
    expect(result.questions).toHaveLength(1);
    expect((result.questions[0] as any).correctIndex).toBe(0);
  });

  it('ignores diacritics and spelling variants when comparing stems', () => {
    const rows = [
      { text: 'الفيتامين الذي يؤدي نقصه إلى لين العظام؟' },
      { text: 'الفيتامين الذى يؤدى نقصه الى لين العظام؟' },
    ];
    expect(dedupeOnStem(rows).questions).toHaveLength(1);
  });

  it('leaves distinct questions alone', () => {
    const rows = [{ text: 'سؤال أول عن الحمل؟' }, { text: 'سؤال ثان عن الولادة؟' }];
    expect(dedupeOnStem(rows).questions).toHaveLength(2);
  });
  it('never merges two rows the paper numbered differently', () => {
    const rows = [
      { number: 1, paperNumber: 1, text: 'What is the name of the apparatus shown in the figure?', options: ['Kymograph'], correctIndex: 0 },
      { number: 22, paperNumber: 22, text: 'What is the name of the apparatus shown in the figure?', options: ['Sphygmomanometer'], correctIndex: 0 },
    ];
    expect(dedupeOnStem(rows).questions).toHaveLength(2);
  });
});
