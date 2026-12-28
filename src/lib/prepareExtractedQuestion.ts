import type { Question } from '../types';

/**
 * One extracted row, ready for the editor - with where its answer came from still attached.
 *
 * The row used to be rebuilt from a fixed list of fields (id, number, type, text, options,
 * correctIndex, correctAnswer, explanation, imageUrl), which silently dropped the provenance the
 * worker had just computed. Every answer then looked alike on screen: a row read from the paper's own
 * key table and a row the model guessed were both shown as "needs review", so the badge told a
 * student to re-check sixteen answers that were right - and nothing distinguished the one answer they
 * should actually check.
 */
export function prepareExtractedQuestion(raw: any, index: number, stamp = Date.now()): Question {
  const isEnglish = !/[\u0600-\u06FF]/.test(raw?.text || '');
  const type = raw?.type === 'tf' ? 'tf' : raw?.type === 'essay' ? 'essay' : 'mcq';
  const question: Question = {
    id: raw?.id || `q-gen-${index}-${stamp}`,
    number: raw?.number || (index + 1),
    type,
    text: raw?.text || '',
    options: type === 'tf'
      ? (isEnglish ? ['True', 'False'] : ['صح', 'خطأ'])
      : type === 'essay' ? [] : (raw?.options || ['', '', '', '']),
    correctIndex: typeof raw?.correctIndex === 'number' ? raw.correctIndex : -1,
    correctAnswer: raw?.correctAnswer || '',
    explanation: raw?.explanation || '',
    imageUrl: typeof raw?.imageUrl === 'string' ? raw.imageUrl.trim() : '',
  };
  // The provenance, kept as the worker sent it. Absent means absent: a row with no answerSource is
  // unconfirmed, which is the honest reading, not a default to "confirmed".
  if (raw?.answerSource) question.answerSource = raw.answerSource;
  // Written as a boolean, not left out: a draft that says reviewRequired: false tells the next reader
  // the row was checked, where a missing field says nothing at all.
  question.reviewRequired = raw?.reviewRequired === true;
  if (raw?.generatedBy) (question as any).generatedBy = raw.generatedBy;
  if (raw?.questionShape === 'statement') question.questionShape = 'statement';
  if (typeof raw?.languageMismatch === 'string' && raw.languageMismatch.trim()) question.languageMismatch = raw.languageMismatch;
  if (typeof raw?.textUnclear === 'string' && raw.textUnclear.trim()) question.textUnclear = raw.textUnclear;
  question.ocrReview = raw?.ocrReview === true;
  // The paper's own number, kept for the same reason as the provenance: a later merge that cannot
  // see it treats two differently-numbered rows with one stem as a repeat and deletes one.
  const paperNumber = Number(raw?.paperNumber);
  if (Number.isInteger(paperNumber) && paperNumber > 0) question.paperNumber = paperNumber;
  if (typeof raw?.paperSection === 'string' && raw.paperSection.trim()) question.paperSection = raw.paperSection.trim();
  return question;
}
