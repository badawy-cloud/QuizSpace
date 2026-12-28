/**
 * A deterministic analyser for a document that already IS a question paper.
 *
 * The model was being asked to do a job that is not a language problem: find the numbers, split the
 * blocks, read the options, copy the mark. It got the stems right and the option pairing wrong - the
 * same four options repeated on every question - which is the one failure a reader cannot see. This
 * module does that work from the text itself, with no model call, and reports what it could not settle
 * so a model is asked only about the remainder.
 *
 * It is written against OCR output, not the PDF's text layer: bidi marks, reversed numbers, Arabic-Indic
 * digits, and option letters that arrive as `أ)` or `أ.` or `أ -`.
 */
import { COLUMN_BREAK } from '../pdfTextLines';

export interface AnalyserOption {
  label: string;
  text: string;
  marked: boolean;
}

export interface AnalyserQuestion {
  number: number;
  text: string;
  type: 'mcq' | 'tf' | 'essay';
  options: AnalyserOption[];
  /** Index into options, or null when the document never marked one. */
  correctIndex: number | null;
  /** An essay's printed model answer, when the paper states one. */
  modelAnswer?: string;
  /** How the answer was found, so a reviewer can see why it is there. */
  answerSource: 'marked' | 'key' | 'label' | 'none';
  /** The section the paper printed it in, when a heading named one: numbering restarts per section. */
  section?: string;
  /** The paper's own signals disagree (tick vs printed answer, or letter vs wording). */
  answerConflict?: boolean;
  /** Set when the block could not be resolved without a model: no options, or no answer found. */
  needsModel: boolean;
  reasons: string[];
  /** The block's own lines, so an unresolved block can be handed to a model as its source text. */
  rawText: string;
}

export interface AnalyserSummary {
  blocks: number;
  withOptions: number;
  withAnswer: number;
  needsModel: number;
  keyEntries: number;
  numbering: string;
}

export interface AnalyserResult {
  questions: AnalyserQuestion[];
  summary: AnalyserSummary;
}

const ARABIC_INDIC = /[\u0660-\u0669]/g;
const EXTENDED_INDIC = /[\u06F0-\u06F9]/g;
const BIDI_MARKS = /[\u200E\u200F\u202A-\u202E\u2066-\u2069]/g;
const PAGE_MARKER = /^---\s*صفحة\s*\d+\s*---$/;

/** Arabic-Indic digits to Western, and bidi control characters out: neither carries meaning here. */
export function normalizeAnalyserText(value: unknown): string {
  return String(value ?? '')
    .replace(BIDI_MARKS, '')
    .replace(ARABIC_INDIC, digit => String(digit.charCodeAt(0) - 0x0660))
    .replace(EXTENDED_INDIC, digit => String(digit.charCodeAt(0) - 0x06f0))
    .replace(/\u00A0/g, ' ')
    // Tatweel is decoration OCR sprinkles inside words and after numbers ("١ـ ما..."); it carries no
    // meaning and broke the number separator, so a whole paper fell back to shape segmentation.
    .replace(/^(\s*\d{1,3})\u0640+/gm, '$1.')
    .replace(/\u0640/g, '')
    // Circled question numbers (①②③) are numbering, not stem text.
    .replace(/[\u2460-\u2473]/g, ch => `${ch.charCodeAt(0) - 0x2460 + 1}.`);
}

/**
 * A question number at the start of a line.
 *
 * `1.` `1-` `1)` `(1)` `1:` `س1` `Q1` `سؤال 1` and the reversed forms `.1` / `1 .` that bidi
 * produces. The number has to be followed by a separator or the end of the token, so `200 كجم` inside
 * a stem is not a question number.
 */
const NUMBER_START = /^\s*(?:[\(\[]\s*)?(?:(?:س|سؤال|Q|q)\s*[.:\-]?\s*)?(\d{1,3})\s*(?:[\.\)\-:\]]|$)\s*(.*)$/u;
/** `.1 نص` - the number moved to the other side by a bidi run. */
const NUMBER_REVERSED = /^\s*([\.\)\-:])\s*(\d{1,3})\s+(.*)$/u;

