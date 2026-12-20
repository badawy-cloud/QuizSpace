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

function findStemLine(lines: string[], stem: string): number {
  const parts = words(stem);
  if (parts.length < 2) return -1;
  const head = parts.slice(0, Math.min(5, parts.length)).join(' ');
  const tail = parts.slice(-Math.min(5, parts.length)).join(' ');
  for (let index = 0; index < lines.length; index += 1) {
    const line = normalizeBlockText(lines[index]);
    if (!line) continue;
    if (line.includes(head) || line.includes(tail)) return index;
  }
  return -1;
}

const QUESTION_START = /^\s*(\d{1,3})\s*[.)\-\u060C]/u;

export interface OptionProvenanceDrop {
  index: number;
  stem: string;
  groundedOptions: number;
  options: number;
}

export interface OptionProvenanceReport {
  dropped: OptionProvenanceDrop[];
}

export interface OptionProvenanceOptions {
  /** Rows with fewer options than this are not examined: there is no block to judge. */
  minimumOptions?: number;
  /** Share of options that must be found in the stem's own block for the set to be kept. */
  groundedShare?: number;
  /** How far a block may run when the next stem is far away or absent. */
  windowChars?: number;
  /** Share of one option's own words that must appear in the block for that option to count. */
  optionShare?: number;
}

/** Mutates the rows in place and reports what it took away. */
export function enforceOptionProvenance<T extends Record<string, any>>(
  rows: T[],
  sectionText: string,
  options: OptionProvenanceOptions = {},
): OptionProvenanceReport {
  const minimumOptions = options.minimumOptions ?? 2;
  const groundedShare = options.groundedShare ?? 0.5;
  const windowChars = options.windowChars ?? 1200;
  const optionShare = options.optionShare ?? 0.6;
  const rawLines = String(sectionText ?? '').split(/\r?\n/);
  if (!rawLines.length || !Array.isArray(rows) || !rows.length) return { dropped: [] };
  const stemLines = rows.map(row => findStemLine(rawLines, String(row?.text ?? '')));
  const boundary = new Set<number>();
  rawLines.forEach((line, index) => { if (QUESTION_START.test(line)) boundary.add(index); });
  stemLines.forEach(index => { if (index >= 0) boundary.add(index); });
  const dropped: OptionProvenanceDrop[] = [];
  rows.forEach((row, index) => {
    const list = Array.isArray(row?.options) ? row.options.map((option: unknown) => String(option ?? '')) : [];
    if (list.length < minimumOptions) return;
    const at = stemLines[index];
    if (at < 0) return;
    let end = rawLines.length;
    for (let line = at + 1; line < rawLines.length; line += 1) {
      if (boundary.has(line)) { end = line; break; }
    }
    const block = normalizeBlockText(rawLines.slice(at, end).join(' ')).slice(0, windowChars);
    const grounded = list.filter(option => {
      const parts = words(option);
      if (!parts.length) return false;
      const hits = parts.filter(part => block.includes(part)).length;
      return hits / parts.length >= optionShare;
    });
    if (grounded.length / list.length >= groundedShare) return;
    dropped.push({
      index: index + 1,
      stem: String(row?.text ?? '').slice(0, 140),
      groundedOptions: grounded.length,
      options: list.length,
    });
    row.options = [];
    row.optionsUnreadable = true;
    row.reviewRequired = true;
  });
  return { dropped };
}
