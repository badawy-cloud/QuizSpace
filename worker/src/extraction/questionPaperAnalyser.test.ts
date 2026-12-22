import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions, looksNumbered, readQuestionNumber, repairLeadingDashNumbering } from './questionPaperAnalyser';

const paper = `امتحان مقرر الإنتاج الحيواني
1. الهرمون المسؤول عن تحفيز نمو الجريبات؟
أ) LH
ب) FSH ✓
ج) البرولاكتين
د) الأوكسيتوسين
2. المدة الطبيعية لدورة الشبق في الأبقار؟
أ) 18 يوم
ب) 21 يوم
ج) 24 يوم
د) 28 يوم
3- الفيتامين الذي يؤدي نقصه إلى لين العظام؟
أ) A
ب) D
ج) E
د) K
.4 درجة الحرارة الطبيعية للحصان؟
أ) 37.5 °م
ب) 38.5 °م
ج) 39.5 °م
د) 40.5 °م

مفتاح الإجابات
2-ب 3-د 4-أ`;

describe('analyseQuestionPaper', () => {
  it('segments blocks by numbering, including a bidi-reversed number', () => {
    const result = analyseQuestionPaper(paper);
    expect(result.summary.blocks).toBe(4);
    expect(result.questions.map(question => question.number)).toEqual([1, 2, 3, 4]);
  });

  it('reads options and takes the check-marked answer', () => {
    const result = analyseQuestionPaper(paper);
    const first = result.questions[0];
    expect(first.options.map(option => option.text)).toEqual(['LH', 'FSH', 'البرولاكتين', 'الأوكسيتوسين']);
    expect(first.correctIndex).toBe(1);
    expect(first.answerSource).toBe('marked');
  });

  it('maps an end-of-file key back by number', () => {
    const result = analyseQuestionPaper(paper);
    const second = result.questions[1];
    expect(second.correctIndex).toBe(1);
    expect(second.answerSource).toBe('key');
    expect(result.summary.keyEntries).toBeGreaterThanOrEqual(3);
  });

  it('flags the questions it could not settle instead of guessing', () => {
    const result = analyseQuestionPaper(paper);
    const fourth = result.questions[3];
    expect(fourth.correctIndex).toBe(0);
    const summary = analyseQuestionPaper('نص عادي بلا أسئلة').summary;
    expect(summary.blocks).toBe(0);
  });

  it('converts to the pipeline shape with the answer text, not the letter', () => {
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper));
    expect(rows[0].correctAnswer).toBe('FSH');
    expect(rows[1].correctAnswer).toBe('21 يوم');
    expect(rows[1].reviewRequired).toBe(false);
  });

  it('recognises a numbered paper and rejects prose', () => {
    expect(looksNumbered(paper)).toBe(true);
    expect(looksNumbered('هذه فقرة شرح طويلة بلا أي ترقيم للأسئلة.')).toBe(false);
  });
});

describe('repairLeadingDashNumbering', () => {
  it('puts the number in front of a stem that was written with the dash first', () => {
    const glued = '-1In animal production, the welfare of an individual is its state with regard to its attempts:';
    const spaced = "-2 When coping with the environment is achieved with little effort, the individual's welfare is:";
    const repaired = repairLeadingDashNumbering(`${glued}\n${spaced}`).split('\n');
    expect(repaired[0]).toBe('1- In animal production, the welfare of an individual is its state with regard to its attempts:');
    expect(repaired[1].startsWith('2- When coping')).toBe(true);
    expect(readQuestionNumber(repaired[0])?.number).toBe(1);
    expect(readQuestionNumber(repaired[1])?.number).toBe(2);
  });

  it('leaves a dash bullet, a range and a number-first line exactly as they were', () => {
    const text = ['- 5 days', '-2 to 3 days', '10-Which of the following is NOT a factor?'].join('\n');
    expect(repairLeadingDashNumbering(text)).toBe(text);
  });
});

describe('true/false and essay rows', () => {
  it('classifies صح/خطأ and True/False option pairs as tf', () => {
    const paper = [
      '1. الشمس نجم في المجموعة الشمسية.', 'أ) صح', 'ب) خطأ', 'الإجابة الصحيحة: (أ) صح',
      '2. Water boils at 50 degrees Celsius at sea level.', 'A) True', 'B) False', 'Answer: B',
      '3. هل الأرض مسطحة؟', 'الإجابة الصحيحة: (ب) خطأ',
    ].join('\n');
    const rows = analyserToPipelineQuestions(analyseQuestionPaper(paper)) as any[];
    expect(rows.map(row => row.type)).toEqual(['tf', 'tf', 'tf']);
    expect(rows.map(row => row.correctAnswer)).toEqual(['صح', 'False', 'خطأ']);
  });

  it('keeps an essay model answer instead of flagging the row unresolved', () => {
    const paper = [
      '1. اشرح دور الكلوروفيل في البناء الضوئي.',
      'الإجابة النموذجية: يمتص الكلوروفيل ضوء الشمس',
      'ويحوّل طاقته إلى طاقة كيميائية.',
      '2. Explain why the sky appears blue.',
      'Answer: Air molecules scatter blue light more strongly than other colours.',
    ].join('\n');
    const analysis = analyseQuestionPaper(paper);
    const rows = analyserToPipelineQuestions(analysis) as any[];
    expect(rows.map(row => row.type)).toEqual(['essay', 'essay']);
    expect(rows[0].correctAnswer).toContain('ويحوّل طاقته');
    expect(rows[1].correctAnswer).toContain('scatter blue light');
    expect(analysis.summary).toMatchObject({ withAnswer: 2, needsModel: 0 });
  });
});
