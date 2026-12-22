import { describe, expect, it } from 'vitest';
import { capRowsToPageNumbering } from './pageRowCap';

const SEVEN = `1 صدر الإعلان العالمي لحقوق الإنسان في عام:
(أ) 1948 (ب) 1945 (ج) 1954 (د) 1966
2 عدد مواد الإعلان العالمي لحقوق الإنسان:
(أ) 20 مادة (ب) 50 مادة (ج) 10 مواد (د) 30 مادة
3 الجيل الذي يشمل الحقوق الاقتصادية والاجتماعية والثقافية هو:
(أ) الجيل الأول (ب) الجيل الثاني (ج) الجيل الثالث (د) الجيل الرابع
4 الجيل الثالث من حقوق الإنسان يتمثل في:
(أ) الحقوق المدنية (ب) الحق في التنمية (ج) الحقوق البيئية (د) الحق في التملك فقط
5 اعتمدت الجمعية العامة للعهدين الدوليين لحقوق الإنسان عام:
(أ) 1966 (ب) 1948 (ج) 1954 (د) 1976
6 خصص الدستور المصري للصحة نسبة لا تقل عن:
(أ) %1 (ب) %5 (ج) %10 (د) %3
7 التعليم إلزامي حتى نهاية المرحلة:
(أ) الابتدائية (ب) الإعدادية (ج) الثانوية (د) الجامعية`;

const rows = (n: number) => Array.from({ length: n }, (_, i) => ({ text: `q${i}` }));

describe('a page cannot yield more questions than it numbers', () => {
  it('keeps a page of seven to seven when the model returns ninety-one', () => {
    const capped = capRowsToPageNumbering(rows(91), SEVEN);
    expect(capped.pageQuestions).toBe(7);
    expect(capped.rows).toHaveLength(7);
    expect(capped.capped).toBe(84);
  });

  it('leaves a page alone when it returned no more than it numbers', () => {
    const capped = capRowsToPageNumbering(rows(7), SEVEN);
    expect(capped.rows).toHaveLength(7);
    expect(capped.capped).toBe(0);
  });

  it('leaves an uncountable page alone', () => {
    const capped = capRowsToPageNumbering(rows(12), 'صفحة بلا أي أرقام، فيها كلام كثير لكن مش أسئلة مرقّمة');
    expect(capped.pageQuestions).toBe(0);
    expect(capped.rows).toHaveLength(12);
    expect(capped.capped).toBe(0);
  });
});
