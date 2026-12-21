import type { Question } from '../types';
import { prepareExtractedQuestion } from './prepareExtractedQuestion';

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
  return rows.map((row, index) => prepareExtractedQuestion(row, index));
}
