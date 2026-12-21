import type { Question } from '../types';
import { prepareExtractedQuestion } from './prepareExtractedQuestion';
import { renumberExtractedQuestions } from './renumberExtractedQuestions';

/**
 * The rows a job response becomes in the draft editor.
 *
 * This is its own function so the provenance walk can start where the data really starts - at the
 * job row the worker stored - instead of at `prepareExtractedQuestion`, which is the second hop. The
 * hook used to build these rows inline from a field list, and that is how p2's draft arrived with no
 * `answerSource` at all while the stored job row said `marked` on all fifteen rows: the loss was
 * upstream of every test that walked the path.
 *
 * Every field the worker computed has to survive here: answerSource, reviewRequired, generatedBy,
 * ocrReview, questionShape, languageMismatch, textUnclear - and whatever the answer audit adds next.
 * Spread the row; never list the fields you happen to remember.
 */
export function draftQuestionsFromJob(jobQuestions: unknown): Question[] {
  const rows = Array.isArray(jobQuestions) ? jobQuestions : [];
  // A paper read by two passes arrives numbered twice from one (p8: 1,2,3,4,5 then 1,3,4,5,6,1).
  // The draft the student reads gets one sequence, ordered by the paper's own labels where a row
  // carries one. This is the single mapping from job rows to draft rows, so it belongs here rather
  // than in whichever caller happened to save last.
  return renumberExtractedQuestions(rows.map((row, index) => prepareExtractedQuestion(row, index)));
}
