// @vitest-environment jsdom
/**
 * The provenance must survive every hop, not just the first one.
 *
 * This test exists because the same bug shipped three times: the worker computed something true, a
 * later mapping rebuilt the row from a field list, and the field died. The line builder dropped the
 * size and position that the typography heading reader needed; prepareExtractedQuestion's
 * predecessor dropped answerSource into the draft; sanitizeQuestionsForSave's predecessor dropped it
 * again into the preview, so a paper whose key was read from the file showed "engine answer" on all
 * sixteen rows.
 *
 * If someone adds a fourth mapping and lists fields instead of spreading the row, this test fails
 * where the unit tests would still pass.
 */
import { describe, expect, it, beforeEach } from 'vitest';
import { prepareExtractedQuestion } from './prepareExtractedQuestion';
import { saveExtractedQuizDraft, loadExtractedQuizDraft } from './quizCreatorDraft';
import { sanitizeQuestionsForSave } from './sanitizeQuestionsForSave';
import { answerProvenance } from './questionReviewState';

// What the worker returns for a row whose answer it read from the paper's own key table.
const workerRow = {
  number: 1,
  type: 'mcq',
  text: 'ما هي أكبر بحيرة صناعية في مصر؟',
  options: ['بحيرة ناصر', 'بحيرة قارون', 'بحيرة المنزلة', 'بحيرة البردويل'],
  correctIndex: 0,
  correctAnswer: 'بحيرة ناصر',
  explanation: '',
  answerSource: 'key-table',
  reviewRequired: false,
  generatedBy: 'key-table',
  ocrReview: false,
};

describe('answer provenance survives the whole path', () => {
  beforeEach(() => {
    window.localStorage.clear();
  });

  it('keeps the source and the review flag from the worker result to the saved row', () => {
    // hop 1: worker result -> editor question
    const prepared = prepareExtractedQuestion(workerRow, 0);
    expect(prepared.answerSource).toBe('key-table');
    expect(prepared.reviewRequired).toBe(false);
    expect(answerProvenance(prepared)).toBe('confirmed');

    // hop 2: editor question -> saved draft -> back out again
    const saved = saveExtractedQuizDraft({
      ownerId: 'qa-user',
      title: 'اختبار',
      description: '',
      category: 'عام',
      timeLimit: 10,
      questions: [prepared],
      fileName: 'paper.pdf',
      fileType: 'pdf',
    });
    expect(saved).toBe(true);
    const draft = loadExtractedQuizDraft('qa-user');
    expect(draft).not.toBeNull();
    const fromDraft = draft!.questions[0];
    expect(fromDraft.answerSource).toBe('key-table');
    expect(fromDraft.reviewRequired).toBe(false);

    // hop 3: draft -> the rows the preview modal and the save both read
    const previewRows = sanitizeQuestionsForSave(draft!.questions);
    expect(previewRows).toHaveLength(1);
    expect(previewRows[0].answerSource).toBe('key-table');
    expect(previewRows[0].reviewRequired).toBe(false);
    expect((previewRows[0] as any).generatedBy).toBe('key-table');
    expect(previewRows[0].correctIndex).toBe(0);
    expect(answerProvenance(previewRows[0])).toBe('confirmed');
  });

  it('keeps a model answer marked as a model answer all the way to the badge', () => {
    const prepared = prepareExtractedQuestion({ ...workerRow, answerSource: 'reviewed', reviewRequired: false, generatedBy: 'audit' }, 0);
    const previewRows = sanitizeQuestionsForSave([prepared]);
    expect(previewRows[0].answerSource).toBe('reviewed');
    expect(previewRows[0].reviewRequired).toBe(false);
    expect(answerProvenance(previewRows[0])).toBe('model');
  });

  it('keeps the review flag itself, whatever the answer source says', () => {
    const prepared = prepareExtractedQuestion({ ...workerRow, reviewRequired: true }, 0);
    const previewRows = sanitizeQuestionsForSave([prepared]);
    expect(previewRows[0].answerSource).toBe('key-table');
    expect(previewRows[0].reviewRequired).toBe(true);
    expect(answerProvenance(previewRows[0])).not.toBe('confirmed');
  });

  it('does not invent a confirmed answer when the worker sent no source', () => {
    const prepared = prepareExtractedQuestion({ ...workerRow, answerSource: undefined, reviewRequired: undefined, generatedBy: undefined }, 0);
    const previewRows = sanitizeQuestionsForSave([prepared]);
    expect(previewRows[0].answerSource).toBeUndefined();
    expect(answerProvenance(previewRows[0])).not.toBe('confirmed');
  });
});
