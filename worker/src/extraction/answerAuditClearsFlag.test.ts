import { describe, expect, it } from 'vitest';
import { applyAuditVerdicts } from './answerAudit';

/**
 * The audit's verdict has to reach the badge, or turning it on buys nothing.
 *
 * The scan path marks every row `reviewRequired: true` and `ocrReview: true` before anyone sees it, so
 * a scanned paper shows "engine answer / needs review" on every row however right the answers are. A
 * confirmed verdict now clears both flags, a correction clears them and says the file corrected it, and
 * a row the auditor could not confirm keeps them.
 */
const rows = [
  { text: 'Q1', type: 'mcq', options: ['a', 'b', 'c', 'd'], correctIndex: 0, correctAnswer: 'a', answerSource: 'marked', reviewRequired: true, ocrReview: true },
  { text: 'Q2', type: 'mcq', options: ['a', 'b', 'c', 'd'], correctIndex: 0, correctAnswer: 'a', answerSource: 'marked', reviewRequired: true, ocrReview: true },
  { text: 'Q3', type: 'mcq', options: ['a', 'b', 'c', 'd'], correctIndex: 0, correctAnswer: 'a', answerSource: 'marked', reviewRequired: true, ocrReview: true },
];

describe('an audit verdict reaches the badge', () => {
  it('clears the blanket review flag when it confirms', () => {
    const outcome = applyAuditVerdicts(rows, [{ id: 1, verdict: 'correct' } as any]);
    expect(outcome.confirmed).toBe(1);
    expect(outcome.questions[0].reviewRequired).toBe(false);
    expect(outcome.questions[0].ocrReview).toBe(false);
    expect(outcome.questions[0].answerSource).toBe('marked');
  });

  it('clears it and names the correction when it moves the answer', () => {
    const outcome = applyAuditVerdicts(rows, [{ id: 2, verdict: 'wrong', correctIndex: 2 } as any]);
    expect(outcome.corrected).toBe(1);
    expect(outcome.questions[1].correctIndex).toBe(2);
    expect(outcome.questions[1].answerSource).toBe('audited-corrected');
    expect(outcome.questions[1].reviewRequired).toBe(false);
  });

  it('leaves a row it cannot confirm flagged when it cannot simply drop it', () => {
    // Every row unconfirmable: the audit cannot drop them all, so it keeps them and asks for a person.
    const outcome = applyAuditVerdicts(rows, [
      { id: 1, verdict: 'unclear' } as any,
      { id: 2, verdict: 'unclear' } as any,
      { id: 3, verdict: 'unclear' } as any,
    ]);
    expect(outcome.questions).toHaveLength(3);
    expect(outcome.questions.every(row => row.reviewRequired === true)).toBe(true);
    expect(outcome.questions.every(row => row.ocrReview === true)).toBe(true);
  });
});
