/**
 * The page pass: decide where the questions are before extracting them.
 *
 * The suspicion verdict is a trigger, not a report. When an extraction looks wrong, this re-reads the
 * paper page by page: each page is mapped first (which blocks are questions, which are answers, which
 * are neither), and only then are the questions taken from the places the map found, with the answer
 * that belongs to each one attached. A paper that produces nothing believable after this is not saved
 * as a quiz at all - an invented question costs a student more than an honest "I could not read this".
 *
 * The map runs on the page's own text, which the reading path already produces for a digital PDF. A
 * scanned page has no text to map and keeps its existing vision path.
 */
import type { Env } from '../platform';
import { generateWithProviderChain } from '../providerChain';
import { mapHasQuestions, mapQuestions, pageMapPrompt, parsePageMap } from './pageMap';
import type { MappedQuestion, PageBlock } from './pageMap';

export interface PagePassResult {
  questions: MappedQuestion[];
  pages: number;
  /** Pages whose map the model did not return in the shape asked for. */
  unmapped: number;
}

export type PageCompleter = (prompt: string) => Promise<string>;

/** The default way to ask the model: plain text, no tools, cheap-first order. */
export function providerCompleter(env: Env): PageCompleter {
  return async (prompt: string) => {
    const answer = await generateWithProviderChain(
      env,
      [
        { role: 'system', content: 'You answer with JSON only. You never invent text that is not on the page.' },
        { role: 'user', content: prompt },
      ],
      { preferFree: true },
    );
    return String((answer as { text?: string })?.text || '');
  };
}

/** Splits a PDF's text layer into pages, in reading order. */
export function splitPages(text: string): string[] {
  return String(text || '')
    .split('\f')
    .map(page => page.trim())
    .filter(Boolean);
}

/**
 * Reads every page through the map and returns the questions it found, each with its answer when the
 * page printed one. A page the model answered off-shape counts as unmapped and contributes nothing.
 */
export async function runPagePass(
  pages: string[],
  complete: PageCompleter,
  onPage?: (done: number, total: number, questions: number) => void | Promise<void>,
): Promise<PagePassResult> {
  const blocks: PageBlock[] = [];
  let unmapped = 0;
  let done = 0;
  for (const page of pages) {
    let raw = '';
    try {
      raw = await complete(`${pageMapPrompt(done + 1)}\n\n--- page text ---\n${page.slice(0, 20_000)}`);
    } catch {
      raw = '';
    }
    const parsed = parsePageMap(raw);
    if (!parsed) unmapped += 1;
    else blocks.push(...parsed);
    done += 1;
    if (onPage) await onPage(done, pages.length, mapHasQuestions(blocks) ? mapQuestions(blocks).length : 0);
  }
  return { questions: mapHasQuestions(blocks) ? mapQuestions(blocks) : [], pages: pages.length, unmapped };
}

/** The sentence a member gets when the paper could not be read well enough to become a quiz. */
export function unreadablePaperMessage(): string {
  return 'الورقة دي مقدرتش أقراها صح، فمفيش اختبار اتعمل منها. جرّب صورة أوضح أو ملف نضيف، ومفيش حاجة اتخصمت منك.';
}
