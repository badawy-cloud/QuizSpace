/**
 * Completeness as arithmetic.
 *
 * A transcription of a question paper numbers its own questions. If a part returns fewer rows than
 * the transcription holds numbers, the gap is a set difference, not a judgement call: the numbers are
 * in the text, the rows carry their own numbers, and what is left over is what was never asked for.
 * The gap is asked for once, by number, and whatever survives that is named rather than rounded into
 * a total that hides it.
 */

/** A line that opens with a question number: "40 ليس من أبعاد...", "40) ...", "40. ...", "40 - ...". */
const NUMBERED_LINE = /^\s*(\d{1,3})\s*(?:[).:\-–—]\s*|\s+)\S/u;
/** A line that is only the number: the OCR puts it on its own line on some pages. */
const NUMBER_ONLY_LINE = /^\s*(\d{1,3})\s*$/u;

/** The distinct question numbers the transcription itself carries, in document order. */
export function numberedQuestionsInTranscription(text: string): number[] {
  const seen: number[] = [];
  const known = new Set<number>();
  for (const line of String(text || '').split(/\r?\n/)) {
    const onlyNumber = line.match(NUMBER_ONLY_LINE);
    const match = onlyNumber || line.match(NUMBERED_LINE);
    if (!match) continue;
    if (!onlyNumber) {
      // A key grid ("1 أ 11 د 21 أ 31 أ 41 أ") opens with a number too, but it is a row of letters,
      // not a question. A real stem has words; a grid is mostly single characters.
      const rest = line.replace(/^\s*\d{1,3}\s*/, '').trim().split(/\s+/).filter(Boolean);
      const singles = rest.filter(token => token.length === 1).length;
      if (rest.length < 3 || singles / rest.length >= 0.4) continue;
    }
    const number = Number(match[1]);
    if (!Number.isInteger(number) || number < 1 || number > 400 || known.has(number)) continue;
    known.add(number);
    seen.push(number);
  }
  return seen;
}

/** The number a returned row carries, from its own field or the front of its stem. */
export function rowNumber(row: any): number | null {
  const explicit = row?.number ?? row?.questionNumber ?? row?.n;
  if (typeof explicit === 'number' && Number.isInteger(explicit) && explicit >= 1 && explicit <= 400) return explicit;
  if (typeof explicit === 'string' && /^\s*\d{1,3}\s*$/.test(explicit)) {
    const parsed = Number(explicit.trim());
    if (parsed >= 1 && parsed <= 400) return parsed;
  }
  const match = String(row?.text ?? '').match(/^\s*(\d{1,3})\s*(?:[).:\-–—]\s*|\s+)/u);
  if (!match) return null;
  const parsed = Number(match[1]);
  return parsed >= 1 && parsed <= 400 ? parsed : null;
}

/** Numbers the transcription holds that no returned row covers. */
export function missingQuestionNumbers(numbers: number[], rows: any[]): number[] {
  const covered = new Set<number>();
  for (const row of Array.isArray(rows) ? rows : []) {
    const number = rowNumber(row);
    if (number !== null) covered.add(number);
  }
  return numbers.filter(number => !covered.has(number));
}
