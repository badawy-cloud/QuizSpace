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

function stemKey(text: unknown): string {
  return String(text || '')
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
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
    if (stem && stems.has(stem)) continue;
    if (id) ids.add(id);
    if (stem) stems.add(stem);
    target.push(row);
    added += 1;
  }
  return added;
}
