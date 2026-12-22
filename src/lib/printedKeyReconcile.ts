/**
 * The paper's printed answer key, applied to every question in it.
 *
 * Page 7 of his paper prints the answer to all fifty questions in a five-pair grid, and every card
 * also prints its own answer in words. The route reads that table and then uses it only within the
 * page that carries it, so on a paper read a page at a time the key never meets the questions it
 * describes: SCAN-ANSWER-KEY reported 49 rows read and 0 conflicts, while six questions per run came
 * out with the wrong answer.
 *
 * The key is the paper's own statement, so where it parses cleanly it wins. A row that disagrees with
 * it takes the key's answer and records both, and a row the key says nothing about is left exactly as
 * it was read. A key we are not sure of must never overwrite a mark we are sure of, so the caller only
 * hands over a table the parser called dense.
 */

export interface KeyedQuestion {
  number?: number;
  correctIndex?: number;
  correctAnswer?: string;
  options?: string[];
}

export interface KeyConflict {
  number: number;
  /** What the read mark said, or null when no mark was attached to a chip. */
  read: number | null;
  /** What the paper's own key says. */
  key: number;
}

export interface KeyReconcileResult<T> {
  questions: T[];
  /** Rows the key answered where the reading had no usable mark. */
  filled: number;
  /** Rows the key corrected against a mark that disagreed. */
  corrected: number;
  conflicts: KeyConflict[];
}

/**
 * Whether the rows were numbered the way the paper numbers them.
 *
 * The key is indexed by the paper's own question numbers, so it may only be applied to rows carrying
 * those numbers. On a paper read a page at a time the transcription can restart its numbering on every
 * page - pages that each read "1..8" - and applying a fifty-row key to them corrected thirty-two rows
 * against the wrong questions and took a run from 41 right to 25. A duplicated number is the proof
 * that the numbering is local rather than the paper's, and the key is skipped instead.
 */
export function numberingIsPaperWide(numbers: number[]): boolean {
  const list = (Array.isArray(numbers) ? numbers : []).filter(value => Number.isInteger(value) && value > 0);
  if (list.length < 5) return false;
  const unique = new Set(list);
  if (unique.size !== list.length) return false;
  let lowest = Infinity;
  let highest = 0;
  unique.forEach(value => {
    if (value > highest) highest = value;
    if (value < lowest) lowest = value;
  });
  // Dense across its own span: a page covering 8..15 is as continuous as one covering 1..7.
  return unique.size >= Math.floor((highest - lowest + 1) * 0.8);
}

/** The letter a chip position stands for, in the paper's own order. */
export const KEY_LETTERS = ['أ', 'ب', 'ج', 'د'];

export function reconcileWithPrintedKey<T extends KeyedQuestion>(
  questions: T[],
  key: Map<number, number> | null | undefined,
  // A key letter is an index only if the row's options sit in letter order. Where the card's own
  // chips are known, the caller resolves the letter through the printed option text instead, and
  // a letter that resolves to no option applies to nothing.
  resolveIndex?: (question: T, letterIndex: number) => number,
): KeyReconcileResult<T> {
  const list = Array.isArray(questions) ? questions : [];
  if (!key || !key.size) return { questions: list, filled: 0, corrected: 0, conflicts: [] };
  let filled = 0;
  let corrected = 0;
  const conflicts: KeyConflict[] = [];
  const out = list.map(question => {
    const number = Number(question?.number);
    if (!Number.isInteger(number) || !key.has(number)) return question;
    const letter = key.get(number) as number;
    const wanted = resolveIndex ? resolveIndex(question, letter) : letter;
    if (!Number.isInteger(wanted) || wanted < 0) return question;
    const options = Array.isArray(question.options) ? question.options : [];
    const answer = options[wanted];
    const current = Number(question.correctIndex);
    const hasMark = Number.isInteger(current) && current >= 0 && current < Math.max(1, options.length);
    if (!hasMark) {
      filled += 1;
      return { ...question, correctIndex: wanted, ...(answer !== undefined ? { correctAnswer: answer } : {}) };
    }
    if (current === wanted) return question;
    corrected += 1;
    conflicts.push({ number, read: current, key: wanted });
    return { ...question, correctIndex: wanted, ...(answer !== undefined ? { correctAnswer: answer } : {}) };
  });
  return { questions: out, filled, corrected, conflicts };
}
