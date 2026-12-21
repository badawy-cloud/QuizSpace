/**
 * A row may only keep the options that sit in the same block as its own stem.
 *
 * The grounding pass checks the stem and the answer against the transcription, and deliberately
 * ignores the options: a distractor is a false option, so requiring it to appear in the source
 * rejects faithful questions. That leaves nothing to stop a scan row from arriving with another
 * question's options - the option texts are all in the document, just not under this stem. Presence
 * cannot catch it; position can.
 *
 * So each row's stem is located in the transcription, the block runs from that stem to the next one,
 * and the options are kept only when most of them are found inside that block. When they are not, the
 * row keeps its stem with no options and is flagged: a blank question a reader can answer from the
 * paper is worth more than a complete-looking one with someone else's choices.
 */
const DIACRITICS = /[\u064B-\u065F\u0670\u0640]/g;

export function normalizeBlockText(value: unknown): string {
  return String(value ?? '')
    .normalize('NFKC')
    .replace(DIACRITICS, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .toLowerCase()
    .trim();
}

function words(text: unknown): string[] {
  return normalizeBlockText(text).split(' ').filter(word => word.length > 1);
}

function locate(source: string, stem: string): number {
  const parts = words(stem);
  if (parts.length < 2) return -1;
  const head = parts.slice(0, Math.min(5, parts.length)).join(' ');
  const at = source.indexOf(head);
  if (at >= 0) return at;
  return source.indexOf(parts.slice(-Math.min(5, parts.length)).join(' '));
}

export interface ProvenanceRow {
  text?: unknown;
  number?: unknown;
  options?: unknown;
  reviewRequired?: boolean;
  optionsUnreadable?: boolean;
  [key: string]: any;
}

export interface OptionProvenanceDrop {
  index: number;
  stem: string;
  groundedOptions: number;
  options: number;
  reason?: 'foreign-options' | 'stem-not-located';
}

export interface OptionProvenanceReport {
  dropped: OptionProvenanceDrop[];
  /** Rows whose stem was found in the source. Zero here with rows offered means the guard could judge nothing. */
  located: number;
}

export interface OptionProvenanceOptions {
  /** Rows with fewer options than this are not examined: there is no block to judge. */
  minimumOptions?: number;
  /** Share of options that must be found in the stem's own block for the set to be kept. */
  groundedShare?: number;
  /** How far a block may run when the next stem is far away or absent. */
  windowChars?: number;
}


/** The number an option states, whatever numerals and decimal separator it uses; null when it states none. */
export function numericValue(option: string): string | null {
  const normalised = String(option || '')
    .replace(/[\u0660-\u0669]/g, digit => String('٠١٢٣٤٥٦٧٨٩'.indexOf(digit)))
    .replace(/[\u06F0-\u06F9]/g, digit => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(digit)))
    .replace(/[\u066B\u066C]/g, separator => (separator === '\u066B' ? '.' : ','))
    .replace(/[\u060C\u066C,]/g, '')
    .replace(/\s+/g, '');
  if (!/^[-+]?\d+(\.\d+)?$/.test(normalised)) return null;
  return String(Number(normalised));
}

/** Every number the block states, in the same normalised form. */
function numericBlockValues(block: string): Set<string> {
  const values = new Set<string>();
  const matches = String(block || '').match(/[-+]?[\d\u0660-\u0669\u06F0-\u06F9]+(?:[.,\u066B\u066C][\d\u0660-\u0669\u06F0-\u06F9]+)?/g) || [];
  for (const match of matches) {
    const value = numericValue(match);
    if (value !== null) values.add(value);
  }
  return values;
}

/** Mutates the rows in place and reports what it took away. */
export function enforceOptionProvenance(
  rows: ProvenanceRow[],
  sectionText: string,
  options: OptionProvenanceOptions = {},
): OptionProvenanceReport {
  const minimumOptions = options.minimumOptions ?? 2;
  const groundedShare = options.groundedShare ?? 0.5;
  const windowChars = options.windowChars ?? 1200;
  // Offsets in the normalised text, not lines: a scan's transcription arrives as one long run of
  // words, so a line range would make every row's block the whole document and nothing would fire.
  const source = normalizeBlockText(sectionText);
  if (!source || !Array.isArray(rows) || !rows.length) return { dropped: [], located: 0 };
  // Numbers are matched against the raw section, not the normalised one: normalising strips the
  // decimal separator, so "٠٫٢" becomes "٠٢" and a decimal option could never be found.
  const sectionNumbers = numericBlockValues(sectionText);
  const stemPositions = rows.map(row => locate(source, String(row?.text ?? '')));
  const located = stemPositions.filter(position => position >= 0).length;
  const dropped: OptionProvenanceDrop[] = [];
  rows.forEach((row, index) => {
    const list = Array.isArray(row?.options) ? (row.options as unknown[]).map((option: unknown) => String(option ?? '')) : [];
    if (list.length < minimumOptions) return;
    const at = stemPositions[index];
    // A scan row's stem is meant to be a copy of the source. When it cannot be found there, the model
    // rewrote it, so there is nothing to prove its options against: the row keeps the stem and loses
    // the options. Skipping it here is what let foreign option sets through while the check looked
    // like it had run.
    if (at < 0) {
      dropped.push({
        index: index + 1,
        stem: String(row?.text ?? '').slice(0, 140),
        groundedOptions: 0,
        options: list.length,
        reason: 'stem-not-located',
      });
      row.options = [];
      row.optionsUnreadable = true;
      row.reviewRequired = true;
      return;
    }
    const nextStem = stemPositions
      .filter(position => position > at)
      .sort((left, right) => left - right)[0];
    // The next numbered question is the block's other end. Without it the last row on a page would
    // reach to the end of the text and take its neighbours' options with it.
    const number = Number(row?.number);
    const nextNumbered = Number.isInteger(number) && number > 0
      ? source.indexOf(' ' + (number + 1) + ' ', at + 1)
      : -1;
    const bounds = [at + windowChars];
    if (typeof nextStem === 'number') bounds.push(nextStem);
    if (nextNumbered > 0) bounds.push(nextNumbered);
    const end = Math.min(...bounds);
    const block = source.slice(at, Math.max(end, at + 80));
    const grounded = list.filter(option => {
      // A numeric option is printed in whatever numerals and separator the paper uses: p8's four
      // choices for one question are 0.2 / 0.4 / 0.5 / 2.5 in the model's answer and ٠٫٢ / ٠٫٤ / ٠٫٥ /
      // ٢٫٥ on the page, so a literal comparison found none of them and the row lost all four as
      // "foreign" to a stem that is full of numbers. Compare the value, not the glyphs.
      const numeric = numericValue(option);
      if (numeric !== null && sectionNumbers.has(numeric)) return true;
      const parts = words(option);
      if (!parts.length) return false;
      // The option has to appear as a phrase, in order, not as scattered words: "60 يوماً" is not
      // proven by a block that happens to contain "60" here and "يوماً" elsewhere, which is what the
      // word-by-word test accepted on every foreign option set it was given.
      const phrase = parts.slice(0, Math.min(3, parts.length)).join(' ');
      return block.includes(phrase);
    });
    if (grounded.length / list.length >= groundedShare) return;
    dropped.push({
      index: index + 1,
      stem: String(row?.text ?? '').slice(0, 140),
      groundedOptions: grounded.length,
      options: list.length,
      reason: 'foreign-options',
    });
    row.options = [];
    row.optionsUnreadable = true;
    row.reviewRequired = true;
  });
  return { dropped, located };
}
