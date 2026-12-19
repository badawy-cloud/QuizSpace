import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions, looksNumbered } from './questionPaperAnalyser';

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