// The separator arrives as `)` from OCR and as `(` from a text layer whose bidi run flipped it.
// The label may arrive wrapped in a bracket - "(a) Luteolysis", "[ب] ..." - which is how a Word export
// and many printed sheets write their options. Without the optional opener the option was not an option
// at all, so the mark on it had nowhere to land.
const ARABIC_OPTION = /^\s*[\(\[]?\s*([أ-يa-fA-F])\s*[\)\.\(\-:]\s*(.+)$/u;
const NUMERIC_OPTION = /^\s*([1-6])\s*[\)\.\(\-]\s*(.+)$/u;
const BULLET_OPTION = /^\s*[\u2022\*\-–—]\s+(.+)$/u;
/** «الإجابة الصحيحة: ب» — the sheet stating its own answer in words, as the export now prints it. */
const ANSWER_LABEL = /^\s*(?:(?:الإجابة|الاجابة|الجواب)(?:\s+(?:الصحيحة|النموذجية|المثالية|الصحيح))?\s*(?:[:：\-–]|هي\s)|(?:The\s+)?(?:Correct\s+Answer|Model\s+Answer|Answer|Ans\.?)\s*(?:[:：\-–]|is\s))\s*(.+)$/iu;

const KEY_HEADING = /^\s*(?:Answer\s+(?:Key|Sheet)|Answers|مفتاح\s+(?:الإجابات|الاجابات|الإجابة|الاجابة|الحل)|الإجابات\s+الصحيحة|الاجابات\s+الصحيحة)\s*[:：]?\s*$/iu;
const MARK_TOKENS = ['✓', '✔', '☑', '√', '(الصح)', 'الصح)', 'الإجابة:', 'الاجابة:', 'الجواب:'];

/**
 * Key rows, read one line at a time so a number at the end of a line can never take the next line's
 * letter as its own. The letter must stand alone (`(?![ء-يA-Za-z])`): in a question line the first
 * letter after the number is the start of a word ("13. في الحمض"), never a bare letter.
 */
const KEY_ROW_NUMBER_FIRST = /(\d{1,3})(?:\s*[-–—\.:)\]|]\s*|\s+)([أ-ي]|[a-fA-F])(?![ء-يA-Za-z])/gu;
const KEY_ROW_LETTER_FIRST = /([أ-ي]|[a-fA-F])\s*[-–—\.:)\]|]?\s*\(?\s*(\d{1,3})(?!\d)/gu;

/** An option line whose text is only a number or a percentage, such as "A) 20%" or "B) 0.4 ✓". */
const NUMERIC_VALUE_OPTION = /^[\s\(\[]*([أ-يa-fA-F])\s*[\)\.\-:]\s*[\d.,%٪\s✓✔☑√*٭]*$/u;

/** The entries on one line, or none when the line carries anything besides entries. */
function readKeyRow(line: string): Array<[number, string]> {
  const attempts: Array<{ pattern: RegExp; number: (m: RegExpMatchArray) => number; letter: (m: RegExpMatchArray) => string }> = [
    { pattern: KEY_ROW_NUMBER_FIRST, number: match => Number(match[1]), letter: match => match[2] },
    { pattern: KEY_ROW_LETTER_FIRST, number: match => Number(match[2]), letter: match => match[1] },
  ];
  for (const attempt of attempts) {
    const found: Array<[number, string]> = [];
    let rest = '';
    let last = 0;
    attempt.pattern.lastIndex = 0;
    for (const match of line.matchAll(attempt.pattern)) {
      found.push([attempt.number(match), attempt.letter(match)]);
      rest += line.slice(last, match.index);
      last = (match.index || 0) + match[0].length;
    }
    if (!found.length) continue;
    rest += line.slice(last);
    if (/[\p{L}\p{N}]/u.test(rest)) continue;
    return found;
  }
  return [];
}

function isOptionLine(line: string): boolean {
  const trimmed = line.trim();
  if (!trimmed) return false;
  if (ARABIC_OPTION.test(trimmed) || NUMERIC_OPTION.test(trimmed) || BULLET_OPTION.test(trimmed)
    || ORDINAL_OPTION.test(trimmed)) return true;
  return false;
}

/** Whether the line carries a visible answer mark. */
function markedLine(line: string): boolean {
  if (MARK_TOKENS.some(token => line.includes(token))) return true;
  // Exports that flatten formatting to markdown wrap the answer: **x**, __x__ (underline), ==x==.
  if (/(\*\*|__|==)\S(?:.*\S)?\1/u.test(line)) return true;
  // A trailing or leading asterisk is a mark in a printed sheet; a bare `=` is the protocol's, not the paper's.
  return /(^|\s)[\*٭](\s|$)/u.test(line) || /^\s*[\*٭]\s*/u.test(line);
}

function stripMarks(text: string): string {
  let out = text;
  for (const token of MARK_TOKENS) out = out.split(token).join(' ');
  out = out.replace(/[✓✔☑√]/gu, ' ');
  out = out.replace(/(^|\s)[\*٭](\s|$)/gu, ' ');
  out = out.replace(/(\*\*|__|==)(\S(?:.*\S)?)\1/gu, '$2');
  // A semicolon separating options on one line is layout, not part of the option's wording.
  out = out.replace(/[;؛]+\s*$/u, '');
  return out.replace(/\s+/g, ' ').trim();
}

/** A mark printed in front of an option ("✓ ج) ...") belongs to that option. */
function takeLeadingMark(line: string): { marked: boolean; rest: string } {
  let rest = line.replace(/^\s+/, '');
  let marked = false;
  for (const token of [...MARK_TOKENS, '✓', '✔', '☑', '√', '*', '٭']) {
    if (rest.startsWith(token)) {
      marked = true;
      rest = rest.slice(token.length).replace(/^\s+/, '');
    }
  }
  return { marked, rest };
}


/**
 * Split a line that carries more than one option into its options, in either script.
 *
 * "A) 20% B) 25% ✓" is two options and one mark, and the mark belongs to B. Reading the line as a single
 * option put the tick inside option A's text, which is why p7 answered A wherever the tick came last.
 */
export function splitOptionsOnOneLine(line: string): Array<{ label: string; text: string }> {
  const value = String(line || '');
  let markers = [...value.matchAll(/(?:^|\s)([أ-يa-fA-F])\s*[\)\.]\s*/gu)];
  // The dash form ("a- Buller b- Doe") is how a whole organised bank prints its two option columns.
  // A dash is also ordinary punctuation inside a stem, so dash markers are only believed when their
  // labels run consecutively (a then b, c then d) - a stray "e- mail" never does.
  if (markers.length < 2) {
    const dashed = [...value.matchAll(/(?:^|\s)([a-fA-F])\s*[-:]\s+/gu)];
    const consecutive = dashed.length >= 2 && dashed.every((marker, index) => index === 0
      || marker[1].toLowerCase().charCodeAt(0) === dashed[index - 1][1].toLowerCase().charCodeAt(0) + 1);
    if (consecutive) markers = dashed;
  }
  // An export that puts its option letter in a box prints "A نص الخيار" with no punctuation after the
  // letter. Two or more of those on one line are options; a single one is just a word starting with a
  // letter, which is why the bare form is only accepted in company. But a line that already carries
  // a punctuated marker is one option whose text may hold bare single letters as words - "A. Placing
  // a large drop of semen on a slide" split at every "a" and came back as two options - so the bare
  // form is only read when no punctuated marker exists, and its labels must run in order (A B C…),
  // never repeat: a repeated label is a word, not an option.
  if (markers.length === 0) {
    const bare = [...value.matchAll(/(?:^|\s)([A-Fa-f]|[أبجد])\s+/gu)];
    const order = 'abcdefأبجد';
    const inOrder = bare.every((marker, index) => index === 0
      || order.indexOf(marker[1].toLowerCase()) > order.indexOf(bare[index - 1][1].toLowerCase()));
    if (inOrder) markers = bare;
  }
  if (markers.length < 2) return [];
  const pieces: Array<{ label: string; text: string }> = [];
  markers.forEach((marker, index) => {
    const start = (marker.index || 0) + marker[0].length;
    const end = index + 1 < markers.length ? (markers[index + 1].index || 0) : value.length;
    const text = value.slice(start, end).trim();
    if (text) pieces.push({ label: marker[1], text });
  });
  return pieces;
}

const ORDINAL_OPTION = /^\s*(أولاً|أولا|ثانياً|ثانيا|ثالثاً|ثالثا|رابعاً|رابعا|خامساً|خامسا|سادساً|سادسا)\s*[\)\.\-:]\s*(.+)$/u;
const ORDINAL_LABEL: Record<string, string> = {
  'أولاً': 'أ', 'أولا': 'أ', 'ثانياً': 'ب', 'ثانيا': 'ب', 'ثالثاً': 'ج', 'ثالثا': 'ج',
  'رابعاً': 'د', 'رابعا': 'د', 'خامساً': 'ه', 'خامسا': 'ه', 'سادساً': 'و', 'سادسا': 'و',
};

function stripOptionMarker(line: string): { label: string; text: string } | null {
  const ordinal = line.match(ORDINAL_OPTION);
  if (ordinal) return { label: ORDINAL_LABEL[ordinal[1]], text: ordinal[2].trim() };
  const arabic = line.match(ARABIC_OPTION);
  if (arabic) return { label: arabic[1], text: arabic[2].trim() };
  const numeric = line.match(NUMERIC_OPTION);
  if (numeric) return { label: numeric[1], text: numeric[2].trim() };
  const bullet = line.match(BULLET_OPTION);
  if (bullet) return { label: '', text: bullet[1].trim() };
  return null;
}

