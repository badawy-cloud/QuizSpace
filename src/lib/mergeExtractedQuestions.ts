/**
 * One question lands once.
 *
 * A scan is read a page at a time and the pages are merged in the browser, so the same question can
 * arrive from two pages, or twice from one page that was retried. The worker dedupes inside a single
 * request; nothing deduped across requests, and dr. Mona's paper came back with one question five
 * times over.
 *
 * A row is a repeat when it carries the same id, or when its stem is the same after normalisation.
 * The first row wins: it is the one the person has already seen in the editor.
 */

/**
 * The stem without the paper's own question label.
 *
 * p5's second page was read twice and came back as "A fixed cost changes with the level of output…"
 * and "XI. A fixed cost changes with the level of output…": the same statement, once with its Roman
 * numeral still on the front. Two rows for one question, with different answer indexes, is worse than
 * a duplicate - a student sees the same statement marked twice, two different ways, and cannot tell
 * which the paper meant. The label is not part of the question.
 */
function stripQuestionLabel(text: string): string {
  // One rule for every label the corpus has produced so far: Latin digits, Arabic-Indic and
  // Arabic-Indic-extended digits, a bracketed number, a bracketed letter, and a Roman numeral, each
  // with . ) : - or a dash. p8's scan came back twice, once with "١." on the front of every stem and
  // once without, and this function only knew Latin digits, so ten questions landed twice.
  return String(text || '').replace(
    /^\s*(?:q\s*)?(?:\(\s*(?:\d{1,3}|[\u0660-\u0669\u06F0-\u06F9]{1,3}|[ivxlcdm]{1,6}|[A-Za-z\u0621-\u064A])\s*\)|(?:\d{1,3}|[\u0660-\u0669\u06F0-\u06F9]{1,3}|[ivxlcdm]{1,6})\s*[).:\-\u2013\u2014])\s*/iu,
    '',
  );
}

