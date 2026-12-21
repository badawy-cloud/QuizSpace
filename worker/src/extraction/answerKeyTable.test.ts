import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper } from './questionPaperAnalyser';

/**
 * p3 (Arabic, Arabic-Indic numerals, key table at the end of the paper).
 *
 * The key is printed as a right-to-left table - the letter first, then the question number - and the
 * reader used to scan the whole key as one string, so a number at the end of a line took the next
 * line's letter. Every answer came back one question late, and looked resolved while it was wrong.
 */
const P3_KEY = `مفتاح الإجابات
الإجابة السؤال
ج ١.
ج ٢.
ب ٣.
أ ٤.
ج ٥.
أ ٦.
ب ٧.
ب ٨.
ج ٩.
ب ١٠.
أ ١١.
ج ١٢.
ج ١٣.
ب ١٤.
ج ١٥.
أ ١٦.`;

const P3_BODY = `١. أي من هذه البنود يعد تكلفة ثابتة للمزرعة في الأجل القصير؟
أ) العلف
ب) اللقاح
ج) إيجار الأرض
د) الوقود
٢. يحدث الإخصاب في الثدييات عادة في:
أ) الرحم
ب) عنق الرحم
ج) أمبولة قناة المبيض
د) المبيض
٣. تحدث عملية البناء الضوئي في الخلية النباتية في:
أ) الميتوكوندريا
ب) البلاستيدة الخضراء
ج) النواة
د) الريبوسوم
٤. الحيوان أحادي الشبق يدخل في حالة شبق كم مرة في السنة؟
أ) مرة واحدة
ب) مرتين
ج) أربع مرات
د) كل شهر
٥. متوسط طول فترة الحمل في الأبقار هو:
أ) 183 يومًا
ب) 240 يومًا
ج) 283 يومًا
د) 340 يومًا
٦. الناتج المحلي الإجمالي يقيس أي مما يلي؟
أ) إجمالي إنتاج السلع والخدمات النهائية
ب) الإنفاق الحكومي فقط
ج) مدخرات الأسر
د) الصادرات فقط`;

describe('the answer key at the end of the paper', () => {
  it('reads a right-to-left key row (letter first) against the question it belongs to', () => {
    const result = analyseQuestionPaper(`${P3_BODY}\n${P3_KEY}`);
    const answers = result.questions.map(question => question.correctIndex);
    expect(answers).toEqual([2, 2, 1, 0, 2, 0]);
    expect(result.questions.every(question => question.answerSource === 'key')).toBe(true);
  });

  it('does not read a question line as a key row', () => {
    // "13. في الحمض النووي ..." starts with a number and a letter, like a key row, and is not one.
    const paper = `١. سؤال أول؟
أ) واحد
ب) اثنان
ج) ثلاثة
د) أربعة
١٣. في الحمض النووي DNA، يرتبط الأدينين مع:
أ) الجوانين
ب) السيتوزين
ج) الثايمين
د) اليوراسيل`;
    const result = analyseQuestionPaper(paper);
    expect(result.questions.every(question => question.answerSource === 'none')).toBe(true);
    expect(result.summary.keyEntries).toBe(0);
  });

  it('keeps reading the number-first key form it already handled', () => {
    const paper = `1. First question?
a) one
b) two
c) three
d) four
2. Second question?
a) one
b) two
c) three
d) four
Answer Key
1-c
2-b`;
    const result = analyseQuestionPaper(paper);
    expect(result.questions.map(question => question.correctIndex)).toEqual([2, 1]);
  });
});
