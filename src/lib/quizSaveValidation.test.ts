import { describe, expect, it } from 'vitest';
import { countVerifiedQuizQuestions, getInvalidQuizQuestions } from './quizSaveValidation';

describe('quiz save validation', () => {
  it('accepts verified objective questions and essay questions', () => {
    const questions = [
      { type: 'mcq', options: ['A', 'B', 'C', 'D'], correctIndex: 2 },
      { type: 'essay', options: [], correctIndex: -1 },
    ];

    expect(getInvalidQuizQuestions(questions)).toEqual([]);
    expect(countVerifiedQuizQuestions(questions)).toBe(2);
  });

  it('reports missing answers and empty options without selecting a default', () => {
    const questions = [
      { type: 'mcq', options: ['A', 'B', 'C', 'D'], correctIndex: -1 },
      { type: 'mcq', options: ['A', '', 'C', 'D'], correctIndex: 0 },
    ];

    expect(getInvalidQuizQuestions(questions)).toEqual([
      { index: 0, reason: 'missing-answer' },
      { index: 1, reason: 'empty-option' },
    ]);
    expect(countVerifiedQuizQuestions(questions)).toBe(0);
  });
});

describe('a kept row with no choices cannot be saved', () => {
  it('refuses a question with fewer than two options', () => {
    const invalid = getInvalidQuizQuestions([
      { type: 'mcq', options: [], correctIndex: 0 },
      { type: 'mcq', options: ['one'], correctIndex: 0 },
      { type: 'mcq', options: ['a', 'b'], correctIndex: 1 },
    ]);
    expect(invalid.map(entry => entry.reason)).toEqual(['too-few-options', 'too-few-options']);
  });
});
