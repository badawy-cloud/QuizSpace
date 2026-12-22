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

/**
 * The state lives on globalThis, not in this module's scope.
 *
 * The bundler emits this module twice: once in the chunk that carries the scan hook, once in the
 * chunk that carries the creator's fallback. Each copy gets its own module scope, so the primary
 * recorded its pages into one copy's Map and the fallback read the other copy's - it always found
 * an empty ledger and read every page of the paper a second time, which is fourteen AI requests
 * where seven do. One key on globalThis is the same object for every copy the bundler emits.
 */
const LEDGER_STATE_KEY = '__quizSpaceScanLedger_v1';

interface ScanLedgerState {
  runs: Map<string, Map<number, ScanRow[]>>;
  pageTexts: Map<string, Map<number, string>>;
}

function ledgerState(): ScanLedgerState {
  const holder = globalThis as unknown as Record<string, ScanLedgerState | undefined>;
  const existing = holder[LEDGER_STATE_KEY];
  if (existing && existing.runs instanceof Map && existing.pageTexts instanceof Map) return existing;
  const created: ScanLedgerState = { runs: new Map(), pageTexts: new Map() };
  holder[LEDGER_STATE_KEY] = created;
  return created;
}

function runsMap(): Map<string, Map<number, ScanRow[]>> {
  return ledgerState().runs;
}

/** The text each page was read from, so a second OCR that splits the paper differently still matches. */
function textsMap(): Map<string, Map<number, string>> {
  return ledgerState().pageTexts;
}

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
  if (!runKey) return;
  runsMap().delete(runKey);
  textsMap().delete(runKey);
}

export function recordScanPage(runKey: string, pageIndex: number, rows: unknown, pageText?: unknown): void {
  if (!runKey || !Number.isInteger(pageIndex) || pageIndex < 0) return;
  const run = runsMap().get(runKey) || new Map<number, ScanRow[]>();
  run.set(pageIndex, Array.isArray(rows) ? (rows as ScanRow[]) : []);
  runsMap().set(runKey, run);
  const text = String(pageText ?? '').trim();
  if (text) {
    const texts = textsMap().get(runKey) || new Map<number, string>();
    texts.set(pageIndex, text);
    textsMap().set(runKey, texts);
  }
}

function words(text: string): Set<string> {
  return new Set(
    String(text || '')
      .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
      .replace(/[\u0623\u0625\u0622]/g, '\u0627')
      .replace(/\u0649/g, '\u064A')
      .replace(/\u0629/g, '\u0647')
      .replace(/[^\p{L}\p{N}]+/gu, ' ')
      .toLowerCase()
      .split(' ')
      .filter(Boolean),
  );
}

/**
 * Whether this page's text has already been read in this run.
 *
 * Page numbers cannot be trusted across two OCR runs: p8 is one page and the primary split it into
 * three parts, so the fallback's part 0 was not the primary's part 0 and every page looked unread -
 * the paper was read twice and came back with garbled copies of two questions ("السكر" for "السعر").
 * The text is what identifies a page, so the text is what is compared.
 */
export function scanPageTextAlreadyRead(runKey: string, pageText: unknown, threshold = 0.6): boolean {
  const text = String(pageText ?? '').trim();
  const texts = textsMap().get(runKey);
  if (!text || !texts || !texts.size) return false;
  const incoming = words(text);
  if (!incoming.size) return false;
  for (const recorded of texts.values()) {
    const existing = words(recorded);
    if (!existing.size) continue;
    let shared = 0;
    incoming.forEach(word => { if (existing.has(word)) shared += 1; });
    if (shared / Math.max(incoming.size, existing.size) >= threshold) return true;
  }
  return false;
}

/** Pages that produced at least one row. A page that was read and produced nothing is not here. */
export function scanPagesWithRows(runKey: string): Set<number> {
  const pages = new Set<number>();
  const run = runsMap().get(runKey);
  if (!run) return pages;
  run.forEach((rows, index) => { if (rows.length) pages.add(index); });
  return pages;
}

/** Every row the run has produced so far, in page order. */
/**
 * TEMP DIAGNOSTIC: every key the ledger holds, with the pages and row counts under it.
 *
 * A run was reading all seven pages twice, and the ledger that exists to stop it was either keyed
 * differently for the second pass or never written for it. This prints the fact instead of guessing:
 * the key the caller computed, and every key the ledger actually holds.
 */
export function ledgerDiagnostics(): string {
  const parts: string[] = [];
  runsMap().forEach((pages, key) => {
    const indices = [...pages.keys()].sort((left, right) => left - right);
    parts.push(`${key}=${indices.length}[${indices.map(index => `${index}:${(pages.get(index) || []).length}`).join(',')}]`);
  });
  return parts.length ? parts.join(' ') : 'empty';
}

export function recordedScanRows(runKey: string): ScanRow[] {
  const run = runsMap().get(runKey);
  if (!run) return [];
  return [...run.keys()].sort((left, right) => left - right).flatMap(index => run.get(index) || []);
}

/** How many rows this run holds for one page. Zero means the page was read and produced nothing. */
export function scanPageRowCount(runKey: string, index: number): number {
  const run = runsMap().get(runKey);
  if (!run) return 0;
  return (run.get(index) || []).length;
}