/** Roman numerals as a question number: a scan of p5 numbers I to XIV, and none of them were read. */
const ROMAN_START = /^\s*(?:[\(\[]\s*)?([IVX]{1,4})\s*[\)\.\-:]\s+(.*)$/u;
const ROMAN_VALUE: Record<string, number> = { I: 1, V: 5, X: 10 };
function romanToNumber(token: string): number {
  let total = 0;
  const letters = token.toUpperCase();
  for (let index = 0; index < letters.length; index += 1) {
    const value = ROMAN_VALUE[letters[index]] ?? 0;
    const next = ROMAN_VALUE[letters[index + 1]] ?? 0;
    total += value < next ? -value : value;
  }
  return total;
}

/** Read a question number from a line, including the bidi-reversed shape and a Roman numeral. */
/**
 * Repair the bidi-reversed option marker: "FSH )أ" is "أ) FSH".
 *
 * A right-to-left run inside a left-to-right line comes out of the text layer with the marker after the
 * text, and the parser then sees no option at all. p4's two unresolved Arabic rows were exactly this:
 * "FSH )أ LH ) ب * ج) البروجسترون" - options أ and ب were invisible, and the star that marks ب landed
 * next to ج.
 */
export function repairReversedOptionMarkers(line: string): string {
  // The mark can sit between the bracket and the label: p4's Q8 arrives as ") *أ مرة واحدة" - a reversed
  // marker with the star inside it - so the mark characters are allowed before the label.
  // The mark travels with the option it belongs to: a repaired marker that dropped the star would read
  // as an unmarked option, which is how p4's Q8 lost the paper's own answer.
  const withMark = (mark: string, label: string, text: string) => (mark ? `${label}) ${text} *` : `${label}) ${text}`);
  const value = String(line || '');
  // One reversed marker at the end of the line owns everything before it, not only the last word:
  // "21 يوم )ب ✓" is option ب whose text is "21 يوم". Capturing one token left the 21 in front of
  // the repaired marker, so the option read as stem text and its tick was lost.
  const singleReversed = value.match(/^\s*(.+?)\s+\)\s*([*٭✓✔☑√])?\s*([أ-يa-fA-F])\s*([✓✔☑√])?\s*$/u);
  if (singleReversed && !/[؟?]\s*$/.test(singleReversed[1].trim())) {
    return withMark(singleReversed[2] || singleReversed[4] || '', singleReversed[3], singleReversed[1].trim());
  }
  // Badge cards also print "1945 ب)": text first, then the chip label and its bracket.
  const chipLabelAfterText = value.match(/^\s*(.+?)\s+([أ-يa-fA-F])\)\s*([✓✔☑√])?\s*$/u);
  if (chipLabelAfterText
    && chipLabelAfterText[1].trim().split(/\s+/).length <= 6
    && !/[؟?:：]\s*$/.test(chipLabelAfterText[1].trim())) {
    return withMark(chipLabelAfterText[3] || '', chipLabelAfterText[2], chipLabelAfterText[1].trim());
  }
  // Badge cards print the chip after its text: "30 مادة (د ✓" and "1948 (أ) ✓".
  const chipAfterText = value.match(/^\s*(.+?)\s+\(\s*([أ-يa-fA-F])\s*\)?\s*([✓✔☑√])?\s*$/u);
  if (chipAfterText
    && chipAfterText[1].trim().split(/\s+/).length <= 8
    && !/[؟?]\s*$/.test(chipAfterText[1].trim())) {
    return withMark(chipAfterText[3] || '', chipAfterText[2], chipAfterText[1].trim());
  }
  return value
    .replace(/(\S+)\s+\)\s*([*٭✓✔☑√])?\s*([أ-يa-fA-F])(?=\s|$)/gu, (_all, text: string, mark: string, label: string) => withMark(mark, label, text))
    .replace(/^\s*\)\s*([*٭✓✔☑√])?\s*([أ-يa-fA-F])\s+(.*)$/u, (_all, mark: string, label: string, text: string) => withMark(mark, label, text));
}

export function readQuestionNumber(line: string): { number: number; rest: string } | null {
  const reversed = line.match(NUMBER_REVERSED);
  if (reversed) return { number: Number(reversed[2]), rest: reversed[3].trim() };
  const roman = line.match(ROMAN_START);
  if (roman) {
    const number = romanToNumber(roman[1]);
    // A Roman numeral only counts when it is one: "I." is question one, "IV." is four, and a stray
    // capital "C" is not a question at all.
    if (number >= 1 && number <= 60) return { number, rest: roman[2].trim() };
  }
  const straight = line.match(NUMBER_START);
  if (!straight) return null;
  // A numbered line that is really an option (`1) 18 يوم`) is settled by the caller: a number that is
  // the next expected question number opens a block, and one that is not stays inside the block above.
  return { number: Number(straight[1]), rest: straight[2].trim() };
}

/**
 * Rewrite a question number written with the dash in front of it into the shape the reader knows.
 *
 * A Word file often numbers its questions `-1In animal production...` and `-2 When coping...`: the
 * dash comes first and the number is glued to the stem. Neither shape is a question number to the
 * reader, so a whole opening block can be read as unnumbered preamble and never extracted. Only a
 * line that is clearly a stem is rewritten - the text after the number has to be a sentence - so a
 * dash bullet such as `- 5 days` or a range such as `-2 to 3 days` is left exactly as it is.
 */
export function repairLeadingDashNumbering(text: string): string {
  if (!text || text.indexOf('-') < 0) return text;
  return text.split(/(\r?\n)/).map(part => {
    if (/^\r?\n$/.test(part)) return part;
    const match = part.match(/^\s*[-\u2013]\s*(\d{1,3})(?!\d)\s*(.+)$/u);
    if (!match) return part;
    const rest = match[2].trim();
    const looksLikeStem = rest.length >= 12 && (/[:?]/.test(rest) || rest.length >= 40);
    if (!looksLikeStem) return part;
    return `${match[1]}- ${rest}`;
  }).join('');
}

/** Whether the text looks like a numbered question paper at all. */
export function looksNumbered(value: string): boolean {
  const lines = normalizeAnalyserText(value).split(/\r?\n/);
  let count = 0;
  for (const line of lines) if (readQuestionNumber(line)) count += 1;
  return count >= 3;
}

function parseWordingKey(text: string): Map<number, string> {
  // A key can state the answer's wording instead of its letter ("1- القاهرة"). Only read after a key
  // heading: without one, every numbered question line would look like a wording entry.
  const wording = new Map<number, string>();
  const headingAt = Math.max(
    text.lastIndexOf('مفتاح الإجابات'), text.lastIndexOf('مفتاح الاجابات'),
    text.lastIndexOf('مفتاح الإجابة'), text.lastIndexOf('مفتاح الاجابة'),
    text.lastIndexOf('الإجابات الصحيحة'), text.lastIndexOf('الاجابات الصحيحة'),
    text.lastIndexOf('Answer Key'), text.lastIndexOf('answer key'),
  );
  if (headingAt < 0) return wording;
  for (const raw of text.slice(headingAt).split(/\r?\n/)) {
    const match = raw.trim().match(/^(\d{1,3})\s*[-–—\.:)]\s*(\S.*)$/u);
    if (!match) continue;
    const rest = match[2].trim();
    if (/^[أ-يa-fA-F]$/.test(rest)) continue; // a letter entry, parseKey's job
    const number = Number(match[1]);
    if (number >= 1 && number <= 400 && !wording.has(number)) wording.set(number, rest);
  }
  return wording;
}

function parseNumericKey(text: string): Map<number, number> {
  // Some keys name the option by number ("1-2" = question 1, second option). Only after a key
  // heading, and only on lines that are nothing but such entries, so a range in prose is never a key.
  const numeric = new Map<number, number>();
  const headingAt = Math.max(
    text.lastIndexOf('مفتاح الإجابات'), text.lastIndexOf('مفتاح الاجابات'),
    text.lastIndexOf('مفتاح الإجابة'), text.lastIndexOf('مفتاح الاجابة'),
    text.lastIndexOf('الإجابات الصحيحة'), text.lastIndexOf('الاجابات الصحيحة'),
    text.lastIndexOf('Answer Key'), text.lastIndexOf('answer key'),
  );
  if (headingAt < 0) return numeric;
  for (const raw of text.slice(headingAt).split(/\r?\n/)) {
    const line = raw.trim();
    const entries = [...line.matchAll(/(\d{1,3})\s*[-–—]\s*([1-6])(?!\d)/gu)];
    if (!entries.length) continue;
    const rest = line.replace(/(\d{1,3})\s*[-–—]\s*([1-6])(?!\d)/gu, '');
    if (/[\p{L}\p{N}]/u.test(rest)) continue;
    for (const entry of entries) {
      const number = Number(entry[1]);
      if (number >= 1 && number <= 400 && !numeric.has(number)) numeric.set(number, Number(entry[2]) - 1);
    }
  }
  return numeric;
}

