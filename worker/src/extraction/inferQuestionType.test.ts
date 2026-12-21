import { describe, expect, it } from 'vitest';
import { inferQuestionType, validateStrictQuizPayload } from './schemas';

describe('the type of a row, read from the row itself', () => {
  it('reads the declared labels the model actually writes', () => {
    expect(inferQuestionType({ type: 'MCQ', options: ['a', 'b'] })).toBe('mcq');
    expect(inferQuestionType({ type: 'multiple-choice', options: ['a', 'b'] })).toBe('mcq');
    expect(inferQuestionType({ type: 'True/False', options: ['True', 'False'] })).toBe('tf');
    expect(inferQuestionType({ type: 'short_answer' })).toBe('essay');
  });

  it('falls back to the shape when the label is missing', () => {
    expect(inferQuestionType({ text: 'Which hormone?', options: ['LH', 'FSH', 'LH2', 'FSH2'] })).toBe('mcq');
    expect(inferQuestionType({ text: 'Mating is required.', options: ['True', 'False'] })).toBe('tf');
    expect(inferQuestionType({ text: 'Define puberty' })).toBe('essay');
    expect(inferQuestionType({})).toBeNull();
  });

  it('does not sink a part because one row is labelled oddly', () => {
    const payload = {
      questions: [{
        number: 1,
        text: 'Which hormone stimulates follicular development?',
        type: 'MCQ',
        options: ['LH', 'FSH', 'Progesterone', 'Prolactin'],
        correctIndex: 1,
        correctAnswer: 'FSH',
        explanation: '',
      }],
    };
    const strict = validateStrictQuizPayload(payload, ['mcq', 'tf', 'essay']);
    expect(strict.valid).toBe(false);
    const repaired = validateStrictQuizPayload(payload, ['mcq', 'tf', 'essay'], { allowQuestionAnswerRepair: true });
    expect(repaired.errors.filter(error => error.includes('invalid type'))).toEqual([]);
  });
});
