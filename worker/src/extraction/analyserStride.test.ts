import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper } from './questionPaperAnalyser';
import { COLUMN_BREAK } from '../pdfColumns';

/**
 * A two-column sheet numbers down each column: 1, 3, 5 on the left, 2, 4, 6 on the right. The analyser
 * assumed the step was one, so every second question was appended to the block above and p4's stems came
 * back cut in half. The step is read from the paper's own first two numbers.
 */
describe('a paper that numbers down its columns', () => {
  const paper = [
    '1. Which of these is a compartment of the ruminant stomach?',
    'أ) الكبد', 'ب) المعدة', 'ج) الرئة', 'د) القلب',
    '3. Opportunity cost is best defined as:',
    'أ) النقد المدفوع', 'ب) قيمة البديل الأفضل', 'ج) التكلفة الثابتة', 'د) سعر السوق',
    COLUMN_BREAK,
    '2. يرتفع السعر من 20 إلى 25 وتنخفض الكمية المطلوبة بنسبة 10%. مرونة الطلب السعرية هي:',
    'أ) 20%', 'ب) 25%', 'ج) 50%', 'د) 75%',
    '4. المدى الطبيعي لدرجة حموضة الدم الشرياني هو:',
    'أ) 7.0', 'ب) 7.4', 'ج) 7.8', 'د) 8.0',
  ].join('\n');

  it('reads four questions, not two', () => {
    const analysed = analyseQuestionPaper(paper);
    expect(analysed.questions.length).toBe(4);
    expect(analysed.questions.map(q => q.number)).toEqual([1, 3, 2, 4]);
    expect(analysed.questions.every(q => String(q.text).length > 20)).toBe(true);
  });
});
