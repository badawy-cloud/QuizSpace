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
  dropped: Array<{ index: number; stem: string }>;
}

/**
 * Keep the rows whose stem is found in the transcription. Everything else is dropped and reported.
 *
 * A stem of fewer than four words is left alone: a one-word or two-word stem ("Ovulation") carries
 * too little to be judged, and dropping it would cost a real question from a short-answer paper.
 */
export function filterStemsNotInSource<T extends Record<string, any>>(rows: T[], transcript: string): VerbatimStemReport<T> {
  const source = normalize(transcript);
  const kept: T[] = [];
  const dropped: Array<{ index: number; stem: string }> = [];
  (Array.isArray(rows) ? rows : []).forEach((row, index) => {
    const stem = normalize(row?.text || '');
    if (!stem) {
      kept.push(row);
      return;
    }
    const words = stem.split(' ').filter(Boolean);
    if (words.length < MIN_WORDS) {
      kept.push(row);
      return;
    }
    if (source.includes(stem)) {
      kept.push(row);
      return;
    }
    dropped.push({ index: index + 1, stem: String(row?.text || '').slice(0, 140) });
  });
  return { rows: kept, dropped };
}
