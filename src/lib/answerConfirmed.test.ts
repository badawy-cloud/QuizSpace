import { describe, expect, it } from 'vitest';
import { answerIsConfirmed } from './questionReviewState';

const base = {
  id: 'q1',
  number: 1,
  type: 'mcq' as const,
  text: 'سؤال',
  options: ['أ', 'ب', 'ج', 'د'],
  correctIndex: 1,
  correctAnswer: 'ب',
};

describe('answerIsConfirmed', () => {
  it('confirms an answer the document itself marked', () => {
    expect(answerIsConfirmed({ ...base, answerSource: 'marked' })).toBe(true);
    expect(answerIsConfirmed({ ...base, answerSource: 'key' })).toBe(true);
    expect(answerIsConfirmed({ ...base, answerSource: 'key-table' })).toBe(true);
    expect(answerIsConfirmed({ ...base, answerSource: 'font' })).toBe(true);
    expect(answerIsConfirmed({ ...base, answerSource: 'grounded' })).toBe(true);
  });

  it('never confirms a model own word for it', () => {
    // The audit judges each answer against the source text alone, and the owner turned it on so a
    // correct answer can stop asking the student to re-check it.
    expect(answerIsConfirmed({ ...base, answerSource: 'audited' })).toBe(true);
    expect(answerIsConfirmed({ ...base, answerSource: 'audited-corrected' })).toBe(true);
    expect(answerIsConfirmed({ ...base, answerSource: 'reviewed' })).toBe(false);
    expect(answerIsConfirmed({ ...base, answerSource: 'none' })).toBe(false);
    expect(answerIsConfirmed({ ...base })).toBe(false);
  });

  it('never confirms a row flagged for review, whatever its key says', () => {
    expect(answerIsConfirmed({ ...base, answerSource: 'marked', reviewRequired: true })).toBe(false);
    expect(answerIsConfirmed({ ...base, answerSource: 'marked', ocrReview: true })).toBe(false);
    expect(answerIsConfirmed({ ...base, answerSource: 'marked', textUnclear: 'هرمون' })).toBe(false);
    expect(answerIsConfirmed({ ...base, answerSource: 'marked', languageMismatch: 'text' })).toBe(false);
  });

  it('needs an answer that is actually there', () => {
    expect(answerIsConfirmed({ ...base, answerSource: 'marked', correctIndex: -1 })).toBe(false);
    expect(answerIsConfirmed({ ...base, answerSource: 'marked', correctIndex: 3, options: ['أ', 'ب', 'ج', ''] })).toBe(false);
    expect(answerIsConfirmed({ number: 1, type: 'essay', text: 'اشرح', answerSource: 'marked', correctAnswer: '' })).toBe(false);
    expect(answerIsConfirmed({ number: 1, type: 'essay', text: 'اشرح', answerSource: 'marked', correctAnswer: 'نموذج' })).toBe(true);
  });
});
