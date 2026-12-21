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
  return text.replace(/^\s*(?:q\s*)?(?:\d{1,3}|[ivx]{1,4})\s*[\)\.\-:]\s+/i, '');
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

/** Answers the file itself supports. A row carrying one of these outranks a model's reading. */
const FILE_SOURCED = new Set(['marked', 'font', 'label', 'key', 'key-table', 'grounded']);

function answerRank(row: MergeableRow): number {
  return FILE_SOURCED.has(String(row?.answerSource || '')) ? 1 : 0;
}

export interface MergeableRow {
  id?: string;
  text?: string;
  [key: string]: any;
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
      // stays and the row keeps its review flag.
      const at = target.findIndex(existing => stemKey(existing?.text) === stem);
      if (at >= 0 && answerRank(row) > answerRank(target[at])) {
        const previous = target[at];
        target[at] = {
          ...previous,
          correctIndex: row.correctIndex,
          correctAnswer: row.correctAnswer,
          answerSource: row.answerSource,
          reviewRequired: previous.reviewRequired === true || row.reviewRequired === true,
        };
      }
      continue;
    }
    if (id) ids.add(id);
    if (stem) stems.add(stem);
    target.push(row);
    added += 1;
  }
  return added;
}
