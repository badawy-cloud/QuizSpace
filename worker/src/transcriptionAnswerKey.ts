/**
 * Reading the answer key a sheet prints in its own table.
 *
 * A solved bank usually marks the correct option twice: once beside the option, and once in a
 * numbered table at the end ("1 c  2 d  3 a …"). The table is the second, independent read of the
 * same fact. It is also the only read available for the options whose mark the transcription lost —
 * an option that wraps to a second line puts its tick in a column of its own, and a line-by-line
 * read has nothing to attach it to.
 *
 * So the table is parsed deterministically and used to fill a key that arrived unmarked, and to
 * flag a row where the two reads disagree. It never silently overrides a mark that was read.
 */
import type { AnswerSource } from './transcriptionTextProtocol';

/** A letter that names an option, in either script. */
const OPTION_LETTERS: Record<string, number> = {
  a: 0, b: 1, c: 2, d: 3, e: 4, f: 5,
  'أ': 0, 'ا': 0, 'ب': 1, 'ج': 2, 'د': 3, 'ه': 4, 'و': 5,
};

const KEY_HEADING = /(?:answer\s*key|key\s*to\s*answers|answers?\s*key|مفتاح\s*الإجابات|مفتاح\s*الإجابة|الإجابات\s*الصحيحة|نموذج\s*الإجابات)/iu;

/**
 * A number and the letter that answers it, as one token group: `1 c`, `1-c`, `1) c`, `Q1: C`.
 * Both sides are bounded so a number inside a sentence is not read as a table row.
 */
const KEY_PAIR = /(?<![\p{L}\p{N}])(?:q\s*)?(\d{1,4})\s*[-.):–]?\s*([a-f]|[اأبجدهو])(?![\p{L}\p{N}])/giu;
/**
 * The same cell with the letter printed first: «أ 1», «د 11». His paper's grid is printed that way -
 * «أ 41 | أ 31 | أ 21 | د 11 | أ 1 | د 42 …» - and read with KEY_PAIR alone every letter pairs with the
 * next number in the stream, shifting the whole table by one cell: question 1 took the letter meant
 * for 11 and question 5 the letter meant for 15, which re-answered the paper in the editor.
 */
const KEY_PAIR_LETTER_FIRST = /(?<![\p{L}\p{N}])([a-f]|[اأبجدهو])\s*[-.):–]?\s*(\d{1,4})(?![\p{L}\p{N}])/giu;

export interface AnswerKeyTable {
  /** Document question number to the zero-based option index the table names. */
  entries: Map<number, number>;
  /** How many rows were read. */
  count: number;
  /** The text the table was read from, so a rejection can say what it looked at. */
  source: 'heading' | 'document';
}

function readPairs(text: string): Map<number, number> {
  const entries = new Map<number, number>();
  // Which order the sheet prints decides every pairing in it, so it is counted rather than guessed:
  // a sheet that reads equally well both ways has not told us which one it uses, and an answer table
  // we are not sure of must not overwrite an answer the reader was sure of.
  const numberFirstCount = Array.from(text.matchAll(KEY_PAIR)).length;
  const letterFirstCount = Array.from(text.matchAll(KEY_PAIR_LETTER_FIRST)).length;
  const letterFirst = letterFirstCount > numberFirstCount;
  if (!letterFirst && letterFirstCount === numberFirstCount) return entries;
  // A plain ASCII tag so a served worker bundle can be searched for this reading without unicode
  // escaping in the way: KEYORDER=letter-first or KEYORDER=number-first, with the counts that chose it.
  console.info(`KEYORDER=${letterFirst ? 'letter-first' : 'number-first'} cells=${letterFirst ? letterFirstCount : numberFirstCount} other=${letterFirst ? numberFirstCount : letterFirstCount}`);
  for (const match of text.matchAll(letterFirst ? KEY_PAIR_LETTER_FIRST : KEY_PAIR)) {
    const number = Number(letterFirst ? match[2] : match[1]);
    const index = OPTION_LETTERS[String(letterFirst ? match[1] : match[2]).toLocaleLowerCase()];
    if (!Number.isInteger(number) || number < 1 || index === undefined) continue;
    if (entries.has(number)) continue;
    entries.set(number, index);
  }
  return entries;
}

/** A table worth trusting: enough rows, numbered from one, and dense rather than scattered. */
function isDenseTable(entries: Map<number, number>): boolean {
  if (entries.size < 5) return false;
  if (!entries.has(1)) return false;
  const highest = Math.max(...entries.keys());
  // A real key covers its range; a handful of number-letter pairs picked out of prose does not.
  return entries.size >= Math.floor(highest * 0.8);
}

