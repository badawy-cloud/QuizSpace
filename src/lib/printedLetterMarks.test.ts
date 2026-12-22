import { describe, expect, it } from 'vitest';
import { letterMarkForRow, letterMarksInPage } from './printedLetterMarks';

// Page 1 of his paper, as the reader actually produced question 1 and 2.
const PAGE = `صدر الإعلان العالمي لحقوق الإنسان في عام:
1
1945 ب)
1954 ج)
1966 د)
1948 (أ) ✓
الإجابة الصحيحة: (أ) 1948
عدد مواد الإعلان العالمي لحقوق الإنسان:
2
أ) 20 مادة
ب) 50 مادة
ج) 10 مواد
30 مادة (د ✓
الإجابة الصحيحة: (د) 30 مادة
الجيل الذي يشمل الحقوق الاقتصادية والاجتماعية والثقافية هو:
3
أ) الجيل الأول
ب) الجيل الثالث
ج) الجيل الثاني ✓
د) الجيل الرابع
الإجابة الصحيحة: (ج) الجيل الثاني`;

describe('the letter printed beside the tick', () => {
  it('reads أ where the paper printed it, even though it is the last line', () => {
    const marks = letterMarksInPage(PAGE);
    expect(marks.marks.slice(0, 3)).toEqual([0, 3, 2]);
  });

  it('hands the row the letter the page printed, not its position', () => {
    const marks = letterMarksInPage(PAGE);
    expect(letterMarkForRow(marks, 0)).toBe(0);
    expect(letterMarkForRow(marks, 1)).toBe(3);
    expect(letterMarkForRow(marks, 2)).toBe(2);
  });

  it('says nothing for a block with no tick', () => {
    const marks = letterMarksInPage('سؤال\n1\nأ) خيار\nب) خيار\nج) خيار\nد) خيار');
    expect(marks.marks).toEqual([null]);
  });

  it('says nothing when a ticked line names two letters', () => {
    const marks = letterMarksInPage('سؤال\n1\nأ) خيار\nب) خيار\nج) خيار\nد) خيار ✓ الإجابة الصحيحة: (د)');
    expect(marks.marks).toEqual([null]);
  });

  it('reads a page whose letters come before the text', () => {
    const marks = letterMarksInPage('سؤال\n1\nأ) 1948\nب) 1945\nج) 1954\nد) 1966 ✓');
    expect(marks.marks).toEqual([3]);
  });

  it('returns nothing for a row the page does not have', () => {
    const marks = letterMarksInPage(PAGE);
    expect(letterMarkForRow(marks, 9)).toBeNull();
  });
});
