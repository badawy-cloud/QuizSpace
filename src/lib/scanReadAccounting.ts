/**
 * Which pages a scan run may name as unread, and how many parts it read.
 *
 * The banner told a reader that a 47-question draft came from a file where "0 of 7 parts" were read
 * and every page was unread. Nothing about the reading was wrong: every page returned its questions,
 * and the run simply received no coverage object with them, and the accounting treated "no coverage"
 * as "not read". A page that came back with questions was read, whatever paperwork came with it, and
 * a member who sees their own file described as unread stops trusting the numbers beside it.
 *
 * So the accounting is one function with one rule: rows are the evidence. A page with rows was read;
 * a page with none was not, whether the worker explained it or not. Coverage that failed to arrive is
 * counted separately, because it is a reporting gap and not an unread page.
 */

export interface ScanPageOutcome {
  pageNumber: number;
  /** How many questions this page's response carried. */
  rows: number;
  /** Whether the response brought its own coverage record. */
  hasCoverage: boolean;
}

export interface ScanReadAccounting {
  /** Pages that must be named unread, in page order. */
  unread: number[];
  /** Every page in the file, which is the denominator a reader counts. */
  sectionCount: number;
  /** Pages that returned questions. */
  sectionsProcessed: number;
  /** Pages that returned questions but sent no coverage: a reporting gap, not a reading failure. */
  rowsWithoutCoverage: number;
}

export function scanReadAccounting(input: {
  pageCount: number;
  outcomes: ScanPageOutcome[];
  /** Pages already known to be unread for another reason: blank after a re-read, or a failed request. */
  unreadWithoutOutcome?: number[];
}): ScanReadAccounting {
  const pageCount = Math.max(0, Math.floor(Number(input.pageCount) || 0));
  const outcomes = Array.isArray(input.outcomes) ? input.outcomes : [];
  // Rows come first, because they are the evidence. A page can arrive here already named unread -
  // the re-read step names a page it could not rescue - and still be sent and answered later in the
  // run; on his file all seven pages did exactly that, and the banner said 0 of 7 beside 48 questions.
  // A page that returned rows was read, whoever named it unread before.
  const readPages = new Set<number>();
  let read = 0;
  let rowsWithoutCoverage = 0;
  for (const outcome of outcomes) {
    if (!outcome || !Number.isFinite(outcome.pageNumber)) continue;
    if (outcome.rows > 0) {
      read += 1;
      readPages.add(outcome.pageNumber);
      if (!outcome.hasCoverage) rowsWithoutCoverage += 1;
      continue;
    }
    readPages.delete(outcome.pageNumber);
  }
  const unread = new Set<number>();
  for (const pageNumber of input.unreadWithoutOutcome || []) {
    if (!Number.isFinite(pageNumber)) continue;
    if (readPages.has(pageNumber)) continue;
    unread.add(pageNumber);
  }
  for (const outcome of outcomes) {
    if (!outcome || !Number.isFinite(outcome.pageNumber)) continue;
    if (outcome.rows > 0) continue;
    unread.add(outcome.pageNumber);
  }
  return {
    unread: [...unread].sort((left, right) => left - right),
    sectionCount: pageCount,
    sectionsProcessed: Math.max(0, pageCount - unread.size),
    rowsWithoutCoverage,
  };
}