function parseKey(text: string): Map<number, string> {
  const key = new Map<number, string>();
  // The key lives at the end: everything after the last occurrence of a key heading.
  const headingAt = Math.max(
    text.lastIndexOf('مفتاح الإجابات'),
    text.lastIndexOf('مفتاح الاجابات'),
    text.lastIndexOf('مفتاح الإجابة'),
    text.lastIndexOf('مفتاح الاجابة'),
    text.lastIndexOf('الإجابات الصحيحة'),
    text.lastIndexOf('الاجابات الصحيحة'),
    text.lastIndexOf('Answer Key'),
    text.lastIndexOf('answer key'),
  );
  const scope = headingAt >= 0 ? text.slice(headingAt) : text;
  for (const raw of scope.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) continue;
    // An option whose text is a number is not a key row: "A) 20%" reads as the letter A against the
    // number 20. A key row carries a bare letter and nothing else on the line.
    if (NUMERIC_VALUE_OPTION.test(line)) continue;
    // A key row is nothing but entries. A question line also starts with a number ("13. في الحمض"), so
    // whatever is left of the line after its entries decides: a row leaves only punctuation behind, a
    // question leaves words. Without this, every question line became an entry and a paper with no key
    // at all came back with one.
    const entries = readKeyRow(line);
    for (const [number, letter] of entries) {
      if (!Number.isFinite(number) || number < 1 || number > 400) continue;
      if (!key.has(number)) key.set(number, letter);
    }
  }
  return key;
}

function letterIndex(label: string): number {
  // The first option is written أ or ا depending on the paper; both mean the first.
  const letters = ['أ', 'ب', 'ج', 'د', 'ه', 'و', 'ز', 'ح', 'ط', 'ي'];
  const latin = ['a', 'b', 'c', 'd', 'e', 'f'];
  const normalized = label === 'ا' ? 'أ' : label;
  const arabicAt = letters.indexOf(normalized);
  if (arabicAt >= 0) return arabicAt;
  const latinAt = latin.indexOf(label.toLowerCase());
  return latinAt >= 0 ? latinAt : -1;
}

/**
 * Split the document into question blocks and read each one.
 *
 * A block starts at a line that reads as a question number and whose number is either the first seen or
 * one more than the last: a stray number in prose does not open a block, and neither does a number
 * inside an option line.
 */
export interface AnalyserOptions {
  /**
   * The document as lines that know whether the file set them in a heavier face, from the PDF's font
   * data. Preferred over a plain string: matching bold by text alone marks every question that happens
   * to share an option's wording, and exam papers repeat their option sets on purpose.
   */
  lines?: Array<{ text: string; bold: boolean; red?: boolean }>;
  /** Kept for callers that only have the text: bold matched by wording, which is ambiguous. */
  boldLines?: string[];
}

type AnalyserLine = { text: string; bold: boolean; red?: boolean };

const TF_SECTION_HEADING = /true\s*(?:&|and)\s*false|أسئلة\s+(?:ال)?صح|صح\s*(?:و|أو)\s*خطأ/iu;
const ESSAY_SECTION_HEADING = /short\s+notes|essay\s+questions|أسئلة\s+مقالية|المقالي/iu;
const TF_ROW = /^(\d{1,3})\s+(.+?)\s*[✔✘✓✗]\s*(TRUE|FALSE)\s*$/iu;
const TF_ROW_BARE = /^(\d{1,3})\s*[✔✘✓✗]\s*(TRUE|FALSE)\s*$/iu;

/**
 * A true/false table prints its answer in a column of its own: "15  A statement.   ✔ TRUE", with the
 * number carrying no punctuation, so no block ever opened and a whole section vanished. A wrapped
 * statement is stranger still - first line plain, then "15 ✔ TRUE" (number and answer centred on the
 * row), then the continuation. Rows are rewritten into the canonical numbered-stem + Answer: shape
 * the rest of the analyser already reads.
 */
