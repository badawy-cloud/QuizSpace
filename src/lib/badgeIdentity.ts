/**
 * The row's identity: the paper's own badge number.
 *
 * A page read on its own restarts its numbering, so anything that attaches to a row by position —
 * the printed key, the ticked letter — attaches to the wrong question whenever a count that matches
 * is not an order that matches. That was measured twice (wrong answers 7 → 23, then 6 → 8) and both
 * attempts were reverted. Nothing attaches before this: a row first takes the number the paper
 * printed on its card, matched by the question's own wording, never by where it sits in the list.
 *
 * His cards print the stem, then the badge alone on its line, then the chips, then the answer in
 * words ("الإجابة الصحيحة: (أ) 1948"). Other papers print the number first. Both orders parse here.
 * An option line that begins with a number ("1945 ب)") is an option, not a badge: a badge number
 * stands alone, or opens a line whose rest is a stem made of words.
 *
 * The ticked chip is identified by its printed text, not by its letter's index. The writer may
 * return the options in stream order or in letter order; the text is the same either way, the index
 * is not. A letter whose option text cannot be found among the row's options applies to nothing.
 */

export interface PageBlock {
  /** The paper's own question number, from its badge. */
  number: number;
  stem: string;
  /** Printed letter index (أ=0 … و=5) → the option text printed beside it. */
  optionsByLetter: Map<number, string>;
  /** Letter index of the chip the reader ticked, or null. */
  tickedLetter: number | null;
  /** Letter index from the card's printed answer line, or null. */
  printedLetter: number | null;
  /** The answer text the card printed beside that letter, when it printed one. A page read in
   * columns can dump a card's ج/أ chips at the foot of the page, away from their card; the
   * printed line still names the answer in words, and words resolve where the chip cannot. */
  printedText?: string;
}

const LETTER_INDEX: Record<string, number> = { 'أ': 0, 'ا': 0, 'ب': 1, 'ج': 2, 'د': 3, 'ه': 4, 'و': 5, a: 0, b: 1, c: 2, d: 3, e: 4, f: 5 };
const TICK = /[✓✔☑✅]/;
const PRINTED_ANSWER = /(?:الإجابة\s*الصحيحة|الجواب\s*الصحيح|answer\s*key)\s*[:：]?\s*[(\[]?\s*([اأبجدهوa-f])\s*[)\]]?/iu;
/** A badge standing alone: "1", "1.", "**48.**", "٤٨". */
const BADGE_ALONE = /^\s*[*_`#>\s]*(?:q\s*)?(\d{1,4}|[\u0660-\u0669]{1,4})\s*[*_`]*\s*[.)\-:]?\s*[*_`]*\s*$/iu;
/** A badge opening its stem: "40 ليس من أبعاد…", "41) من صاحب…". */
const BADGE_INLINE = /^\s*[*_`#>\s]*(?:q\s*)?(\d{1,4}|[\u0660-\u0669]{1,4})\s*[*_`]*\s*(?:[).:\-–—]\s*[*_`]*|\s+)(\S.*)$/iu;
/** A chip line: a letter in chip position with option text beside it, in either order. The sixth
 * Arabic chip is و, which is also the conjunction, so it only counts with its punctuation ("و)"):
 * a bare و in a wrapped stem is the word "and", not a chip. The analyser draws the same line. */
const CHIP_LETTER = /(?:^|[\s(])(?:([اأبجده]|[a-f])(?=[)\s.:]|$)|(و)(?=[).:]))/iu;

function toWestern(value: string): number {
  return Number(String(value).replace(/[\u0660-\u0669]/gu, d => String(d.charCodeAt(0) - 0x0660)));
}

export function normalizeForMatch(value: unknown): string {
  return String(value ?? '')
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
}