/**
 * Reads the numbered answer table out of a transcript, or nothing when the sheet has none.
 * Prefers the region after an answer-key heading, because that is where a table sits, and falls
 * back to the whole transcript only when the result is dense enough to be a table rather than prose.
 */
export function parseAnswerKeyTable(transcript: string): AnswerKeyTable | null {
  const text = String(transcript ?? '');
  const heading = KEY_HEADING.exec(text);
  if (heading) {
    const after = text.slice(heading.index);
    const entries = readPairs(after);
    if (isDenseTable(entries)) return { entries, count: entries.size, source: 'heading' };
  }
  const entries = readPairs(text);
  if (isDenseTable(entries)) return { entries, count: entries.size, source: 'document' };
  return null;
}

const QUESTION_NUMBER = /^\s*(?:q\s*)?(\d{1,4}|[\u0660-\u0669]{1,4})\s*(?:[.)\-:]\s*|\s{2,})(\S.*)$/imu;
const OPTION_LINE = /^\s*(?:[a-fA-F]|[اأبجدهو])\s*(?:[.)\-:]\s*|\s{2,})\S/u;

function toWesternDigits(value: string): string {
  return value.replace(/[\u0660-\u0669]/gu, digit => String(digit.charCodeAt(0) - 0x0660));
}

/**
 * The document question numbers a section covers, in the order they appear.
 *
 * A line only counts when it opens a real question: something that is not a lone option letter, and
 * that has at least two option lines under it before the next number. Without that test a printed
 * answer table ("1 c   2 d …") and a page footer both read as questions, and the row-to-question
 * mapping shifts by one for every false hit.
 */
export function questionNumbersIn(sectionText: string): number[] {
  const lines = String(sectionText ?? '').split(/\r?\n/);
  const numbers: number[] = [];
  for (let index = 0; index < lines.length; index += 1) {
    const match = lines[index].match(QUESTION_NUMBER);
    if (!match) continue;
    const value = Number(toWesternDigits(match[1]));
    if (!Number.isInteger(value) || value < 1) continue;
    if (/^[a-fاأبجدهو][.)]?\s*$/iu.test(match[2].trim())) continue;
    let options = 0;
    for (let next = index + 1; next < lines.length; next += 1) {
      if (QUESTION_NUMBER.test(lines[next])) break;
      if (OPTION_LINE.test(lines[next])) options += 1;
    }
    if (options >= 2) numbers.push(value);
  }
  return numbers;
}

export interface AnswerKeyReconciliation<T> {
  /** Each row keeps its own fields and gains where its key came from and whether a person must look. */
  questions: Array<T & { answerSource?: AnswerSource; reviewRequired?: boolean }>;
  /** Rows whose key came from the table because no mark was read. */
  filledFromTable: number;
  /** Rows where the mark and the table disagree. The mark is kept and the row is flagged. */
  conflicts: Array<{ question: number; marked: number; table: number }>;
  /** Why the table was not used, when it was not. */
  skipped: string | null;
}

/**
 * Fills unmarked rows from the table and flags rows that disagree with it.
 *
 * The row-to-question mapping is the reason this is safe: the composer numbers its rows from one in
 * every section, so the n-th row of a section is the n-th question in that section's text. When the
 * two counts differ the mapping is not trustworthy and nothing is filled.
 */
export function reconcileAnswerKeys<T extends Record<string, any>>(
  questions: T[],
  sectionText: string,
  table: AnswerKeyTable | null,
): AnswerKeyReconciliation<T> {
  if (!table) return { questions, filledFromTable: 0, conflicts: [], skipped: 'no answer table in the source' };
  const numbers = questionNumbersIn(sectionText);
  if (numbers.length !== questions.length) {
    return {
      questions,
      filledFromTable: 0,
      conflicts: [],
      skipped: `section has ${numbers.length} numbered questions and the reply has ${questions.length} rows`,
    };
  }
  let filledFromTable = 0;
  const conflicts: Array<{ question: number; marked: number; table: number }> = [];
  const rows = questions.map((question, index) => {
    const tableIndex = table.entries.get(numbers[index]);
    if (tableIndex === undefined) return question;
    const marked = Number.isInteger(question.correctIndex) ? question.correctIndex : -1;
    const options = Array.isArray(question.options) ? question.options : [];
    if (tableIndex >= options.length) return question;
    if (marked < 0) {
      filledFromTable += 1;
      return {
        ...question,
        correctIndex: tableIndex,
        correctAnswer: options[tableIndex],
        answerSource: 'key-table',
        reviewRequired: false,
      };
    }
    if (marked !== tableIndex) {
      conflicts.push({ question: numbers[index], marked, table: tableIndex });
      return { ...question, answerSource: 'marked', reviewRequired: true };
    }
    return { ...question, answerSource: 'marked' };
  });
  return { questions: rows, filledFromTable, conflicts, skipped: null };
}
