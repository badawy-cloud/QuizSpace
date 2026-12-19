import { describe, expect, it } from 'vitest';
import { questionReviewFlags, REVIEW_FLAG_LABELS, summariseReview } from './questionReviewState';
import type { GeneratedQuestion } from '../types';

const base: GeneratedQuestion = { text: 'سؤال', type: 'mcq', options: ['أ', 'ب'], correctIndex: 0 };

describe('questionReviewFlags', () => {
  it('says nothing when the row is clean', () => {
    expect(questionReviewFlags(base)).toEqual([]);
  });

  it('names the key table as the source and keeps it out of the review count', () => {
    expect(questionReviewFlags({ ...base, answerSource: 'key-table' })).toEqual(['key-from-table']);
  });

  it('counts a row with no key as needing review', () => {
    expect(questionReviewFlags({ ...base, answerSource: 'none' })).toEqual(['no-key', 'needs-review']);
  });

  it('keeps a row the extractor already flagged, even when a key exists', () => {
    expect(questionReviewFlags({ ...base, answerSource: 'marked', reviewRequired: true })).toEqual(['needs-review', 'key-from-mark']);
  });

  it('reports the statement shape and a language mismatch', () => {
    expect(questionReviewFlags({ ...base, questionShape: 'statement', languageMismatch: 'options' })).toEqual(['statement', 'language']);
  });

  it('treats a blank language mismatch as no mismatch', () => {
    expect(questionReviewFlags({ ...base, languageMismatch: '  ' })).toEqual([]);
  });

  it('sends a row with unclear text to review, and names the state', () => {
    expect(questionReviewFlags({ ...base, textUnclear: 'كوبي → كوكب' })).toEqual(['unclear', 'needs-review']);
    expect(REVIEW_FLAG_LABELS.unclear.ar).toContain('النص مش واضح');
  });

  it('adds nothing to a clean row', () => {
    expect(questionReviewFlags({ ...base, answerSource: 'marked' })).toEqual(['key-from-mark']);
  });

  it('never repeats a flag', () => {
    expect(questionReviewFlags({ ...base, answerSource: 'none', reviewRequired: true })).toEqual(['needs-review', 'no-key']);
  });
});

describe('summariseReview', () => {
  it('counts each state across a mixed run', () => {
    const questions: GeneratedQuestion[] = [
      { ...base, answerSource: 'key-table' },
      { ...base, answerSource: 'marked' },
      { ...base, answerSource: 'none' },
      { ...base, questionShape: 'statement', languageMismatch: 'text' },
      { text: 'اشرح', type: 'essay', correctAnswer: 'نموذج الإجابة', answerSource: 'marked' },
    ];
    expect(summariseReview(questions)).toEqual({
      total: 5,
      needsReview: 1,
      noKey: 1,
      fromKeyTable: 1,
      statements: 1,
      languageMismatch: 1,
      unclear: 0,
      essays: 1,
    });
  });

  it('handles an empty run', () => {
    expect(summariseReview([]).total).toBe(0);
  });
});

describe('REVIEW_FLAG_LABELS', () => {
  it('has Arabic and English wording for every flag', () => {
    for (const labels of Object.values(REVIEW_FLAG_LABELS)) {
      expect(labels.ar.length).toBeGreaterThan(0);
      expect(labels.en.length).toBeGreaterThan(0);
    }
  });
});
