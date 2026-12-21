/** Written between the columns of a two-column page so the reader restarts its numbering there. */
export const COLUMN_BREAK = '--- عمود جديد ---';

export interface ColumnLine {
  text: string;
  x?: number;
  right?: number;
}

/**
 * Read a two-column page the way a person does: the left column down, then the right column down.
 *
 * A PDF stores text in drawing order, and on a two-column sheet that order alternates between the
 * columns line by line, so every stem was cut in half and paired with a question from the other column.
 * The columns are found by where the lines sit, not by guessing: a clear empty band down the middle of
 * the page with text on both sides of it. A page without that band is left exactly as it was.
 *
 * Pure, and shared by both readers: the worker's text layer and the browser's PDF reader. p4 was read
 * by the browser, so a fix in the worker alone changed nothing on the page the student actually sees.
 */
export function readColumns<T extends ColumnLine>(lines: T[]): { lines: T[]; columns: number } {
  const placed = lines
    .map((line, index) => ({ line, index, left: line.x, right: line.right }))
    .filter(entry => typeof entry.left === 'number' && typeof entry.right === 'number') as Array<{ line: T; index: number; left: number; right: number }>;
  if (placed.length < 8) return { lines, columns: 1 };
  const widest = Math.max(...placed.map(entry => entry.right));
  const leftEdge = Math.min(...placed.map(entry => entry.left));
  const middle = leftEdge + (widest - leftEdge) / 2;
  const tolerance = (widest - leftEdge) * 0.02;
  const left = placed.filter(entry => entry.right <= middle + tolerance);
  const right = placed.filter(entry => entry.left >= middle - tolerance);
  if (left.length < 3 || right.length < 3 || left.length + right.length < placed.length * 0.9) {
    return { lines, columns: 1 };
  }
  const byOrder = (a: { index: number }, b: { index: number }) => a.index - b.index;
  // A line that crosses the middle - a long stem, a heading - belongs to the column it starts in. Putting
  // it in a bucket of its own moved it to the end of the page, which cut the first left-column question
  // in half and left its tail as a question of its own ("1. ruminant stomach?").
  const columnOf = (entry: { left: number; right: number }) => (entry.left < middle ? 'left' : 'right');
  const leftLines = placed.filter(entry => columnOf(entry) === 'left').sort(byOrder).map(entry => entry.line);
  const rightLines = placed.filter(entry => columnOf(entry) === 'right').sort(byOrder).map(entry => entry.line);
  const spanning = lines.filter(line => !leftLines.includes(line) && !rightLines.includes(line));
  const breakLine = { text: COLUMN_BREAK, bold: false } as unknown as T;
  return { lines: [...leftLines, breakLine, ...rightLines, ...spanning], columns: 2 };
}

/**
 * Every marker this codebase inserts into a document's text, in one list.
 *
 * The rule: our plumbing never travels in a prompt. A marker exists so a reader can restart at a column
 * boundary; a model handed the same text will treat the marker as content - p4 came back with
 * "--- عمود جديد ---" as one of its questions. Anything added here is stripped from every prompt, and
 * the test below fails if a new marker is added without being listed.
 */
export const INTERNAL_MARKERS = [COLUMN_BREAK] as const;

/** The text a model may see: ours removed, the paper's left alone. */
export function stripInternalMarkers(text: string): string {
  const value = String(text ?? '');
  if (!value) return value;
  return value
    .split(/\r?\n/)
    .filter(line => !INTERNAL_MARKERS.includes(line.trim() as (typeof INTERNAL_MARKERS)[number]))
    .join('\n');
}
