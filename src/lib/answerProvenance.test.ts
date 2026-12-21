import { describe, expect, it } from 'vitest';
import { prepareExtractedQuestion } from './prepareExtractedQuestion';
import { answerProvenance, answerIsConfirmed } from './questionReviewState';

/** The rows the worker sends for p3, which is the paper that showed the badge was lying. */
const keyRow = {
  number: 1,
  type: 'mcq',
  text: 'أي من هذه البنود يعد تكلفة ثابتة للمزرعة في الأجل القصير؟',
  options: ['العلف', 'اللقاح', 'إيجار الأرض', 'الوقود'],
  correctIndex: 2,
  correctAnswer: 'إيجار الأرض',
  answerSource: 'key',
  reviewRequired: false,
  generatedBy: 'analyser/text-layer',
};

describe('the provenance of an extracted answer', () => {
  it('keeps answerSource, reviewRequired and generatedBy on the way into the editor', () => {
    const prepared = prepareExtractedQuestion(keyRow, 0);
    expect(prepared.answerSource).toBe('key');
    expect(prepared.reviewRequired).toBe(false);
    expect((prepared as any).generatedBy).toBe('analyser/text-layer');
    expect(prepared.correctIndex).toBe(2);
  });

  it('calls a key-sourced answer confirmed and gives it no review badge', () => {
    const prepared = prepareExtractedQuestion(keyRow, 0);
    expect(answerProvenance(prepared)).toBe('confirmed');
    expect(answerIsConfirmed(prepared)).toBe(true);
  });

  it('calls a model answer with no evidence from the file a model answer, not a confirmed one', () => {
    const prepared = prepareExtractedQuestion({ ...keyRow, answerSource: 'reviewed' }, 0);
    expect(answerProvenance(prepared)).toBe('model');
    expect(answerIsConfirmed(prepared)).toBe(false);
  });

  it('calls a row with no answer at all unconfirmed', () => {
    const prepared = prepareExtractedQuestion({ ...keyRow, correctIndex: -1, correctAnswer: '', answerSource: undefined }, 0);
    expect(answerProvenance(prepared)).toBe('unconfirmed');
  });

  it('never calls a row flagged for review confirmed, whatever its source says', () => {
    const prepared = prepareExtractedQuestion({ ...keyRow, reviewRequired: true }, 0);
    expect(answerProvenance(prepared)).not.toBe('confirmed');
  });

  it('does not invent provenance a row never carried', () => {
    const prepared = prepareExtractedQuestion({ ...keyRow, answerSource: undefined, reviewRequired: undefined, generatedBy: undefined }, 0);
    expect(prepared.answerSource).toBeUndefined();
    expect(prepared.reviewRequired).toBe(false);
    expect(answerProvenance(prepared)).toBe('model');
  });
});
