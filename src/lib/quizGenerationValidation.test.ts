import { describe, expect, it } from 'vitest';
import { dedupeGeneratedQuestions, filterGeneratedQuestionsByType, filterValidGeneratedQuestions, stripLeadingQuestionLabel } from './quizGenerationValidation';
import { validateAndCleanQuiz } from '../hooks/useQuizzes';

describe('filterValidGeneratedQuestions', () => {
  it('retains only generated questions with meaningful text', () => {
    const result = filterValidGeneratedQuestions([
      { text: 'Explain cellular respiration' },
      { text: '   ' },
      { text: '' },
      {},
      { text: 'ما هو قانون نيوتن الأول؟' },
    ]);

    expect(result).toEqual([
      { text: 'Explain cellular respiration' },
      { text: 'ما هو قانون نيوتن الأول؟' },
    ]);
  });

  it('handles an absent generator payload safely', () => {
    expect(filterValidGeneratedQuestions(undefined)).toEqual([]);
  });

  it('rejects blank MCQ cards and MCQs with fewer than two options', () => {
    expect(filterValidGeneratedQuestions([
      { text: '', type: 'mcq', options: ['', '', '', ''] },
      { text: 'Incomplete', type: 'mcq', options: ['Only one', ''] },
      { text: 'Complete', type: 'mcq', options: ['A', 'B', '', ''] },
    ])).toEqual([{ text: 'Complete', type: 'mcq', options: ['A', 'B', '', ''] }]);
  });

  it('enforces the selected question types after provider output', () => {
    const questions = [
      { text: 'A', type: 'mcq' },
      { text: 'B', type: 'tf' },
      { text: 'C', type: 'essay' },
    ];
    expect(filterGeneratedQuestionsByType(questions, ['mcq'])).toEqual([{ text: 'A', type: 'mcq' }]);
    expect(filterGeneratedQuestionsByType(questions, ['mcq', 'tf'])).toHaveLength(2);
  });

  it('repairs an invalid extracted correct index from the answer text', () => {
    const result = validateAndCleanQuiz({
      title: 'اختبار من ملف',
      questions: [{
        text: 'ما عاصمة مصر؟',
        type: 'mcq',
        options: ['الإسكندرية', 'القاهرة', 'الأقصر', 'أسوان'],
        correctIndex: -1,
        correctAnswer: 'القاهرة',
      }],
    });
    expect(result.questions[0].correctIndex).toBe(1);
  });

  it('keeps extracted true/false questions selectable when the model returns text answers', () => {
    const result = validateAndCleanQuiz({
      questions: [{ text: 'الشمس نجم؟', type: 'tf', correctIndex: -1, correctAnswer: 'صح' }],
    });
    expect(result.questions[0].options).toEqual(['صح', 'خطأ']);
    expect(result.questions[0].correctIndex).toBe(0);
  });

  it('rejects an out-of-range extracted index when no reliable answer is available', () => {
    expect(() => validateAndCleanQuiz({
      questions: [{ text: 'سؤال', type: 'mcq', options: ['أ', 'ب'], correctIndex: 99 }],
    })).toThrow('مفتاح إجابة موثوق');
  });

  it('uses the matching answer text to repair an out-of-range index', () => {
    const result = validateAndCleanQuiz({
      questions: [{ text: 'سؤال', type: 'mcq', options: ['أ', 'ب'], correctIndex: 99, correctAnswer: 'ب' }],
    });
    expect(result.questions[0].correctIndex).toBe(1);
  });

  it('preserves an extracted question image URL during validation', () => {
    const result = validateAndCleanQuiz({
      questions: [{
        text: 'ما الذي توضحه الصورة؟',
        type: 'mcq',
        options: ['أ', 'ب'],
        correctIndex: 0,
        imageUrl: 'data:image/png;base64,abc123',
      }],
    });
    expect(result.questions[0].imageUrl).toBe('data:image/png;base64,abc123');
  });
});

describe('leading question labels are not part of the comparison', () => {
  it('collapses the same stem when one copy carries the paper label and the other does not', () => {
    const rows = [
      { text: '١. اللبأ غني بشكل أساسي بأي مكون؟' },
      { text: 'اللبأ غني بشكل أساسي بأي مكون؟' },
      { text: '١٢) في قطيع من 240 بقرة، أظهرت 15% منهن شبقًا صامتًا.' },
      { text: 'في قطيع من 240 بقرة، أظهرت 15% منهن شبقًا صامتًا.' },
      { text: '(3) أي عضو يقوم بترشيح الدم لتكوين البول؟' },
      { text: 'أي عضو يقوم بترشيح الدم لتكوين البول؟' },
      { text: 'IV. نقص أي فيتامين يسبب العشى الليلي؟' },
      { text: 'نقص أي فيتامين يسبب العشى الليلي؟' },
    ];
    const { questions, duplicateCount } = dedupeGeneratedQuestions(rows);
    expect(duplicateCount).toBe(4);
    expect(questions).toHaveLength(4);
  });

  it('does not strip a stem that merely starts with a number', () => {
    expect(stripLeadingQuestionLabel('240 بقرة في قطيع')).toBe('240 بقرة في قطيع');
    expect(stripLeadingQuestionLabel('8 kg من العلف')).toBe('8 kg من العلف');
  });

  it('keeps two genuinely different questions apart', () => {
    const { duplicateCount } = dedupeGeneratedQuestions([
      { text: 'أي هرمون يحفز عملية التبويض في الأبقار؟' },
      { text: 'أي هرمون مسؤول عن نزول اللبن؟' },
    ]);
    expect(duplicateCount).toBe(0);
  });
});