function stemKey(text: unknown): string {
  return stripQuestionLabel(String(text || ''))
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * How much two stems have in common, 0 to 1, on the words they are made of.
 *
 * A second read of the same page rarely reproduces the stem character for character: p8's two reads
 * gave "البّأ غني بشكل أساسي بأي مكون؟" and "اللبأ غني بشكل أساسي بأي مكون؟", one letter apart after
 * OCR. Exact matching cannot see that they are one question, and the paper supports exactly one.
 */
function stemOverlap(left: string, right: string): number {
  const a = new Set(stemKey(left).split(' ').filter(Boolean));
  const b = new Set(stemKey(right).split(' ').filter(Boolean));
  if (!a.size || !b.size) return 0;
  let shared = 0;
  a.forEach(word => { if (b.has(word)) shared += 1; });
  return shared / Math.max(a.size, b.size);
}

/** Two rows carry the same question number and read as the same statement. */
const SAME_QUESTION_OVERLAP = 0.6;
/** The same statement read twice, whatever number each read gave it. */
const SAME_STEM_OVERLAP = 0.8;

/** Answers the file itself supports. A row carrying one of these outranks a model's reading. */
const FILE_SOURCED = new Set(['marked', 'font', 'label', 'key', 'key-table', 'grounded']);

function answerRank(row: MergeableRow): number {
  return FILE_SOURCED.has(String(row?.answerSource || '')) ? 1 : 0;
}

/**
 * Two rows the paper numbered differently are two questions, however alike their stems.
 *
 * The physiology bank asks "What is the name of the apparatus shown in the figure?" at Q1 and
 * Q22, "What is the name of the instrument…" at Q25 and "…counting chamber…" at Q37: stem identity
 * and stem overlap merged all four pairs and the merge returned 61 of the paper's 65. A row with
 * no paper number can still be a repeat of a numbered one; two different paper numbers cannot.
 */
function differentPaperNumbers(left: MergeableRow, right: MergeableRow): boolean {
  if (left?.paperSection && right?.paperSection && left.paperSection !== right.paperSection) return true;
  // Badge-identified rows carry the paper's number as badgeNumber too; either is the paper's own.
  const a = Number(left?.paperNumber ?? left?.badgeNumber);
  const b = Number(right?.paperNumber ?? right?.badgeNumber);
  return Number.isInteger(a) && a > 0 && Number.isInteger(b) && b > 0 && a !== b;
}

export interface MergeableRow {
  id?: string;
  text?: string;
  [key: string]: any;
}


/**
 * Which of two readings of the same question to keep.
 *
 * The rows can differ in quality: p8's second pass returned the elasticity question with no choices
 * and flagged, while the first pass had it with all four. Keeping whichever arrived first put the
 * empty row in the editor and the complete one nowhere. More usable choices wins, then a file-sourced
 * answer, then the row already held.
 */
function betterRow<T extends MergeableRow>(previous: T, incoming: T): T {
  const usable = (row: MergeableRow) => (Array.isArray(row?.options) ? row.options.filter(option => String(option ?? '').trim()).length : 0);
  if (usable(incoming) > usable(previous)) {
    return {
      ...previous,
      ...incoming,
      id: previous.id || incoming.id,
      number: previous.number ?? incoming.number,
      reviewRequired: incoming.reviewRequired === true,
    } as T;
  }
  if (answerRank(incoming) > answerRank(previous)) {
    return {
      ...previous,
      correctIndex: incoming.correctIndex,
      correctAnswer: incoming.correctAnswer,
      answerSource: incoming.answerSource,
      reviewRequired: previous.reviewRequired === true || incoming.reviewRequired === true,
    } as T;
  }
  return previous;
}

/**
 * Append the rows that are new, in order, and return how many were added.
 *
 * Mutates `target` because both call sites merge into an accumulator they already hold.
 */
export function mergeExtractedRows<T extends MergeableRow>(target: T[], rows: unknown): number {
  if (!Array.isArray(target)) return 0;
  const ids = new Set(target.map(row => row?.id).filter(Boolean) as string[]);
  const stems = new Set(target.map(row => stemKey(row?.text)).filter(Boolean));
  let added = 0;
  for (const raw of Array.isArray(rows) ? rows : []) {
    const row = raw as T;
    if (!row || typeof row !== 'object') continue;
    const id = row.id ? String(row.id) : '';
    const stem = stemKey(row.text);
    if (id && ids.has(id)) continue;
    if (stem && stems.has(stem)) {
      // The same question twice. Keep one row, and keep the answer the file supports: a model's
      // reading must never overwrite a mark or a key, and when both are model answers the first one
      // stays and the row keeps its review flag. A row the paper numbered differently from every
      // row carrying this stem is not the same question, so it falls through and lands as its own.
      const at = target.findIndex(existing => stemKey(existing?.text) === stem && !differentPaperNumbers(existing, row));
      if (at >= 0) {
        target[at] = betterRow(target[at], row);
        continue;
      }
    }
    // A second read of a page the run already has: the same question number and a stem that reads as
    // the same statement. A retry must replace what it retried, never add a second copy of it. Two
    // pages that both number from one are still told apart by the stem, which is why the number alone
    // is not enough.
    // A second read of the same page often renumbers from one, so the number alone cannot be trusted
    // to pair the two rows: p8's second pass came back as 13, 20, 23 and 24 against the first pass's
    // 1, 8, 11 and 12. A stem that reads as the same statement is the stronger signal, and it is used
    // on its own at a higher bar; the number still pairs rows whose wording drifted more.
    const sameStem = target.findIndex(existing => !differentPaperNumbers(existing, row)
      && stemOverlap(existing?.text, row.text) >= SAME_STEM_OVERLAP);
    if (sameStem >= 0) {
      target[sameStem] = betterRow(target[sameStem], row);
      continue;
    }
    const number = Number(row.number);
    if (Number.isInteger(number) && number > 0) {
      const at = target.findIndex(existing => !differentPaperNumbers(existing, row)
        && Number(existing?.number) === number && stemOverlap(existing?.text, row.text) >= SAME_QUESTION_OVERLAP);
      if (at >= 0) {
        target[at] = betterRow(target[at], row);
        continue;
      }
    }
    if (id) ids.add(id);
    if (stem) stems.add(stem);
    target.push(row);
    added += 1;
  }
  return added;
}
