import { describe, expect, it } from 'vitest';
import { dedupeGeneratedQuestions, normalizeQuestionText } from './quizGenerationValidation';

describe('dedupeGeneratedQuestions', () => {
  it('collapses an exact repeated prompt and reports how many were dropped', () => {
    const result = dedupeGeneratedQuestions([
      { text: 'ما هي عاصمة مصر؟' },
      { text: 'ما هي عاصمة مصر؟' },
      { text: 'ما أطول نهر في العالم؟' },
    ]);
    expect(result.questions).toHaveLength(2);
    expect(result.duplicateCount).toBe(1);
  });

  it('treats Arabic spelling variants of one prompt as the same question', () => {
    const result = dedupeGeneratedQuestions([
      { text: 'ما هي عاصمة مصر؟' },
      { text: 'ما هي عاصمه مصر ?' },
    ]);
    expect(result.questions).toHaveLength(1);
    expect(result.duplicateCount).toBe(1);
  });

  it('keeps genuinely different questions untouched', () => {
    const result = dedupeGeneratedQuestions([
      { text: 'ما هي عاصمة مصر؟' },
      { text: 'كم عدد سكان القاهرة؟' },
      { text: 'من بنى الأهرامات؟' },
    ]);
    expect(result.questions).toHaveLength(3);
    expect(result.duplicateCount).toBe(0);
  });

  it('leaves blank prompts for validation to reject instead of counting them as repeats', () => {
    const result = dedupeGeneratedQuestions([{ text: '   ' }, { text: '' }, { text: 'سؤال حقيقي؟' }]);
    expect(result.questions).toHaveLength(3);
    expect(result.duplicateCount).toBe(0);
  });

  it('never merges two rows the paper numbered differently', () => {
    // The physiology bank's Q1 and Q22 carry the same stem and different answers; collapsing them
    // returned 64 of 65 and shifted every later row.
    const result = dedupeGeneratedQuestions([
      { text: 'What is the name of the apparatus shown in the figure?', paperNumber: 1 },
      { text: 'What is the name of the apparatus shown in the figure?', paperNumber: 22 },
    ]);
    expect(result.questions).toHaveLength(2);
    expect(result.duplicateCount).toBe(0);
  });

  it('still collapses a repeat carrying the same paper number, or none', () => {
    const result = dedupeGeneratedQuestions([
      { text: 'What is the name of the apparatus shown in the figure?', paperNumber: 1 },
      { text: 'What is the name of the apparatus shown in the figure?', paperNumber: 1 },
      { text: 'What is the name of the apparatus shown in the figure?' },
    ]);
    expect(result.questions).toHaveLength(1);
    expect(result.duplicateCount).toBe(2);
  });

  it('handles empty input', () => {
    expect(dedupeGeneratedQuestions(null)).toEqual({ questions: [], duplicateCount: 0 });
  });
});

describe('normalizeQuestionText', () => {
  it('ignores diacritics, punctuation and case', () => {
    expect(normalizeQuestionText('  What  IS   the capital؟ ')).toBe(normalizeQuestionText('what is the capital'));
    expect(normalizeQuestionText('مَدِينَة')).toBe(normalizeQuestionText('مدينه'));
  });
});
