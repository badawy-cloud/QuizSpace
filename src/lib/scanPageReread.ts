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

export type PageReadingProblem = 'no-text' | 'dump' | 'too-short' | 'no-numbered-stems' | null;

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
/**
 * A reading that is long and structured but says the same thing over and over.
 *
 * One page came back as a markdown outline - "التحليل:", then "قسم 16" / "النص: حسناً" repeated
 * down the page - 6159 characters of the word "okay" with the page's own words nowhere in it. It is
 * long, so a length test passed it, and it has no numbered stems, so on a paper judged unnumbered
 * it passed that test too, and the model invented 91 questions from it. A page of real questions
 * uses words; a dump repeats a handful.
 */
export function readingLooksLikeDump(text: string): boolean {
  const words = (String(text || '').match(/\p{L}+/gu) || []).map(word => word.toLowerCase());
  if (words.length < 20) return false;
  if (new Set(words).size / words.length < 0.35) return true;
  const counts = new Map<string, number>();
  for (const word of words) counts.set(word, (counts.get(word) || 0) + 1);
  let most = 0;
  counts.forEach(count => { if (count > most) most = count; });
  return most / words.length >= 0.3;
}

export function pageReadingProblem(text: string, paperIsNumbered: boolean): PageReadingProblem {
  const letters = lettersIn(text);
  if (letters < MIN_PAGE_LETTERS) return 'no-text';
  // Numbered stems come first, and they outrank the dump test. Page 1 of his paper reads as seven
  // numbered questions followed by each answer line repeated, which is 148 words and 30 distinct -
  // repetitive enough to look like a dump, and yet all seven questions are in it. A reading that
  // numbers its questions is a reading; the cap holds it to that number. A dump is a page with no
  // numbered stem and nothing but one phrase, which is the page that produced 91 invented rows.
  if (numberedQuestionLines(text).length > 0) return null;
  if (readingLooksLikeDump(text)) return 'dump';
  if (!paperIsNumbered) return null;
  if (letters < SPARSE_PAGE_LETTERS) return 'too-short';
  return 'no-numbered-stems';
}

/**
 * Whether this paper numbers its questions at all.
 *
 * One page carrying numbered stems is enough. Waiting for a majority was wrong in practice: a run
 * where two of seven pages came back numbered made the other five look like unnumbered pages of an
 * unnumbered paper, so the pages whose reading had collapsed - a markdown outline of the word
 * "okay", in one case - were sent as they were and the model invented 91 questions from one of
 * them. Two numbered stems anywhere in the file is a paper that numbers its questions.
 */
export function paperReadsAsNumbered(pages: string[]): boolean {
  const list = Array.isArray(pages) ? pages : [];
  if (!list.length) return false;
  const numberedStems = list.reduce((sum, page) => sum + numberedQuestionLines(page).length, 0);
  return numberedStems >= 2;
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
/** Page labels are the caller's: a reading that arrives with one keeps its words, not its label. */
export function stripPageMarkers(text: string): string {
  return String(text || '').replace(/^\s*---\s*صفحة\s*\d+\s*---\s*$/gm, '').trim();
}

export async function rereadUnreadablePages(input: {
  pages: string[];
  pageNumbers: number[];
  readPageAsImage: (pageNumber: number) => Promise<string>;
  /**
   * Reads a page one card at a time, for a page the whole-page image pass could not rescue. Optional:
   * without it a page that stays unreadable is named, exactly as before.
   */
  readPageAsCards?: (pageNumber: number) => Promise<string>;
  onReread?: (pageNumber: number) => void;
  onCardRead?: (pageNumber: number) => void;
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
    // The image reader labels its own page: "--- صفحة 1 ---" comes back at the top of the text. The
    // caller wraps every part in that same marker, so keeping it here sends two markers for a
    // one-page request and the route refuses it as out of order (422). The label is the caller's.
    rereadText = stripPageMarkers(rereadText);
    const before = pages[index];
    const stemsBefore = numberedQuestionLines(before).length;
    const stemsAfter = numberedQuestionLines(rereadText).length;
    const better = rereadText
      && (stemsAfter > stemsBefore || (stemsAfter === stemsBefore && lettersIn(rereadText) > lettersIn(before)));
    if (better) pages[index] = rereadText;
    let stillBad = pageReadingProblem(pages[index], numberedPaper);
    if (stillBad === 'no-text' || stillBad === 'dump') {
      // Still not a reading as a whole page: read it one card at a time before giving up. A page of
      // cards summarises when it is sent whole, and one card per image is a question the reader can
      // only get right or wrong. Page 1 of his paper is exactly this page.
      if (input.readPageAsCards) {
        input.onCardRead?.(pageNumber);
        let cardText = '';
        try {
          cardText = stripPageMarkers(String((await input.readPageAsCards(pageNumber)) || ''));
        } catch {
          cardText = '';
        }
        const cardStems = numberedQuestionLines(cardText).length;
        if (cardText && (cardStems > 0 || lettersIn(cardText) > lettersIn(pages[index]))) {
          pages[index] = cardText;
          stillBad = pageReadingProblem(pages[index], numberedPaper);
        }
      }
    }
    if (stillBad === 'no-text' || stillBad === 'dump') {
      // Still not a reading after every pass: blank it so it is not sent, and name it. A dump that
      // survives costs a request and returns invented rows.
      pages[index] = '';
      unread.push(pageNumber);
    }
  }
  return { pages, reread, unread };
}