function expandTfTableLines(list: AnalyserLine[]): AnalyserLine[] {
  const out: AnalyserLine[] = [];
  let inTf = false;
  let index = 0;
  const plain: string[] = [];
  const emit = (number: string, statement: string, answer: string) => {
    out.push({ text: `${number}. ${statement.trim()}`, bold: false });
    out.push({ text: `Answer: ${answer.toUpperCase()}`, bold: false });
  };
  while (index < list.length) {
    const line = list[index];
    const text = line.text.trim();
    if (TF_SECTION_HEADING.test(text)) { inTf = true; plain.length = 0; out.push(line); index += 1; continue; }
    if (inTf && /^\s*(?:part|section|unit)\b/iu.test(text)) {
      // A true/false section that prints canonical questions instead of a table buffered its lines
      // waiting for a row that never came; hand them back untouched.
      for (const held of plain) out.push({ text: held, bold: false });
      inTf = false; plain.length = 0; out.push(line); index += 1; continue;
    }
    if (!inTf) { out.push(line); index += 1; continue; }
    if (!text || /^#?\s*statement\b.*\banswer\s*$/iu.test(text) || /^page\s+\d+\s+of\s+\d+$/iu.test(text)) { index += 1; continue; }
    const row = text.match(TF_ROW);
    if (row && row[2].split(/\s+/).length >= 2) {
      emit(row[1], [...plain, row[2]].join(' '), row[3]);
      plain.length = 0;
      index += 1;
      continue;
    }
    const bare = text.match(TF_ROW_BARE);
    if (bare) {
      // The statement started above the number; its continuation sits below, before the next row.
      // Plain lines after this row belong to it, except a last plain line that the next bare row
      // needs as its own first line.
      const following: string[] = [];
      let look = index + 1;
      while (look < list.length) {
        const next = list[look].text.trim();
        if (!next || /^page\s+\d+\s+of\s+\d+$/iu.test(next) || /^#?\s*statement\b.*\banswer\s*$/iu.test(next)) { look += 1; continue; }
        if (TF_ROW.test(next) || TF_ROW_BARE.test(next) || /^\s*(?:part|section|unit)\b/iu.test(next)) break;
        following.push(next);
        look += 1;
      }
      const nextIsBare = look < list.length && TF_ROW_BARE.test(list[look].text.trim());
      const continuation = nextIsBare && following.length ? following.slice(0, -1) : following;
      const held = nextIsBare && following.length ? [following[following.length - 1]] : [];
      emit(bare[1], [...plain, ...continuation].join(' '), bare[2]);
      plain.length = 0;
      plain.push(...held);
      index = look;
      continue;
    }
    plain.push(text);
    index += 1;
  }
  for (const held of plain) out.push({ text: held, bold: false });
  return out;
}

export function analyseQuestionPaper(
  transcription: string | AnalyserLine[],
  options: AnalyserOptions = {},
): AnalyserResult {
  const inputLines: AnalyserLine[] = Array.isArray(transcription)
    ? transcription.map(line => ({ text: normalizeAnalyserText(line.text), bold: Boolean(line.bold), red: Boolean(line.red) }))
    : normalizeAnalyserText(transcription).split(/\r?\n/).map(line => ({ text: line, bold: false }));
  // A line that carries the stem and then something else ("...الأبقار؟ ملج") is one line only because
  // the renderer put both on the same baseline. The question mark ends the stem, so the rest belongs on
  // its own line: without this the stem keeps the fragment and stops matching the paper's own question.
  const splitAfterQuestion = (list: AnalyserLine[]): AnalyserLine[] => {
    const out: AnalyserLine[] = [];
    for (const line of list) {
      const at = line.text.indexOf('؟');
      if (at >= 10 && line.text.slice(at + 1).trim()) {
        out.push({ text: line.text.slice(0, at + 1).trim(), bold: line.bold });
        out.push({ text: line.text.slice(at + 1).trim(), bold: line.bold });
        continue;
      }
      out.push(line);
    }
    return out;
  };
  const lines = expandTfTableLines(splitAfterQuestion(inputLines.filter(line => !PAGE_MARKER.test(line.text.trim()))));
  const text = lines.map(line => line.text).join('\n');
  const key = parseKey(text);
  const wordingKey = parseWordingKey(text);
  const numericKey = parseNumericKey(text);
  // Whitespace is the one thing two extractions of the same line never agree on, so the bold set is
  // compared with the spaces removed.
  const boldKey = (value: string) => stripMarks(value).replace(/\s+/g, '');
  const boldSet = new Set<string>();
  for (const line of options.boldLines || []) {
    const key = boldKey(line);
    if (key) boldSet.add(key);
    // A bold line usually carries its option label ("أ) 23.3 ملجم/كجم"); the option's own text does not.
    const stripped = stripOptionMarker(line);
    if (stripped) {
      const inner = boldKey(stripped.text);
      if (inner) boldSet.add(inner);
    }
  }

  type Block = { number: number; lines: AnalyserLine[]; section?: string };
  const blocks: Block[] = [];
  // Set when the document had no usable numbering and was segmented on shape alone: a paper read that
  // way is one we know little about, so only an explicit mark or a key may settle an answer.
  let shapeSegmented = false;
  let current: Block | null = null;
  let expected = 1;
  // Set by a column break: the next numbered line opens a block whatever its number is.
  let restart = false;
  // The step between consecutive questions, read from the paper's own numbering.
  let stride = 1;
  let strideKnown = false;
  let numbering = 'western';
  // Badge cards print the stem above a badge that stands alone, so wordy lines seen before a block
  // opens are kept for that block instead of being dropped as preamble.
  let pendingStem: AnalyserLine[] = [];
  let currentSection: string | undefined;
  const SECTION_HEADING = /^\s*(?:القسم|الجزء|section|part|unit)(?:\s|:|：|$)/iu;

  for (const rawLine of lines) {
    if (!rawLine.text.trim()) continue;
    // Repair a bidi-reversed marker before anything reads the line, so an option is never invisible.
    // Run it on every line rather than only when a cheap test matches: the test missed a marker with the
    // star inside it (") *أ مرة واحدة"), so the repair never ran and the option was read as stem text.
    const line = { ...rawLine, text: repairReversedOptionMarkers(rawLine.text) };
    // A two-column sheet numbers down each column, so the left column reads 1, 3, 5 and the right one
    // starts again at 2. The break says the next number opens a block whatever it is; without it every
    // right-column question was appended to the last left-column block.
    if (line.text.trim() === COLUMN_BREAK) { restart = true; continue; }
    // The printed key at the end is not part of the last question: its rows read as numeric options
    // and polluted Q65. Close the block; a later numbered question can still open a new one.
    if (blocks.length && KEY_HEADING.test(line.text)) { current = null; continue; }
    // A new section may restart its numbering at 1. The heading is the paper saying so; without
    // honouring it, the whole second section was appended to the last question of the first.
    if (SECTION_HEADING.test(line.text) || ESSAY_SECTION_HEADING.test(line.text) || TF_SECTION_HEADING.test(line.text)) {
      currentSection = ESSAY_SECTION_HEADING.test(line.text) ? 'essay'
        : TF_SECTION_HEADING.test(line.text) ? 'tf'
        : /multiple\s+choice|اختيار\s+من\s+متعدد/iu.test(line.text) ? 'mcq' : undefined;
      if (blocks.length) { restart = true; current = null; pendingStem = []; }
      continue;
    }
    const read = readQuestionNumber(line.text);
    // A two-column sheet numbers down each column - 1, 3, 5 on the left and 2, 4, 6 on the right - so the
    // step between questions is read from the paper's own first two, not assumed to be one. Without it
    // every second question was appended to the block above and p4's stems arrived cut in half.
    const lastNumber = blocks.length ? blocks[blocks.length - 1].number : 0;
    const candidate = read ? read.number : 0;
    const learnsStride = Boolean(read) && !strideKnown && blocks.length >= 1
      && candidate > lastNumber && candidate - lastNumber <= 3;
    // Numeric options are numbered too: "1) ضلعان / 2) ثلاثة أضلاع" inside question 1 must not open
    // question 2 at its second option. A candidate that continues the numeric-option sequence
    // directly above it stays an option; the real next question does not continue that sequence.
    const previousLine = current?.lines[current.lines.length - 1]?.text || '';
    const previousNumericOption = previousLine.match(NUMERIC_OPTION);
    const numericOptionSequence = Boolean(current && read && NUMERIC_OPTION.test(line.text)
      && previousNumericOption && Number(previousNumericOption[1]) === candidate - 1);
    // A block that already carries its options (or its printed answer) is complete: the next numbered
    // stem opens a question even when numbering is sparse (5, 9, 14 - a subset paper) or repeats a
    // number by typo (two Q2s). A numbered sub-list inside an unfinished stem does not, because the
    // block above it has no options yet.
    const currentComplete = Boolean(current && (current.lines.filter(entry => isOptionLine(entry.text)).length >= 2
      || current.lines.some(entry => ANSWER_LABEL.test(entry.text))));
    const readRest = read?.rest ?? '';
    // In an essay section the model answer is itself a numbered list ("1- Species. 2- Breed."):
    // only a numbered line that asks something opens the next question there.
    const essayListItem = currentSection === 'essay' && blocks.length > 0 && !/\?\s*$/.test(readRest.trim());
    const opens = Boolean(read) && !numericOptionSequence && !essayListItem && (blocks.length === 0
      ? candidate <= 3 || (readRest.length >= 12 && /[؟?:]/u.test(readRest))
      : restart
        ? true
        : candidate === lastNumber + stride || learnsStride
          || (currentComplete && candidate >= lastNumber && readRest.length >= 8));
    if (read && opens) {
      if (line.text.includes('١') || line.text.includes('۱')) numbering = 'arabic-indic';
      if (!strideKnown && blocks.length >= 1) {
        const step = read.number - lastNumber;
        if (step >= 1 && step <= 3) { stride = step; strideKnown = true; }
      }
      // A badge standing alone takes the stem printed above it: pending lines before the first
      // block, or trailing wordy lines that were appended to the previous card after its options.
      let openingLines: AnalyserLine[] = read.rest ? [{ text: read.rest, bold: line.bold }] : [];
      if (!read.rest) {
        if (pendingStem.length) openingLines = pendingStem;
        else if (current) {
          const trailing: AnalyserLine[] = [];
          const hasOptionsOrAnswer = current.lines.some(entry => isOptionLine(entry.text) || ANSWER_LABEL.test(entry.text));
          while (hasOptionsOrAnswer && current.lines.length) {
            const last = current.lines[current.lines.length - 1];
            if (isOptionLine(last.text) || ANSWER_LABEL.test(last.text) || readQuestionNumber(last.text)) break;
            trailing.unshift(current.lines.pop() as AnalyserLine);
          }
          // Only move a short stem, never a paragraph of explanation.
          if (trailing.length && trailing.length <= 3) openingLines = trailing;
          else current.lines.push(...trailing);
        }
      }
      pendingStem = [];
      current = { number: read.number, lines: openingLines, section: currentSection };
      blocks.push(current);
      expected = read.number + 1;
      restart = false;
      continue;
    }
    if (current) current.lines.push(line);
    else if (!isOptionLine(line.text) && !ANSWER_LABEL.test(line.text)) pendingStem.push(line);
  }

  // A paper can carry no question numbers at all (an English sheet, or an export whose list numbering
  // was lost). No number then says where one question ends, but the shape does: a line that is not an
  // option, followed by option lines, opens a question. Used only when the numbering produced almost
  // nothing, so a numbered paper keeps exactly the reading it had.
  const optionLines = lines.filter(line => isOptionLine(line.text)).length;
  // How many numbered blocks actually read like questions, i.e. carry options of their own. Counting
  // blocks alone is not enough: an English paper's essay lists ("1- Spontaneous ovulation ...") are
  // numbered too, so a handful of blocks can exist while every question on the page is still missed.
  const questionShapedBlocks = blocks.filter(block => block.lines.filter(line => isOptionLine(line.text)).length >= 2).length;
  // A real question carries about four option lines, so a numbered reading that finds fewer than one
  // question per eight option lines has left the paper's questions outside its blocks.
  if (optionLines >= 8 && questionShapedBlocks * 8 < optionLines) {
    shapeSegmented = true;
    blocks.length = 0;
    let pending: AnalyserLine[] = [];
    let sawOption = false;
    const closeBlock = () => {
      if (pending.length) blocks.push({ number: blocks.length + 1, lines: pending });
      pending = [];
      sawOption = false;
    };
    for (const line of lines) {
      if (!line.text.trim()) continue;
      const numberedStem = readQuestionNumber(line.text);
      // "7. The regression of ... is caused by:" is a stem that happens to start with a number, not an
      // option; the option reader would otherwise swallow it as one.
      const opensStem = Boolean(numberedStem && /[?:]\s*$/u.test(numberedStem.rest));
      const isOption = isOptionLine(line.text) && !opensStem;
      // "Answer: B" under the options is part of that question, not the start of the next one.
      // Closing before it handed the label to the following block, which then lost its last options.
      if (!isOption && sawOption && !ANSWER_LABEL.test(line.text)) closeBlock();
      pending.push(opensStem && numberedStem ? { text: numberedStem.rest, bold: line.bold } : line);
      if (isOption) sawOption = true;
    }
    closeBlock();
    // A running header at the top ("Delta University / Veterinary medicine") is not part of the first
    // question: drop leading lines that are short and do not read like a stem.
    const first = blocks[0];
    if (first) {
      while (first.lines.length > 1
        && first.lines[0].text.trim().length < 60
        && !isOptionLine(first.lines[0].text)
        && !ANSWER_LABEL.test(first.lines[0].text)
        && !/[?:؟…]\s*$/u.test(first.lines[0].text.trim())) first.lines.shift();
    }
  }

  // A key that covers a small part of the paper is not this paper's key: it is what a few option lines
  // and page numbers looked like. Dropping it is the safe side - an absent answer is better than a
  // confident wrong one.
  if ((key.size || wordingKey.size || numericKey.size) && blocks.length >= 4
    && (key.size + wordingKey.size + numericKey.size) * 3 < blocks.length) {
    key.clear(); wordingKey.clear(); numericKey.clear();
  }
  const questions: AnalyserQuestion[] = [];
  // A key names answers by number; when numbering restarts, one key entry cannot say which
  // section's question it belongs to, so it settles neither rather than answering both.
  const numberCounts = new Map<number, number>();
  for (const block of blocks) numberCounts.set(block.number, (numberCounts.get(block.number) || 0) + 1);
  for (const block of blocks) {
    // An essay section prints the model answer under the question, often as a numbered list. Those
    // list items are the answer, never options: reading them as options turned every enumerate
    // question into a garbled MCQ whose "correct" option somebody then had to invent.
    if (block.section === 'essay') {
      const texts = block.lines.map(entry => entry.text.trim()).filter(Boolean)
        .filter(text => !/^page\s+\d+\s+of\s+\d+$/iu.test(text));
      const stemEnd = texts.findIndex(text => /\?\s*$/.test(text));
      const stemPart = stemEnd >= 0 ? texts.slice(0, stemEnd + 1) : texts.slice(0, 1);
      let answerPart = stemEnd >= 0 ? texts.slice(stemEnd + 1) : texts.slice(1);
      // A sub-heading for the next topic ("MANAGEMENT OF HORSE") trails the previous answer.
      while (answerPart.length && /^[A-Z][A-Z\s&]{3,40}$/.test(answerPart[answerPart.length - 1])) answerPart.pop();
      const modelAnswer = answerPart.join(' ')
        .replace(/^\s*(?:answer|الإجابة|الاجابة)\s*[:：-]\s*/iu, '')
        .replace(/\s+/g, ' ').trim();
      const reasons: string[] = [];
      if (!modelAnswer) reasons.push('no answer found in the text');
      questions.push({
        number: block.number,
        text: stripMarks(stemPart.join(' ')).trim(),
        type: 'essay',
        options: [],
        correctIndex: null,
        ...(modelAnswer ? { modelAnswer } : {}),
        answerSource: modelAnswer ? 'label' : 'none',
        section: block.section,
        needsModel: reasons.length > 0,
        reasons,
        rawText: [block.number ? `${block.number}.` : '', ...block.lines.map(line => line.text)].join(' ').trim(),
      });
      continue;
    }
    const reasons: string[] = [];
    const stemLines: string[] = [];
    const options_list: AnalyserOption[] = [];
    // Bold says which option is the answer only when it singles ONE option out. A paper that sets its
    // whole option block in a heavier face (dr-mona does, and its red answer mark is not in the text at
    // all) marks nothing by weight, and taking the last bold line as the answer confirmed a wrong one.
    const boldOptions: number[] = [];
    // A key printed in red marks its answer that way far more often than by weight.
    const redOptions: number[] = [];
    let labelAnswer = '';
    for (const line of block.lines) {
      const label = line.text.match(ANSWER_LABEL);
      if (label) {
        // The sheet states its answer in words. It is the answer, not part of the stem or an option.
        labelAnswer = label[1].trim();
        continue;
      }
      // Once the sheet has stated its answer under its options, the rest of the block is explanation
      // prose, not stem or options. With no options the label is an essay's model answer, and a
      // wrapped continuation line belongs to that answer rather than back into the stem.
      if (labelAnswer && options_list.length >= 2) continue;
      if (labelAnswer && labelAnswer.split(/\s+/).length >= 3 && options_list.length === 0 && !stripOptionMarker(line.text)) {
        labelAnswer = `${labelAnswer} ${line.text.trim()}`.trim();
        continue;
      }
      // True/false options can share one line with no letters at all: "صح / خطأ", "True / False".
      const tfInline = line.text.trim().match(/^(صح|صحيح|خطأ|خاطئ|True|False)\s*([✓✔☑√])?\s*\/\s*(صح|صحيح|خطأ|خاطئ|True|False)\s*([✓✔☑√])?$/iu);
      if (tfInline && stemLines.length && !options_list.length) {
        options_list.push({ label: 'أ', text: tfInline[1], marked: Boolean(tfInline[2]) });
        options_list.push({ label: 'ب', text: tfInline[3], marked: Boolean(tfInline[4]) });
        continue;
      }
      const leading = takeLeadingMark(line.text);
      const option = stripOptionMarker(leading.rest);
      // A row of options that share one line ("A نص الخيار B نص الخيار") is read before the single-option
      // test, because its first marker carries no punctuation for that test to recognise.
      const pieces = splitOptionsOnOneLine(line.text);
      if (pieces.length > 1 && stemLines.length) {
        for (const piece of pieces) {
          options_list.push({ label: piece.label, text: stripMarks(piece.text), marked: markedLine(piece.text) });
        }
        continue;
      }
      // An option line only counts once the stem has started and the marker looks like an option.
      if (option && stemLines.length && (option.label || options_list.length || BULLET_OPTION.test(leading.rest))) {
        // Two options can share one line in either script ("A) 20% B) 25% ✓"). Taking the whole line as
        // one option lost the second one and gave its tick to the first - p7 answered A on every row
        // where the tick sat after option B. Split the line at its markers first.
        const pieces = splitOptionsOnOneLine(line.text);
        if (pieces.length > 1) {
          for (const piece of pieces) {
            options_list.push({ label: piece.label, text: stripMarks(piece.text), marked: markedLine(piece.text) });
          }
          continue;
        }
        const text = stripMarks(option.text);
        options_list.push({
          label: option.label,
          text,
          // A shape-segmented paper is one we know little about, so only a real tick settles an option
          // there: a leading bullet or a stray asterisk is layout, not an answer mark.
          marked: shapeSegmented ? /[\u2713\u2714\u2611\u221a]/u.test(line.text) : (leading.marked || markedLine(leading.rest)),
        });
        // The file set this option in a heavier face: on a paper that marks by weight, that is the answer.
        if (line.bold) boldOptions.push(options_list.length - 1);
        if (line.red) redOptions.push(options_list.length - 1);
        continue;
      }
      // A wrapped option continues on the next plain line: "توفير علف متوازن / وماء نظيف باستمرار"
      // or "...on a / slide and observing it". A continuation starts with a conjunction or
      // preposition, or lower-case; a fresh explanation sentence does not, so it is not swallowed.
      if (options_list.length && !labelAnswer && !option) {
        const continuation = line.text.trim();
        const lastOption = options_list[options_list.length - 1];
        if (/^(?:و|أو\s|ل|في\s|من\s|إلى\s|على\s|مع\s)/u.test(continuation) || /^(?:and|or|to|for|with)\b/iu.test(continuation)
          || /^[a-z]/.test(continuation)
          || /[,،;؛]$/.test(lastOption.text.trim())) {
          lastOption.text = `${lastOption.text} ${stripMarks(continuation)}`.trim();
          if (markedLine(continuation)) lastOption.marked = true;
          continue;
        }
      }
      // A stem that already ends in a question mark is complete. The next plain line is a fragment the
      // renderer put on the same baseline ("...الأبقار؟ ملج") or the start of the next question; joining
      // it onto the stem is what made 13 rows stop matching the paper's own wording.
      // A stem that already ends in a question mark is complete, so a following fragment ("ملج") is not
      // part of it. A line that carries an option marker is kept: a bidi run can scramble an option line
      // ("ملجأ( م 36.0/كجم") so that its marker is not at the start, and the inline splitter below still
      // finds the options inside the joined text.
      if (stemLines.length
        && /[؟?]\s*$/u.test(stemLines[stemLines.length - 1])
        && !/[أ-ي]\s*[\)\.\(]\s/u.test(line.text)) continue;
      stemLines.push(line.text);
    }
    let stem = stripMarks(stemLines.join(' ')).trim();
    // A paper often runs the options onto one line: "أ) x ب) y ج) z د) w".
    if (stem && options_list.length === 0) {
      // Options run onto one line in either script: "أ) x ب) y" and "A) x B) y". Splitting on Arabic
      // letters only left a Latin line as one option whose text held the rest of the line - and the tick
      // at the end of it, which is why p7 answered A on every row where the tick sat after option B.
      const inline = stem.split(/(?=[أ-ي]\s*[\)\.\(]\s|[A-F]\s*[\)\.]\s)/u);
      if (inline.length >= 3) {
        const first = inline.shift() as string;
        for (const piece of inline) {
          const parsed = stripOptionMarker(piece.trim());
          if (!parsed) continue;
          // A mark printed after an option lands at the START of the next segment when the line is
          // split, so a leading mark belongs to the option before it, not to this one.
          const leadingMark = /^\s*[✓✔☑√\*٭]/u.test(piece) || MARK_TOKENS.some(token => piece.trim().startsWith(token));
          if (leadingMark && options_list.length) options_list[options_list.length - 1].marked = true;
          options_list.push({
            label: parsed.label,
            text: stripMarks(parsed.text),
            marked: !leadingMark && markedLine(piece),
          });
        }
        stem = stripMarks(first).trim();
      }
    }

    // A numbered sub-list inside the stem ("1) Whale 2) Shark" then A-D options) is part of the
    // question, not options. Numeric options with no lettered options after them stay options.
    const firstLettered = options_list.findIndex(option => /^[أ-يa-fA-F]$/u.test(option.label));
    if (firstLettered > 0 && options_list.slice(0, firstLettered).every(option => /^\d+$/.test(option.label))) {
      const sublist = options_list.splice(0, firstLettered)
        .map(option => `${option.label}) ${option.text}`).join(' ');
      stem = `${stem} ${sublist}`.trim();
    }
    // An essay's lettered parts ("ناقش: أ) الأسباب. ب) الوقاية.") are sub-questions, not options: the
    // paper states a long model answer that matches none of them. Fold them back into the stem.
    if (labelAnswer && options_list.length >= 2 && options_list.length <= 3
      && labelAnswer.split(/\s+/).length >= 5
      && !/^[\s(\[]*[أ-يa-fA-F][\s)\].,:-]/u.test(labelAnswer)
      && !options_list.some(option => option.text.trim().toLowerCase() === stripMarks(labelAnswer).trim().toLowerCase())
      && options_list.every(option => option.text.split(/\s+/).length >= 3)) {
      stem = `${stem} ${options_list.map(option => `${option.label}) ${option.text}`).join(' ')}`.trim();
      options_list.length = 0;
    }
    const optionWords = options_list.map(option => stripMarks(option.text).trim().toLowerCase());
    const trueWords = new Set(['صح', 'صحيح', 'صحيحة', 'true']);
    const falseWords = new Set(['خطأ', 'خطا', 'خاطئ', 'خاطئة', 'false']);
    const tfPair = optionWords.length === 2
      && ((trueWords.has(optionWords[0]) && falseWords.has(optionWords[1]))
        || (falseWords.has(optionWords[0]) && trueWords.has(optionWords[1])));
    const rawLabelWord = stripMarks(labelAnswer).trim().toLowerCase();
    const labelWord = (trueWords.has(rawLabelWord) || falseWords.has(rawLabelWord))
      ? rawLabelWord
      : rawLabelWord.replace(/^[\s(\[]*[أ-يa-fA-F][\s)\].,:-]*\s*/u, '').trim();
    const labelIsTf = trueWords.has(labelWord) || falseWords.has(labelWord);
    const type: AnalyserQuestion['type'] = tfPair
      ? 'tf'
      : options_list.length >= 2
        ? 'mcq'
        : labelIsTf || /^(?:هل|صح|خطأ)(?:\s|$)|^(?:true|false)\b/iu.test(stem) ? 'tf' : 'essay';
    if (type === 'tf' && options_list.length < 2) {
      const english = /[A-Za-z]/.test(stem) && !/[\u0600-\u06FF]/.test(stem);
      const pair = english ? ['True', 'False'] : ['صح', 'خطأ'];
      options_list.push(
        { label: pair[0], text: pair[0], marked: false },
        { label: pair[1], text: pair[1], marked: false },
      );
    }
    const modelAnswer = type === 'essay' && options_list.length === 0 && labelAnswer && !/^[أ-يa-fA-F]$/.test(labelAnswer.trim())
      ? labelAnswer.trim()
      : '';

    let correctIndex: number | null = null;
    let answerSource: AnalyserQuestion['answerSource'] = 'none';
    // By index, not wording: a wrapped option gains its continuation line after the bold was read,
    // so its final text no longer equals the text that was bold.
    const boldOption = !shapeSegmented && boldOptions.length === 1 ? boldOptions[0] : null;
    // Exactly one red option is the paper saying "this is the answer". Several red options are a design
    // choice, not a key, and settle nothing.
    const redAt = redOptions.length === 1 ? redOptions[0] : -1;
    if (redAt >= 0) {
      options_list[redAt].marked = true;
      correctIndex = redAt;
      answerSource = 'marked';
    } else if (boldOption !== null && options_list[boldOption]) {
      options_list[boldOption].marked = true;
    } else if (!Array.isArray(transcription)) {
      // Text-only callers get wording matching, which is ambiguous when a paper repeats an option set.
      for (const option of options_list) {
        if (option.text && boldSet.has(boldKey(option.text))) option.marked = true;
      }
    }
    // The printed answer under the question outranks a tick: a tick can be a student's, the printed
    // line is the paper's own key. When the printed letter and the wording beside it name different
    // options, neither is trusted and the row goes back for review instead of guessing.
    let labelWanted = -1;
    let labelDisagrees = false;
    // A matching/ordering answer names several pairs ("أ-الزئير، ب-النباح"); reading its first letter
    // as THE answer confirmed a wrong single choice. It stays unresolved for review.
    const multiPairLabel = /(?:^|[,،]\s*)[أ-يa-fA-F]\s*[-–—]\s*\S[^,،]*[,،]/u.test(labelAnswer)
      || (labelAnswer.match(/[,،]/g) || []).length >= 2 && /[أ-يa-fA-F]\s*[-–—]/u.test(labelAnswer);
    if (multiPairLabel) labelDisagrees = true;
    else if (labelAnswer && options_list.length) {
      const printedLetter = labelAnswer.match(/^[\s(\[]*([أ-يa-fA-F])\s*[()\[\].,:-]/u)?.[1]
        || (/^[أ-يa-fA-F]$/u.test(labelAnswer.trim()) ? labelAnswer.trim() : '');
      const byLetter = printedLetter ? letterIndex(printedLetter) : -1;
      const textMatches = options_list
        .map((option, index) => ({ option, index }))
        .filter(({ option }) => option.text
          && (option.text === stripMarks(labelAnswer) || option.text.toLowerCase() === labelWord))
        .map(({ index }) => index);
      // Chips may arrive in stream order with أ printed last, so the letter's position is not the
      // option's index. The option carrying that printed label, or the wording beside it, is.
      const byOptionLabel = printedLetter
        ? options_list.findIndex(option => option.label.toLowerCase() === printedLetter.toLowerCase()
          || (printedLetter === 'ا' && option.label === 'أ'))
        : -1;
      const letterTarget = byOptionLabel >= 0 ? byOptionLabel
        : byLetter >= 0 && byLetter < options_list.length ? byLetter : -1;
      if (textMatches.length && letterTarget >= 0 && !textMatches.includes(letterTarget)) labelDisagrees = true;
      else labelWanted = letterTarget >= 0 && textMatches.includes(letterTarget) ? letterTarget
        : textMatches.length ? textMatches[0] : letterTarget;
    }
    const markedAt = options_list.findIndex(option => option.marked);
    const markedCount = options_list.filter(option => option.marked).length;
    let answerConflict = labelDisagrees;
    if (labelWanted >= 0) {
      correctIndex = labelWanted;
      answerSource = 'label';
      if (markedAt >= 0 && markedAt !== labelWanted) answerConflict = true;
    } else if (markedAt >= 0 && markedCount > 1) {
      // Several ticked options is a select-all question; the pipeline carries one correct answer, so
      // confirming the first tick would be a confident wrong answer. Review, don't guess.
      answerConflict = true;
      reasons.push('multiple options marked');
    } else if (markedAt >= 0) {
      correctIndex = markedAt;
      // A shape-segmented paper is one whose structure we could not read from its own numbering, so a
      // mark found in it is not enough to call an answer settled: the row goes back for review instead.
      // A red option is the exception: the paper itself printed the answer, which is a mark we can see.
      const trusted = !shapeSegmented || redAt >= 0;
      if (!trusted) correctIndex = null;
      answerSource = trusted ? 'marked' : 'none';
    } else if (labelDisagrees) {
      reasons.push('printed answer letter and wording disagree');
    } else if (!shapeSegmented && key.has(block.number) && numberCounts.get(block.number) === 1 && options_list.length) {
      // A shape-segmented block carries a number this code invented, so a key entry cannot belong to it.
      const wanted = letterIndex(key.get(block.number) as string);
      if (wanted >= 0 && wanted < options_list.length) {
        correctIndex = wanted;
        answerSource = 'key';
      }
    }
    if (correctIndex === null && !labelDisagrees && !shapeSegmented
      && wordingKey.has(block.number) && numberCounts.get(block.number) === 1 && options_list.length) {
      const wantedText = stripMarks(wordingKey.get(block.number) as string).trim().toLowerCase();
      const at = options_list.findIndex(option => option.text.trim().toLowerCase() === wantedText);
      if (at >= 0) { correctIndex = at; answerSource = 'key'; }
    }
    if (correctIndex === null && !labelDisagrees && !shapeSegmented
      && numericKey.has(block.number) && numberCounts.get(block.number) === 1 && options_list.length) {
      const at = numericKey.get(block.number) as number;
      if (at >= 0 && at < options_list.length) { correctIndex = at; answerSource = 'key'; }
    }
    if (modelAnswer) answerSource = 'label';
    if (correctIndex === null && !modelAnswer) reasons.push('no answer found in the text');
    if (!options_list.length && type !== 'essay') reasons.push('no options found');
    if (!stem) reasons.push('no stem text');

    questions.push({
      number: block.number,
      text: stem,
      type,
      options: options_list,
      correctIndex,
      ...(modelAnswer ? { modelAnswer } : {}),
      ...(answerConflict ? { answerConflict } : {}),
      answerSource,
      ...(block.section ? { section: block.section } : {}),
      needsModel: reasons.length > 0,
      reasons,
      rawText: [block.number ? `${block.number}.` : '', ...block.lines.map(line => line.text)].join(' ').trim(),
    });
  }

  const summary: AnalyserSummary = {
    blocks: blocks.length,
    withOptions: questions.filter(question => question.options.length >= 2).length,
    withAnswer: questions.filter(question => question.correctIndex !== null || Boolean(question.modelAnswer)).length,
    needsModel: questions.filter(question => question.needsModel).length,
    keyEntries: key.size,
    numbering,
  };
  return { questions, summary };
}

/** The analyser's questions in the shape the rest of the pipeline already reads. */
export function analyserToPipelineQuestions(result: AnalyserResult): Array<Record<string, unknown>> {
  return result.questions
    .filter(question => question.text && (question.type === 'essay' || question.options.length >= 2))
    .map(question => {
      const correctAnswer = question.type === 'essay'
        ? question.modelAnswer ?? ''
        : question.correctIndex === null ? '' : question.options[question.correctIndex]?.text ?? '';
      return {
        number: question.number,
        // The paper's own number, trusted: two rows carrying different ones are two questions
        // however alike their stems, and no dedupe pass may merge them.
        paperNumber: question.number,
        ...(question.section ? { paperSection: question.section } : {}),
        text: question.text,
        type: question.type,
        options: question.options.map(option => option.text),
        correctIndex: question.correctIndex === null ? null : question.correctIndex,
        correctAnswer,
        answerSource: question.answerSource === 'none' ? 'none' : question.answerSource,
        reviewRequired: question.needsModel,
        ...(question.needsModel ? { analyserReasons: question.reasons } : {}),
      };
    });
}
