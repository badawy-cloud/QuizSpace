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

export interface VerbatimStemReport<T> {
  rows: T[];
  dropped: Array<{ index: number; stem: string; share?: number }>;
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
export function filterStemsNotInSource<T extends Record<string, any>>(rows: T[], transcript: string): VerbatimStemReport<T> {
  const source = normalize(transcript);
  const sourceTokens = source.split(' ').filter(Boolean);
  const kept: T[] = [];
  const dropped: Array<{ index: number; stem: string; share?: number }> = [];
  (Array.isArray(rows) ? rows : []).forEach((row, index) => {
    const stem = normalize(row?.text || '');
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
    if (source.includes(stem)) {
      kept.push(row);
      return;
    }
    const share = contiguousMatchShare(tokens, sourceTokens);
    if (share >= 0.8) {
      kept.push(row);
      return;
    }
    dropped.push({ index: index + 1, stem: String(row?.text || '').slice(0, 140), share: Number(share.toFixed(2)) });
  });
  return { rows: kept, dropped };
}
