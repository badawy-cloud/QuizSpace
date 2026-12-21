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
import { draftQuestionsFromJob } from './draftQuestionsFromJob';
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
  questionShape: 'statement',
  languageMismatch: '',
  textUnclear: '',
};

describe('answer provenance survives the whole path', () => {
  beforeEach(() => {
    window.localStorage.clear();
  });

  it('keeps the source and the review flag from the worker result to the saved row', () => {
    // hop 1: the job row the worker stored -> the draft's editor questions
    const prepared = draftQuestionsFromJob([workerRow])[0];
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
    // Every field the worker computed, asserted at the end of the path rather than at the start.
    expect(previewRows[0].ocrReview).toBe(false);
    expect((previewRows[0] as any).questionShape).toBe('statement');
  });

  it('keeps a model answer marked as a model answer all the way to the badge', () => {
    const prepared = draftQuestionsFromJob([{ ...workerRow, answerSource: 'reviewed', reviewRequired: false, generatedBy: 'audit' }])[0];
    const previewRows = sanitizeQuestionsForSave([prepared]);
    expect(previewRows[0].answerSource).toBe('reviewed');
    expect(previewRows[0].reviewRequired).toBe(false);
    expect(answerProvenance(previewRows[0])).toBe('model');
  });

  it('keeps the review flag itself, whatever the answer source says', () => {
    const prepared = draftQuestionsFromJob([{ ...workerRow, reviewRequired: true }])[0];
    const previewRows = sanitizeQuestionsForSave([prepared]);
    expect(previewRows[0].answerSource).toBe('key-table');
    expect(previewRows[0].reviewRequired).toBe(true);
    expect(answerProvenance(previewRows[0])).not.toBe('confirmed');
  });

  it('does not invent a confirmed answer when the worker sent no source', () => {
    const prepared = draftQuestionsFromJob([{ ...workerRow, answerSource: undefined, reviewRequired: undefined, generatedBy: undefined }])[0];
    const previewRows = sanitizeQuestionsForSave([prepared]);
    expect(previewRows[0].answerSource).toBeUndefined();
    expect(answerProvenance(previewRows[0])).not.toBe('confirmed');
  });
});

describe('a draft built from a job that was read twice', () => {
  it('gives the draft one sequence of numbers', () => {
    const rows = [
      { number: 1, text: '١. اللبأ غني بشكل أساسي بأي مكون؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
      { number: 2, text: '٢. أي من هذه الحيوانات مبيض مستحث؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 2 },
      { number: 1, text: '٦. أي هرمون يحفز عملية التبويض في الأبقار؟', options: ['أ', 'ب', 'ج', 'د'], correctIndex: 1 },
    ];
    const draft = draftQuestionsFromJob(rows);
    expect(draft.map(question => question.number)).toEqual([1, 2, 3]);
    expect(draft[2].text).toContain('أي هرمون');
  });
});
