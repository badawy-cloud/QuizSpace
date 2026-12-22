/**
 * A row whose stem is not in the transcription is not a question from the file.
 *
 * Three different defects turned out to be one: a model given a page it cannot read writes a
 * question about the page («ماذا تفعل هذه الصفحة من التفريغ؟»), writes an arithmetic exercise
 * («ما هي الإجابة الصحيحة للمسألة 2 + 2؟»), or writes comprehension questions of its own
 * («According to the text, what stimulates the LH & FSH surge...»), and on a paper with no
 * True/False items it writes True/False rows as well. All of them share one property: the stem is
 * not a line of the document.
 *
 * The paper's own questions are lines of the document, so the test is exact after normalisation -
 * whitespace, Arabic diacritics, alef/ya/ta-marbuta forms, punctuation and case. A stem that is a
 * fragment of a longer line (a wrapped question, or a model that returned the first clause) still
 * matches, because the search is over the whole normalised text, not over line boundaries.
 */

const MIN_WORDS = 4;

function normalize(text: string): string {
  return String(text || '')
    .toLowerCase()
    .replace(/[\u064B-\u065F\u0670\u0640]/g, '')
    .replace(/[أإآ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * The transcription as the rest of the route reads it.
 *
 * A question number printed on a line of its own and a section label repeated down the page both sit
 * between a number and its stem. Left in, they break the sentence a stem has to line up with: on a page
 * that prints «16» alone and then «الدستور والتشريعات» before the stem, the stem «16 برنامج «تكافل
 * وكرامة» يتعلق بحق:» is verbatim on the page and still scored 0.17 against the raw text - and three
 * real questions of that page were dropped for it. The numbering and the repeated label are structure,
 * not words of the question, so they are taken out of the side the stem is compared against.
 */
function comparisonSource(transcript: string): string {
  const lines = String(transcript || '').split(/\r?\n/);
  const counts = new Map<string, number>();
  for (const line of lines) {
    const key = normalize(line);
    if (key) counts.set(key, (counts.get(key) || 0) + 1);
  }
  const kept = lines.filter(line => {
    const key = normalize(line);
    if (!key) return false;
    // A line that is only a question number belongs to the numbering, not to the question.
    if (/^\d{1,3}$/.test(key)) return false;
    // A short line that repeats down the page is a section label, not part of any one stem.
    if (key.split(' ').length <= 6 && (counts.get(key) || 0) >= 3) return false;
    return true;
  });
  return normalize(kept.join(' '));
}

/** A stem as the paper prints it: the question number in front is numbering, not part of the stem. */
function stemWithoutNumber(stem: string): string {
  return String(stem || '').replace(/^\d{1,3}\s+/, '');
}

export interface VerbatimStemReport<T> {
  rows: T[];
  dropped: Array<{ index: number; stem: string; share?: number }>;
  /** Rows kept although their stem is only partly in the source, when flagging was asked for. */
  flagged: Array<{ index: number; stem: string; share?: number }>;
}

/**
 * Keep the rows whose stem is found in the transcription. Everything else is dropped and reported.
 *
 * A stem of fewer than four words is left alone: a one-word or two-word stem ("Ovulation") carries
 * too little to be judged, and dropping it would cost a real question from a short-answer paper.
 */
/** Levenshtein distance, capped at 2: anything further apart is a different word. */
function editDistance(a: string, b: string): number {
  if (a === b) return 0;
  if (Math.abs(a.length - b.length) > 2) return 3;
  const rows: number[][] = [];
  for (let i = 0; i <= a.length; i += 1) {
    rows.push([i]);
    for (let j = 1; j <= b.length; j += 1) {
      const cost = i > 0 && a[i - 1] === b[j - 1] ? 0 : 1;
      rows[i][j] = i === 0
        ? j
        : Math.min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + cost);
    }
  }
  return rows[a.length][b.length];
}

/**
 * The share of a stem's words that appear, in order and next to each other, in the source.
 *
 * A word matches when it is the source's word or within a small edit distance of it, so OCR damage
 * ("Luotelysis" for "Luteolysis", a hyphen split, a dropped letter) does not fail a real question.
 * A stem word may skip at most one source word, which covers a word OCR split in two. The order is
 * the point: a comprehension question that borrows the page's words will not line up as a run.
 */
function contiguousMatchShare(stemTokens: string[], sourceTokens: string[]): number {
  if (!stemTokens.length) return 0;
  let best = 0;
  for (let start = 0; start < sourceTokens.length; start += 1) {
    let at = start;
    let matched = 0;
    for (const token of stemTokens) {
      if (at >= sourceTokens.length) break;
      if (editDistance(token, sourceTokens[at]) <= (token.length >= 6 ? 2 : 1)) {
        matched += 1;
        at += 1;
        continue;
      }
      // One skipped source word covers a word the reader split in two.
      if (at + 1 < sourceTokens.length && editDistance(token, sourceTokens[at + 1]) <= (token.length >= 6 ? 2 : 1)) {
        matched += 1;
        at += 2;
        continue;
      }
      break;
    }
    if (matched > best) best = matched;
    if (best === stemTokens.length) break;
  }
  return best / stemTokens.length;
}

/**
 * Keep the rows whose stem is found in the transcription. Everything else is dropped and reported.
 *
 * The test is a contiguous, in-order run of the stem's words in the source, allowing for the small
 * damage OCR does to words. A row that merely borrows the page's vocabulary - "According to the
 * source, what stimulates the LH & FSH surge" - does not line up as a run and is dropped.
 *
 * A stem of fewer than four words is left alone: a one-word or two-word stem carries too little to
 * be judged, and dropping it would cost a real question from a short-answer paper.
 */
/**
 * The share of a stem's own words that the page uses at all, in any order.
 *
 * A paraphrase keeps the paper's vocabulary and drops its order: «ما عدد مجالات التنمية المذكورة؟»
 * against a page that prints «عدد مجالات التنمية المذكورة:» shares every word and no run, which the
 * contiguous test scores at 0.2 and the gate deleted. Measured on his paper: the real paraphrases
 * score 1.00, invented rows score 0.00, and a question that only borrows a phrase scores 0.43 - so
 * the bar sits at 0.8 and the row is kept and flagged, never silently accepted as a copy.
 */
const PARAPHRASE_VOCAB_SHARE = 0.8;

function vocabularyShare(stemTokens: string[], sourceTokens: string[]): number {
  const distinct = [...new Set(stemTokens.filter(token => token.length >= 3))];
  if (!distinct.length) return 0;
  const source = new Set(sourceTokens);
  return distinct.filter(token => source.has(token)).length / distinct.length;
}

export interface VerbatimStemOptions {
  /**
   * Keep a row whose stem only partly lines up, flagged for review, instead of dropping it. For a
   * scanned file the transcription is itself an approximate reading, so "not in the source" measures
   * the drift between two readings of the same page, not a question that was never on the paper.
   * The text-layer path leaves this off: there the transcription is the document, and the guard holds.
   */
  flagBelowThreshold?: boolean;
  /** Share at or above which a flagged row is still worth keeping. Below it, the row is dropped. */
  floorShare?: number;
}

export function filterStemsNotInSource<T extends Record<string, any>>(
  rows: T[],
  transcript: string,
  options: VerbatimStemOptions = {},
): VerbatimStemReport<T> {
  const source = comparisonSource(transcript);
  const sourceTokens = source.split(' ').filter(Boolean);
  const kept: T[] = [];
  const dropped: Array<{ index: number; stem: string; share?: number }> = [];
  const flagged: Array<{ index: number; stem: string; share?: number }> = [];
  const floorShare = typeof options.floorShare === 'number' ? options.floorShare : 0.4;
  (Array.isArray(rows) ? rows : []).forEach((row, index) => {
    const rawStem = normalize(row?.text || '');
    const stem = stemWithoutNumber(rawStem);
    if (!stem) {
      kept.push(row);
      return;
    }
    const tokens = stem.split(' ').filter(Boolean);
    if (tokens.length < MIN_WORDS) {
      kept.push(row);
      return;
    }
    // An exact substring is the strongest form of the same test and costs nothing to check first.
    // Both forms are tried: a page that prints the number beside its stem keeps it in the source, and
    // one that prints it on a line of its own does not.
    if (source.includes(rawStem) || source.includes(stem)) {
      kept.push(row);
      return;
    }
    const share = contiguousMatchShare(tokens, sourceTokens);
    if (share >= 0.8) {
      kept.push(row);
      return;
    }
    if (options.flagBelowThreshold && share >= floorShare) {
      // The row is kept and marked, not thrown away: the reader sees a draft to check, and the count
      // of these is reported separately from the rows that were dropped.
      flagged.push({ index: index + 1, stem: String(row?.text || '').slice(0, 140), share: Number(share.toFixed(2)) });
      kept.push({ ...row, reviewRequired: true, stemNotInSource: true });
      return;
    }
    // A paraphrase is a real question from the page: its words are the page's own, only the order is
    // the model's. It is kept and flagged for a person, exactly like a partial match, while a row
    // built from words the page never uses stays dropped - the invented-stem control is what proves
    // this has not gone soft.
    if (options.flagBelowThreshold && vocabularyShare(tokens, sourceTokens) >= PARAPHRASE_VOCAB_SHARE) {
      flagged.push({ index: index + 1, stem: String(row?.text || '').slice(0, 140), share: Number(share.toFixed(2)) });
      kept.push({ ...row, reviewRequired: true, stemNotInSource: true });
      return;
    }
    dropped.push({ index: index + 1, stem: String(row?.text || '').slice(0, 140), share: Number(share.toFixed(2)) });
  });
  return { rows: kept, dropped, flagged };
}

/**
 * Openers a model puts in front of a stem when it is reading a page for someone: "حسب النص، ...",
 * "وفق النص، ...". They are the model talking, not the paper, and a stem that opens with one can
 * never be found in the transcription - so the row was refused for text the model itself added.
 * The list is explicit on purpose: only these openers, never "anything that looks like punctuation",
 * so a stem that genuinely begins with a word of the paper is left alone.
 */
const CONVERSATIONAL_OPENERS: RegExp[] = [
  /^حسب\s+النص\s*[،,:]\s*/u,
  /^وفق(?:ًا|اً|ا)?\s+للنص\s*[،,:]\s*/u,
  /^وفق\s+النص\s*[،,:]\s*/u,
  /^بناء(?:ً|ا|اً)?\s+على\s+النص\s*[،,:]\s*/u,
  /^بناء(?:ً|ا|اً)?\s+على\s+المصدر\s*[،,:]\s*/u,
  /^من\s+خلال\s+النص\s*[،,:]\s*/u,
  /^كما\s+ورد\s+في\s+النص\s*[،,:]\s*/u,
];

/** The stem with a conversational opener removed, and the original kept on the row when it changes. */
export function stripConversationalPrefix<T extends Record<string, any>>(row: T): T {
  const original = String((row as any)?.text ?? '');
  if (!original) return row;
  let text = original;
  for (let pass = 0; pass < 2; pass += 1) {
    let stripped = false;
    for (const opener of CONVERSATIONAL_OPENERS) {
      const next = text.replace(opener, '').trim();
      if (next && next !== text) { text = next; stripped = true; break; }
    }
    if (!stripped) break;
  }
  if (text === original) return row;
  return { ...row, text, stemBeforeStrip: original };
}