function wordyStem(text: string): boolean {
  const tokens = text.split(/\s+/).filter(Boolean);
  const words = tokens.filter(token => /\p{L}{2,}/u.test(token)).length;
  const singles = tokens.filter(token => token.length === 1).length;
  return tokens.length >= 3 && words >= 2 && singles / tokens.length < 0.4;
}

/** The chip a line carries: its letter index and the option text printed with it, or null. */
function chipIn(line: string): { letter: number; text: string } | null {
  const match = CHIP_LETTER.exec(line);
  if (!match) return null;
  const letter = LETTER_INDEX[(match[1] ?? match[2]).toLocaleLowerCase()];
  if (letter === undefined) return null;
  const text = line
    .replace(match[0], ' ')
    .replace(/[✓✔☑✅()[\]*_`]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  // A chip line is short. A stem that happens to contain a lone letter is not a chip.
  if (!text || text.split(/\s+/).length > 8) return null;
  return { letter, text };
}

/** Every card on a page, keyed by the number the paper printed on it. */
export function parsePageBlocks(pageText: string): PageBlock[] {
  const lines = String(pageText || '').split(/\r?\n/);
  const blocks: PageBlock[] = [];
  const seen = new Set<number>();
  let current: PageBlock | null = null;
  let pendingStem: string[] = [];

  const startBlock = (number: number, stem: string) => {
    if (!Number.isInteger(number) || number < 1 || number > 400 || seen.has(number)) {
      current = null;
      return;
    }
    seen.add(number);
    current = { number, stem: stem.trim(), optionsByLetter: new Map(), tickedLetter: null, printedLetter: null };
    blocks.push(current);
    pendingStem = [];
  };

  for (const raw of lines) {
    const line = raw.trim();
    if (!line) continue;

    const printed = PRINTED_ANSWER.exec(line);
    if (printed && current) {
      const letter = LETTER_INDEX[printed[1].toLocaleLowerCase()];
      if (letter !== undefined && current.printedLetter === null) {
        current.printedLetter = letter;
        const rest = line.slice((printed.index ?? 0) + printed[0].length)
          .replace(/[✓✔☑✅()[\]*_`]/g, ' ').replace(/\s+/g, ' ').trim();
        if (rest) current.printedText = rest;
      }
      continue;
    }

    const alone = BADGE_ALONE.exec(line);
    if (alone) {
      // The stem printed above its badge is already waiting; a badge with nothing above it takes
      // the stem from the lines below.
      startBlock(toWestern(alone[1]), pendingStem.join(' '));
      continue;
    }

    const inline = BADGE_INLINE.exec(line);
    if (inline && wordyStem(inline[2]) && !chipIn(line)) {
      startBlock(toWestern(inline[1]), inline[2]);
      continue;
    }

    const chip = chipIn(line);
    if (chip && current && (current.stem || current.optionsByLetter.size > 0)) {
      if (!current.optionsByLetter.has(chip.letter)) current.optionsByLetter.set(chip.letter, chip.text);
      if (TICK.test(line) && current.tickedLetter === null) current.tickedLetter = chip.letter;
      continue;
    }

    // A words line. Before any badge it is the next card's stem; under a badge with no stem yet it
    // is this card's stem; after chips it opens the next card.
    if (current && !current.stem && current.optionsByLetter.size === 0 && wordyStem(line)) {
      current.stem = line;
    } else if (!current || current.optionsByLetter.size > 0 || current.printedLetter !== null) {
      pendingStem.push(line);
    } else if (current && current.stem && current.optionsByLetter.size === 0) {
      current.stem = `${current.stem} ${line}`;
    }
  }
  return blocks.filter(block => block.stem || block.optionsByLetter.size > 0);
}

function stemScore(rowText: string, stem: string): number {
  const row = normalizeForMatch(rowText).replace(/^\d+\s+/, '');
  const target = normalizeForMatch(stem);
  if (!row || !target) return 0;
  if (row === target || row.includes(target) || target.includes(row)) return 1;
  const stemTokens = target.split(' ').filter(token => token.length >= 3);
  if (!stemTokens.length) return 0;
  const rowTokens = new Set(row.split(' '));
  return stemTokens.filter(token => rowTokens.has(token)).length / stemTokens.length;
}

