/**
 * The answer each card prints in its own band, as a key the route already knows how to use.
 *
 * Every card on his page prints its answer twice: the chip the reader ticks, and the words under it -
 * "الإجابة الصحيحة: (أ) 1948". When the page is read card by card we have both, and the printed one is
 * the paper's own statement. The route already parses a numbered key table and uses it to fill a key
 * that arrived unmarked and to flag a row where the mark and the table disagree, so the cards' printed
 * answers are handed over in exactly that form instead of a second mechanism beside it.
 */

/** The band a card prints under its chips. */
const PRINTED_ANSWER = /(?:الإجابة\s*الصحيحة|الجواب\s*الصحيح|answer\s*key)\s*[:：]?\s*[(\[]?\s*([اأبجدهوa-f])\s*[)\]]?/iu;

/** The question's own number, as a card prints it: "1", "1.", "١". */
const CARD_NUMBER = /^\s*(?:q\s*)?(\d{1,4}|[\u0660-\u0669]{1,4})\s*(?:[.)\-:]\s*|\s)/iu;

export function toWesternDigits(value: string): string {
  return String(value || '').replace(/[\u0660-\u0669]/gu, digit => String(digit.charCodeAt(0) - 0x0660));
}

/** The answer letter a card prints, as a lower-case letter, or '' when it prints none. */
export function printedAnswerIn(cardText: string): string {
  const match = PRINTED_ANSWER.exec(String(cardText || ''));
  return match ? match[1].toLocaleLowerCase() : '';
}

/** The number a card's own text opens with, or 0 when it opens with something else. */
export function questionNumberInCard(cardText: string): number {
  const match = CARD_NUMBER.exec(String(cardText || '').trim());
  if (!match) return 0;
  const value = Number(toWesternDigits(match[1]));
  return Number.isInteger(value) && value > 0 ? value : 0;
}

export interface PrintedKeyBlock {
  /** The block to append to the page's reading, or '' when the cards gave no usable key. */
  text: string;
  /** How many cards contributed a number and a printed answer. */
  pairs: number;
}

/**
 * A numbered key built from the cards' own printed answers, in the shape the route's table parser
 * reads. Refuses to build one from too few cards: a handful of pairs is a guess, not a key.
 */
export function printedKeyBlock(cardTexts: string[], options: { minPairs?: number } = {}): PrintedKeyBlock {
  const minPairs = options.minPairs ?? 5;
  const seen = new Set<number>();
  const lines: string[] = [];
  for (const cardText of Array.isArray(cardTexts) ? cardTexts : []) {
    const number = questionNumberInCard(cardText);
    const answer = printedAnswerIn(cardText);
    if (!number || !answer || seen.has(number)) continue;
    seen.add(number);
    lines.push(`${number} ${answer}`);
  }
  if (lines.length < minPairs) return { text: '', pairs: lines.length };
  return { text: `مفتاح الإجابات\n${lines.join('\n')}`, pairs: lines.length };
}
