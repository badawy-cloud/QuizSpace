/**
 * A page that was never really read, and the re-read that fixes it before anything judges it.
 *
 * The scan path reads a paper a page at a time and sends each page to the route as its own small
 * document, so the route judges the paper signal on that one page's reading. When a reading loses
 * its text the route is asked to extract questions from a page that has none: his own exported
 * paper came back for page 1 as the numbers 1 to 7 with a check mark after each and nothing else.
 * The route then reads that empty page as "not a question paper", composes instead of copying, the
 * model invents questions about what the check marks mean, the not-in-source gate drops every one
 * of them, and the page contributes nothing. Fixing the gate cannot help - the reading is what is
 * wrong - so the reading is repaired here, before the signal is judged.
 *
 * Two readings are worth re-reading: a page with almost no letters at all, and a page of a numbered
 * paper that carries no numbered stem. Both are detectable from the text alone, and both are cheap
 * compared with the request that would otherwise be spent on garbage.
 */
import { numberedQuestionLines } from '../../worker/src/extraction/coverageGap';

/** Fewer letters than this on a page is not a page of questions, whatever else it holds. */
export const MIN_PAGE_LETTERS = 40;
/** A numbered paper's page with no numbered stem and fewer letters than this is a failed reading. */
export const SPARSE_PAGE_LETTERS = 400;

export type PageReadingProblem = 'no-text' | 'too-short' | 'no-numbered-stems' | null;

export function lettersIn(text: string): number {
  return (String(text || '').match(/\p{L}/gu) || []).length;
}

/**
 * What is wrong with this page's reading, or null when it is worth sending as it is.
 *
 * `paperIsNumbered` keeps an unnumbered paper honest: a page of essay questions has no numbered
 * stems and is not a failed reading, so the numbering rules only apply once most of the paper's
 * pages carry numbered stems.
 */
export function pageReadingProblem(text: string, paperIsNumbered: boolean): PageReadingProblem {
  const letters = lettersIn(text);
  if (letters < MIN_PAGE_LETTERS) return 'no-text';
  if (numberedQuestionLines(text).length > 0) return null;
  if (!paperIsNumbered) return null;
  if (letters < SPARSE_PAGE_LETTERS) return 'too-short';
  return 'no-numbered-stems';
}

/** Whether most of a paper's pages carry numbered stems. */
export function paperReadsAsNumbered(pages: string[]): boolean {
  const list = Array.isArray(pages) ? pages : [];
  if (!list.length) return false;
  const numbered = list.filter(page => numberedQuestionLines(page).length > 0).length;
  return numbered * 2 > list.length;
}

export interface PageRereadResult {
  /** The readings to send, in page order. A page that could not be read at all is blank. */
  pages: string[];
  /** Page numbers that were re-read as an image. */
  reread: number[];
  /** Page numbers that still hold no text after the re-read. They are not sent and must be named. */
  unread: number[];
}

/**
 * Re-reads the pages whose reading is unusable, one image at a time.
 *
 * The image reading replaces the first one only when it is actually better - more numbered stems,
 * or the same stems with more letters - so a good reading is never traded for a worse one. A page
 * that is still empty afterwards is blanked here: the caller already skips a blank page and names
 * it, which is the honest outcome, and it costs no request.
 */
export async function rereadUnreadablePages(input: {
  pages: string[];
  pageNumbers: number[];
  readPageAsImage: (pageNumber: number) => Promise<string>;
  onReread?: (pageNumber: number) => void;
}): Promise<PageRereadResult> {
  const pages = Array.isArray(input.pages) ? [...input.pages] : [];
  const numberedPaper = paperReadsAsNumbered(pages);
  const reread: number[] = [];
  const unread: number[] = [];
  for (let index = 0; index < pages.length; index += 1) {
    const pageNumber = input.pageNumbers[index] || index + 1;
    if (!pageReadingProblem(pages[index], numberedPaper)) continue;
    input.onReread?.(pageNumber);
    let rereadText = '';
    try {
      rereadText = String((await input.readPageAsImage(pageNumber)) || '');
    } catch {
      rereadText = '';
    }
    reread.push(pageNumber);
    const before = pages[index];
    const stemsBefore = numberedQuestionLines(before).length;
    const stemsAfter = numberedQuestionLines(rereadText).length;
    const better = rereadText
      && (stemsAfter > stemsBefore || (stemsAfter === stemsBefore && lettersIn(rereadText) > lettersIn(before)));
    if (better) pages[index] = rereadText;
    if (pageReadingProblem(pages[index], numberedPaper) === 'no-text') {
      pages[index] = '';
      unread.push(pageNumber);
    }
  }
  return { pages, reread, unread };
}