export interface BadgeIdentityResult<T> {
  rows: T[];
  /** Rows that took a badge number by wording. */
  identified: number;
  /** Badge numbers on the page no row claimed — the page's losses, named. */
  missing: number[];
  blocks: PageBlock[];
}

/**
 * Give each row the badge number of the card whose wording it carries. A row that matches no card
 * clearly, or two cards equally, keeps no number: an unidentified row is honest, a misidentified
 * one takes another question's answer.
 */
export function applyBadgeIdentity<T extends Record<string, any>>(rows: T[], pageText: string): BadgeIdentityResult<T> {
  const blocks = parsePageBlocks(pageText);
  const claimed = new Set<number>();
  let identified = 0;
  const out = (Array.isArray(rows) ? rows : []).map(row => {
    const scored = blocks
      .filter(block => !claimed.has(block.number))
      .map(block => ({ block, score: stemScore(String(row?.text ?? ''), block.stem) }))
      .sort((a, b) => b.score - a.score);
    const best = scored[0];
    const second = scored[1];
    if (!best || best.score < 0.6 || (second && second.score >= best.score - 0.05 && second.score >= 0.6)) return row;
    claimed.add(best.block.number);
    identified += 1;
    return { ...row, number: best.block.number, badgeNumber: best.block.number, paperNumber: best.block.number };
  });
  return {
    rows: out,
    identified,
    missing: blocks.map(block => block.number).filter(number => !claimed.has(number)),
    blocks,
  };
}

/** The row option carrying the printed option text, or -1. Text, never position. */
export function optionIndexForPrintedText(options: unknown, printedText: string): number {
  return printedOptionMatch(options, printedText).index;
}

/**
 * The same lookup, saying whether the option's own text equals the printed text or merely contains it.
 *
 * Exact is the print naming the option: the card and the row agree word for word, so the print is the
 * file speaking. A contained match is the print naming something close, and on a scan that is where a
 * misread chip lands - close enough to find an option, not close enough to overrule an answer the
 * writer already gave.
 */
export function printedOptionMatch(options: unknown, printedText: string): { index: number; exact: boolean } {
  const list = Array.isArray(options) ? options : [];
  const target = normalizeForMatch(printedText);
  if (!target) return { index: -1, exact: false };
  const exact = list.findIndex(option => normalizeForMatch(option) === target);
  if (exact >= 0) return { index: exact, exact: true };
  const contained = list
    .map((option, index) => ({ index, text: normalizeForMatch(option) }))
    .filter(entry => entry.text && (entry.text.includes(target) || target.includes(entry.text)));
  return { index: contained.length === 1 ? contained[0].index : -1, exact: false };
}

export interface PrintedLetterResult<T> {
  rows: T[];
  /** Rows that had no answer and took one from the card's printed answer line. */
  fromPrinted: number;
  /** Rows that had no answer and took one from the ticked chip alone. */
  fromTick: number;
  /** Rows where tick and printed line disagreed and the row had no answer; the printed line won. */
  conflicts: Array<{ number: number; tick: number; printed: number }>;
  /**
   * Rows whose own answer was kept because the card's print disagreed with it.
   *
   * A misread chip or a reordered band must not replace an answer the writer already gave: the print
   * is read from a picture of the page, and on a scan it is wrong often enough that overriding with it
   * cost more answers than it won. Counted so a run says how many answers came from the print and how
   * many were kept from the writer.
   */
  keptWriter: number;
  /** Rows that took their answer from the card because they had none. */
  filled: number;
  /** The rows the guard kept, with both indices, for a run to name them. */
  kept: Array<{ number: number; writer: number; printed: number }>;
}

