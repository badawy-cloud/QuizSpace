/**
 * The answer key a sheet prints in its own table, read as its own image.
 *
 * Page 7 of his paper ends with a five-pair grid - question number and answer letter, 1 to 50 - and
 * the page reading stops at the heading "مفتاح الإجابات السريع" without a single row of the table.
 * The reader summarised a page that holds seven cards and a fifty-row grid, and the grid, which is
 * the paper's own answer for every question, was the part it dropped. The route already parses such
 * a table and uses it to fill and to check keys; it had nothing to parse.
 *
 * So when a reading names an answer key but carries no table, the band below the questions is read
 * on its own. A grid alone is a small, regular image, and a reader given only the grid transcribes
 * rows instead of summarising a page.
 */
import { parseAnswerKeyTable } from '../../worker/src/transcriptionAnswerKey';
import { stripPageMarkers } from './scanPageReread';

/** The headings a sheet prints above its own key, in either script. */
const KEY_HEADING = /(?:answer\s*key|key\s*to\s*answers|answers?\s*key|مفتاح\s*الإجابات|مفتاح\s*الإجابة|الإجابات\s*الصحيحة|نموذج\s*الإجابات)/iu;

/** Where the band starts, as a fraction of the page height. The grid sits under the last card. */
export const ANSWER_KEY_BAND_FROM = 0.4;

/**
 * Whether this page needs its answer-key band read.
 *
 * Only when the reading mentions a key and the text it already holds is not a table: a page whose
 * reading carries a dense table needs nothing, and a page with no key heading has no band to read.
 */
export function needsAnswerKeyBand(pageText: string): boolean {
  const text = String(pageText || '');
  if (!KEY_HEADING.test(text)) return false;
  return parseAnswerKeyTable(text) === null;
}

/**
 * The band's cells as plain pairs.
 *
 * The reader draws a table with pipes ("| 1 | أ | 11 | د |"), and the route's table parser reads a
 * number and a letter only when nothing but a separator sits between them, so a piped grid parses as
 * no grid at all. The borders carry nothing the pairs do not.
 */
export function normalizeBandText(bandText: string): string {
  return String(bandText || '')
    .split(/\r?\n/)
    .map(line => line.replace(/[|│┃¦]/g, ' ').replace(/\s+/g, ' ').trim())
    .filter(Boolean)
    .join('\n')
    .trim();
}

/**
 * The page's reading with the band's rows appended.
 *
 * The heading goes in front of the band text so the route's parser reads the appended rows as the
 * table it is looking for, whatever order the band came back in.
 */
export function appendAnswerKeyBand(pageText: string, bandText: string): string {
  const page = String(pageText || '').trim();
  const band = normalizeBandText(bandText);
  if (!band) return page;
  const heading = KEY_HEADING.exec(page)?.[0] || 'مفتاح الإجابات';
  return `${page}\n\n${heading}\n${band}`;
}

export interface AnswerKeyBandRead {
  pageNumber: number;
  /** Characters the band's own reading came back with. */
  chars: number;
  /** Whether the band made a table the route will parse. A band that does not is dropped. */
  parsed: boolean;
}

export interface AnswerKeyBandResult {
  /** The readings to send, in page order, with a band appended where one was read. */
  pages: string[];
  /** Page numbers whose band was read. */
  read: number[];
  /** What each band read actually came back with, for the run's own record. */
  bands: AnswerKeyBandRead[];
}

/**
 * Reads the answer-key band of the pages that need it, and appends its rows to their reading.
 *
 * One band per page at most, so a paper costs one extra image read for its whole key rather than one
 * per question. A band that does not parse as a table leaves the page as it was: the questions are
 * still worth sending, and the route fills their keys by itself as it did before.
 */
export async function readAnswerKeyBands(input: {
  pages: string[];
  pageNumbers: number[];
  readPageBand: (pageNumber: number) => Promise<string>;
  onRead?: (pageNumber: number) => void;
}): Promise<AnswerKeyBandResult> {
  const pages = Array.isArray(input.pages) ? [...input.pages] : [];
  const read: number[] = [];
  const bands: AnswerKeyBandRead[] = [];
  for (let index = 0; index < pages.length; index += 1) {
    if (!needsAnswerKeyBand(pages[index])) continue;
    const pageNumber = input.pageNumbers[index] || index + 1;
    input.onRead?.(pageNumber);
    let bandText = '';
    try {
      bandText = stripPageMarkers(String((await input.readPageBand(pageNumber)) || ''));
    } catch {
      bandText = '';
    }
    read.push(pageNumber);
    if (!bandText) {
      bands.push({ pageNumber, chars: 0, parsed: false });
      continue;
    }
    const combined = appendAnswerKeyBand(pages[index], bandText);
    const parsed = Boolean(parseAnswerKeyTable(combined));
    if (parsed) pages[index] = combined;
    bands.push({ pageNumber, chars: bandText.length, parsed });
  }
  return { pages, read, bands };
}
