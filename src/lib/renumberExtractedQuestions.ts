/**
 * One set of numbers for a set that was read by two passes.
 *
 * A scan can be read a page at a time by the primary loop and then, for the pages it did not produce,
 * by the fallback loop. Each pass numbers its own rows from one, so the merged draft ran 1,2,3,4,5,
 * then 1,3,4,5,6,1 - eleven rows for a twelve-question paper, with the numbers repeating and skipping.
 * A student reads those numbers, so they have to be one sequence.
 *
 * The paper's own label wins when a row carries one: p8's rows arrive as "١. البّأ غني..." and the
 * label is the paper's order, not the reader's. Rows without a label keep the order they arrived in,
 * after the labelled ones, and the whole set is renumbered 1..N.
 */

const ARABIC_INDIC = '\u0660-\u0669\u06F0-\u06F9';
const LEADING_LABEL = new RegExp(`^\\s*(?:\\(\\s*(\\d{1,3}|[${ARABIC_INDIC}]{1,3})\\s*\\)|(\\d{1,3}|[${ARABIC_INDIC}]{1,3})\\s*[).:\\-\\u2013\\u2014])`, 'u');

function labelNumber(text: unknown): number | null {
  const match = String(text ?? '').match(LEADING_LABEL);
  if (!match) return null;
  const token = match[1] || match[2];
  const latin = token.replace(/[\u0660-\u0669]/g, digit => String('٠١٢٣٤٥٦٧٨٩'.indexOf(digit)))
    .replace(/[\u06F0-\u06F9]/g, digit => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(digit)));
  const value = Number(latin);
  return Number.isFinite(value) && value > 0 ? value : null;
}

export function renumberExtractedQuestions<T extends { text?: unknown; number?: unknown }>(rows: T[] | null | undefined): T[] {
  const list = Array.isArray(rows) ? rows : [];
  const labelled = list
    .map((row, index) => ({ row, index, label: labelNumber((row as any)?.text) }))
    .filter(entry => entry.label !== null)
    .sort((left, right) => (left.label as number) - (right.label as number) || left.index - right.index);
  const unlabelled = list
    .map((row, index) => ({ row, index, label: labelNumber((row as any)?.text) }))
    .filter(entry => entry.label === null);
  return [...labelled, ...unlabelled].map((entry, position) => ({ ...entry.row, number: position + 1 }));
}