/**
 * Attach each identified row's answer from its own card: the printed answer line where the card
 * prints one, else the ticked chip. Provenance is recorded on the row (`answerSource` plus both
 * indices when they disagree), so a later key pass can tell a mark from a key.
 */
export function applyPrintedLetters<T extends Record<string, any>>(rows: T[], blocks: PageBlock[]): PrintedLetterResult<T> {
  // A number is only an identity when it is unique. His paper prints the same badge on two cards in a
  // run of 23 (two rows numbered 1, two numbered 8), and a Map keyed by that number hands both rows the
  // last card's answer - which is how a correct answer ends up on the wrong stem. A number that appears
  // twice identifies neither card, so those rows keep the answer the reader already gave them.
  const numberCounts = new Map<number, number>();
  for (const block of blocks) numberCounts.set(block.number, (numberCounts.get(block.number) ?? 0) + 1);
  const byNumber = new Map(
    blocks.filter(block => numberCounts.get(block.number) === 1).map(block => [block.number, block]),
  );
  let fromPrinted = 0;
  let fromTick = 0;
  let keptWriter = 0;
  let filled = 0;
  const conflicts: PrintedLetterResult<T>['conflicts'] = [];
  const kept: PrintedLetterResult<T>['kept'] = [];
  const out = (Array.isArray(rows) ? rows : []).map(row => {
    const number = Number(row?.badgeNumber ?? row?.number);
    const block = byNumber.get(number);
    if (!block) return row;
    const resolve = (letter: number | null): { index: number; exact: boolean } => {
      if (letter === null) return { index: -1, exact: false };
      const text = block.optionsByLetter.get(letter);
      if (!text) return { index: -1, exact: false };
      return printedOptionMatch(row.options, text);
    };
    // Only the printed answer line can overrule the writer, and only when it named the option word for
    // word. The tick is a separate signal and never sets that permission.
    const printed = resolve(block.printedLetter);
    let printedIndex = printed.index;
    let printedExact = printed.exact;
    if (printedIndex < 0 && block.printedText) {
      const fallback = printedOptionMatch(row.options, block.printedText);
      printedIndex = fallback.index;
      printedExact = fallback.exact;
    }
    const tickIndex = resolve(block.tickedLetter).index;
    if (printedIndex < 0 && tickIndex < 0) return row;
    if (printedIndex >= 0 && tickIndex >= 0 && printedIndex !== tickIndex) {
      conflicts.push({ number, tick: tickIndex, printed: printedIndex });
    }
    const chosen = printedIndex >= 0 ? printedIndex : tickIndex;
    const hadAnswer = typeof row.correctIndex === 'number' && row.correctIndex >= 0;
    // The print overrules the writer only when it named the option word for word. A print that merely
    // came close - a misread chip, a band read off a picture of the page - never replaces an answer the
    // writer already gave; it is recorded on the row and counted, so a run says how often that happened.
    if (hadAnswer && row.correctIndex !== chosen && !printedExact) {
      keptWriter += 1;
      kept.push({ number, writer: row.correctIndex, printed: chosen });
      return {
        ...row,
        ...(printedIndex >= 0 ? { printedKeyIndex: printedIndex } : {}),
        ...(tickIndex >= 0 ? { printedMarkIndex: tickIndex } : {}),
      };
    }
    if (!hadAnswer) filled += 1;
    if (printedIndex >= 0) fromPrinted += 1; else fromTick += 1;
    const options = Array.isArray(row.options) ? row.options : [];
    return {
      ...row,
      correctIndex: chosen,
      ...(options[chosen] !== undefined ? { correctAnswer: options[chosen] } : {}),
      answerSource: printedIndex >= 0 ? 'key' : 'marked',
      ...(tickIndex >= 0 ? { printedMarkIndex: tickIndex } : {}),
      ...(printedIndex >= 0 ? { printedKeyIndex: printedIndex } : {}),
    };
  });
  return { rows: out, fromPrinted, fromTick, conflicts, keptWriter, filled, kept };
}
