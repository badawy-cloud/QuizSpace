/**
 * The letter printed beside the chip the reader ticked, taken from the text instead of counted.
 *
 * The reader's own reading of a card carries both the tick and the letter: "1948 (أ) ✓". The writer
 * was counting the chip's position in the text stream instead of reading that letter, and because a
 * right-to-left card prints أ last, the fourth line became د: six or seven questions per run came out
 * with the answer at the wrong end, every one of them a question whose answer is أ.
 *
 * So the letter is read from the text where the text prints one. Position is only the fallback, and a
 * row that had to fall back says so, because a wrong letter is worse than a flagged one.
 */

/** The letters a paper uses for its chips, in the paper's own order. */
export const LETTER_ORDER = ['أ', 'ب', 'ج', 'د'];
const LETTER_INDEX: Record<string, number> = { 'أ': 0, 'ا': 0, 'ب': 1, 'ج': 2, 'د': 3, a: 0, b: 1, c: 2, d: 3 };

/** A tick the reader prints beside the chip it saw marked. */
const TICK = /[✓✔☑✅]|\bصح\b|\bصحيحة\b/;
/** A letter in the shapes a reading prints it: "(أ)", "أ)", "أ." or a bare "أ" between spaces. */
const LETTER = /(?:^|[\s(])([أ-د]|[a-d])(?=[)\s.:]|$)/g;
/**
 * A question's own number opening a block: "1", "1.", "1)". The number must stand alone - an option
 * line that begins with a number ("1945 ب)") is an option, not a new question, and treating it as one
 * split every card into fragments and lost every mark on the page.
 */
const QUESTION_START = /^\s*(?:q\s*)?(\d{1,4}|[\u0660-\u0669]{1,4})\s*[.)\-:]?\s*$/iu;

export interface PageLetterMarks {
  /** For each question block on the page, the ticked letter's index, or null when it was not clear. */
  marks: Array<number | null>;
  /** Blocks seen, so a caller can tell whether the parse covered the page. */
  blocks: number;
}

function lettersIn(line: string): number[] {
  const found: number[] = [];
  for (const match of line.matchAll(LETTER)) {
    const index = LETTER_INDEX[String(match[1]).toLocaleLowerCase()];
    if (index !== undefined) found.push(index);
  }
  return found;
}

/**
 * The ticked letter of every question block on a page, in page order.
 *
 * A block ends at the next question number. A block contributes a mark only when exactly one line
 * carries a tick and that line names exactly one letter: anything else is a page this parser should
 * not be guessing at, and null is the honest answer.
 */
export function letterMarksInPage(pageText: string): PageLetterMarks {
  const lines = String(pageText || '').split(/\r?\n/);
  const marks: Array<number | null> = [];
  let current: number | null = null;
  let inBlock = false;
  const closeBlock = () => {
    if (!inBlock) return;
    marks.push(current);
    current = null;
    inBlock = false;
  };
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    if (QUESTION_START.test(trimmed)) {
      closeBlock();
      inBlock = true;
      continue;
    }
    if (!inBlock) continue;
    if (!TICK.test(trimmed)) continue;
    const letters = lettersIn(trimmed);
    // One tick and one letter on the same line is a mark. Two letters on a ticked line is a printed
    // answer line ("الإجابة الصحيحة: (أ) 1948") or an ambiguity, and neither is a chip.
    if (letters.length === 1 && current === null) current = letters[0];
    else if (letters.length > 1) current = null;
  }
  closeBlock();
  return { marks, blocks: marks.length };
}

/**
 * The row's answer index, from the letter the page printed where it printed one.
 *
 * `rowIndex` counts rows within the page, which is how the page's blocks and the page's rows line up
 * when nothing was lost. When the counts disagree the caller gets `null` for provenance and the row
 * keeps what the writer said.
 */
export function letterMarkForRow(marks: PageLetterMarks, rowIndex: number): number | null {
  if (!marks || rowIndex < 0 || rowIndex >= marks.marks.length) return null;
  const mark = marks.marks[rowIndex];
  return Number.isInteger(mark) ? (mark as number) : null;
}
