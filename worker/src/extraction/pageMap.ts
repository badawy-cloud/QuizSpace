/**
 * The page map: where a question is, and where its answer is.
 *
 * Every failure of the five real papers comes back to one missing decision. The extractor is handed a
 * chunk of text and asked for a list of questions, so a chunk with no questions still has to produce
 * some (22 from a table of answer letters, 185 from an essay paper), and an answer that is not written
 * as a field ("the circled letter", a key table at the end) is never attached to anything (0 answers
 * from 5 papers, including one whose answers are circled on the page).
 *
 * The page pass answers that decision first, on the page itself: this block is a question, this block
 * is an answer and it belongs to question 12, this block is neither. The extraction pass then works one
 * question at a time from the place the map found it. This module is the map's contract: the prompt,
 * the parser that refuses anything the model did not answer in the shape asked for, and the join that
 * puts an answer next to its question. It makes no model call of its own.
 */

export type PageBlockKind = 'question' | 'answer' | 'other';

export interface PageBlock {
  kind: PageBlockKind;
  /** The question's own number when the page prints one. */
  number: number | null;
  /** The block's words, copied from the page. */
  text: string;
}

export interface MappedQuestion {
  number: number | null;
  text: string;
  answer: string;
}

/** The instruction for the page pass. One page, one JSON map, no questions invented. */
export function pageMapPrompt(pageNumber: number): string {
  return `You are reading page ${pageNumber} of a school or university paper.
Decide where the questions are and where the answers are. Do not extract questions yet, and do not
write anything that is not on the page.

Return JSON only, in this shape:
{"blocks":[{"kind":"question","number":1,"text":"the question as printed"},{"kind":"answer","number":1,"text":"the answer as printed"},{"kind":"other","number":null,"text":"a heading, a table row, a page number"}]}

Rules:
- kind "question": a block that asks something, or a numbered item of an exam. A table row, a column of
  letters, a heading, a mark like "(10 marks)", a page number and a printed answer key are NOT questions.
- kind "answer": anything the paper prints as the answer to a question: a labelled answer, a key table
  row, or a marked/circled option. Put the question's number in "number". If a letter is circled or
  ticked, write that letter as the answer.
- kind "other": everything else. A page with no questions returns only "other" blocks, and that is a
  correct answer, not a failure.
- Copy the words as they are printed. Never translate, summarise or invent.
- If you cannot tell whether a block is a question, mark it "other".`;
}

const KIND_BY_NAME: Record<string, PageBlockKind> = {
  question: 'question',
  answer: 'answer',
  other: 'other',
};

/**
 * Reads the model's map. Anything that is not the shape asked for is refused whole: a half-read map
 * would put answers on the wrong questions, which is worse than falling back to the plain pass.
 */
export function parsePageMap(raw: string): PageBlock[] | null {
  const text = String(raw || '').trim();
  if (!text) return null;
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(text.slice(start, end + 1));
  } catch {
    return null;
  }
  const blocks = (parsed as { blocks?: unknown })?.blocks;
  if (!Array.isArray(blocks)) return null;
  const out: PageBlock[] = [];
  for (const entry of blocks) {
    if (!entry || typeof entry !== 'object') continue;
    const kind = KIND_BY_NAME[String((entry as { kind?: unknown }).kind || '').trim().toLowerCase()];
    const blockText = String((entry as { text?: unknown }).text ?? '').trim();
    if (!kind || !blockText) continue;
    const rawNumber = (entry as { number?: unknown }).number;
    const number = typeof rawNumber === 'number' && Number.isFinite(rawNumber) ? Math.trunc(rawNumber)
      : typeof rawNumber === 'string' && /^\d{1,3}$/.test(rawNumber.trim()) ? Number(rawNumber.trim())
        : null;
    out.push({ kind, number, text: blockText });
  }
  return out.length ? out : null;
}

/**
 * Joins the map into questions with their answers. An answer is attached by its printed number first;
 * an answer with no number goes to the question above it on the same page, which is how a solved paper
 * is marked. Two answers claiming one question keep the first, so a repeated row cannot overwrite a real
 * answer with a stray letter.
 */
export function mapQuestions(blocks: PageBlock[]): MappedQuestion[] {
  const answers = new Map<number, string>();
  const unnumbered: string[] = [];
  for (const block of blocks) {
    if (block.kind !== 'answer') continue;
    if (block.number !== null) {
      if (!answers.has(block.number)) answers.set(block.number, block.text);
    } else {
      unnumbered.push(block.text);
    }
  }
  const questions: MappedQuestion[] = [];
  let pendingUnnumbered = 0;
  for (const block of blocks) {
    if (block.kind !== 'question') continue;
    let answer = '';
    if (block.number !== null && answers.has(block.number)) {
      answer = answers.get(block.number) || '';
    } else if (pendingUnnumbered < unnumbered.length) {
      answer = unnumbered[pendingUnnumbered] || '';
      pendingUnnumbered += 1;
    }
    questions.push({ number: block.number, text: block.text, answer });
  }
  return questions;
}

/** The map's own verdict: a page that prints no question blocks has none, and that is an answer. */
export function mapHasQuestions(blocks: PageBlock[]): boolean {
  return blocks.some(block => block.kind === 'question');
}
