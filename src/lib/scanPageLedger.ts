/**
 * Which pages of a scanned paper this run has already read, and what they produced.
 *
 * A scan is read a page at a time, and there are two loops that can read it: the generator's
 * per-page loop, and the creator's fallback loop that runs when the first one throws. The fallback
 * exists because the primary sometimes fails, so it has to stay - but it used to re-read every page
 * the primary had already produced, and its rows landed in the same draft. p8 came back with
 * twenty-one rows for a twelve-question paper that way: the same page read twice, once by each loop.
 *
 * The rule is per page and decided after the primary has finished that page: a page the primary
 * produced rows for is not read again, and a page it never produced is exactly what the fallback is
 * for. This ledger is how the fallback can tell the difference without asking the primary to hand
 * over a result it may have lost to the exception.
 */

export interface ScanRow {
  text?: string;
  [key: string]: unknown;
}

const runs = new Map<string, Map<number, ScanRow[]>>();

/**
 * One key per user action: the same file in the same run, whether the primary or the fallback asks.
 *
 * Name and size only. The primary path rebuilds the file from its data URL, which gives it a fresh
 * `lastModified`, so a key that included the timestamp would hand the fallback a different key for
 * the same paper - and p8 was read twice again with the ledger in place because of exactly that.
 */
export function scanRunKey(file: { name?: string; size?: number } | null | undefined): string {
  if (!file) return '';
  return `${String(file.name || '')}:${Number(file.size || 0)}`;
}

export function resetScanLedger(runKey: string): void {
  if (runKey) runs.delete(runKey);
}

export function recordScanPage(runKey: string, pageIndex: number, rows: unknown): void {
  if (!runKey || !Number.isInteger(pageIndex) || pageIndex < 0) return;
  const run = runs.get(runKey) || new Map<number, ScanRow[]>();
  run.set(pageIndex, Array.isArray(rows) ? (rows as ScanRow[]) : []);
  runs.set(runKey, run);
}

/** Pages that produced at least one row. A page that was read and produced nothing is not here. */
export function scanPagesWithRows(runKey: string): Set<number> {
  const pages = new Set<number>();
  const run = runs.get(runKey);
  if (!run) return pages;
  run.forEach((rows, index) => { if (rows.length) pages.add(index); });
  return pages;
}

/** Every row the run has produced so far, in page order. */
export function recordedScanRows(runKey: string): ScanRow[] {
  const run = runs.get(runKey);
  if (!run) return [];
  return [...run.keys()].sort((left, right) => left - right).flatMap(index => run.get(index) || []);
}
