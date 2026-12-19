import { describe, expect, it } from 'vitest';
import { findStatementRows, looksLikeStatement } from './transcriptionQuestionShape';

describe('looksLikeStatement', () => {
  it('flags a sentence that was never turned into a question', () => {
    expect(looksLikeStatement('السد العالي يقع جنوب مدينة أسوان.', 'ar')).toBe(true);
    expect(looksLikeStatement('The High Dam lies south of the city of Aswan.', 'en')).toBe(true);
  });

  it('does not flag a real question', () => {
    expect(looksLikeStatement('ما عاصمة السعودية؟', 'ar')).toBe(false);
    expect(looksLikeStatement('What is the capital of Saudi Arabia?', 'en')).toBe(false);
  });

  it('does not flag an exam instruction in the imperative', () => {
    expect(looksLikeStatement('اشرح وظيفتي السد العالي.', 'ar')).toBe(false);
    expect(looksLikeStatement('Explain the two functions of the High Dam.', 'en')).toBe(false);
    expect(looksLikeStatement('اذكر ثلاث مراحل لتنفيذ المشروع.', 'ar')).toBe(false);
  });

  it('does not flag a stem that ends in a colon or carries no full stop', () => {
    expect(looksLikeStatement('Depreciation is defined as:', 'en')).toBe(false);
    expect(looksLikeStatement('Milk containing 2% milk fat is called', 'en')).toBe(false);
  });

  it('does not flag a statement that carries a question mark anywhere', () => {
    expect(looksLikeStatement('السد العالي يقع جنوب أسوان، أليس كذلك؟', 'ar')).toBe(false);
  });
});

describe('findStatementRows', () => {
  it('names the rows that read as statements, by position', () => {
    const rows = [
      { text: 'ما عاصمة السعودية؟' },
      { text: 'السد العالي يقع جنوب أسوان.' },
      { text: 'كم تبلغ السعة القصوى؟' },
      { text: 'تبلغ السعة 169 مليار متر مكعب.' },
    ];
    expect(findStatementRows(rows, 'ar').map(row => row.index)).toEqual([2, 4]);
  });

  it('finds nothing in a clean sheet', () => {
    const rows = [{ text: 'ما عاصمة السعودية؟' }, { text: 'اشرح أهمية التخزين.' }];
    expect(findStatementRows(rows, 'ar')).toEqual([]);
  });
});
