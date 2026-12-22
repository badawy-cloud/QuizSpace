/**
 * A page cannot yield more questions than it numbers.
 *
 * One page of his paper came back with 91 rows for a page that holds seven questions: the model
 * repeated itself, the gates kept every copy that carried a marked answer, and the draft became
 * 96 rows of which 91 were junk. The page's own numbering is the ceiling, and now that the reader
 * sees numbers the OCR marked up, it is a number we can count.
 *
 * A page whose reading carries no numbering is left alone here: there is nothing to count against,
 * and the re-read is what is supposed to catch that page, not this cap.
 */
import { numberedQuestionLines } from '../../worker/src/extraction/coverageGap';

export interface PageRowCapResult<T> {
  rows: T[];
  /** Rows removed because the page held fewer questions than the model returned. */
  capped: number;
  /** How many questions the page's own numbering holds. Zero means the page could not be counted. */
  pageQuestions: number;
}

export function capRowsToPageNumbering<T>(rows: unknown, pageText: string): PageRowCapResult<T> {
  const list = Array.isArray(rows) ? (rows as T[]) : [];
  const pageQuestions = numberedQuestionLines(String(pageText || '')).length;
  if (pageQuestions > 0 && list.length > pageQuestions) {
    return { rows: list.slice(0, pageQuestions), capped: list.length - pageQuestions, pageQuestions };
  }
  return { rows: list, capped: 0, pageQuestions };
}
