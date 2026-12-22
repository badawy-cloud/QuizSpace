/**
 * A transcription can mangle a word before any model sees it: a live scan of «الشمس كوكب في
 * المجموعة الشمسية» came back as «التمساح كوبي في المجموعة التمهيدية», and every later stage
 * treated the corrupted sentence as the source, because it was. This is a flag, not a repair: it
 * says a row's text does not look right, and a person decides what to do with it.
 */
export interface UnclearRow {
  index: number;
  token: string;
  suggestion: string;
}

export interface UnclearReport {
  rows: UnclearRow[];
  /** True when the run hit the flag ceiling: past this point the document itself looks badly read. */
  capped: boolean;
}

/** Past this many flagged rows the honest message is about the document, not about one question. */
export const MAX_UNCLEAR_ROWS = 20;

const WORD = /[\u0621-\u064A\u0660-\u0669A-Za-z]{3,}/g;

/** The labels a broken row starts with when a model answer line became a question of its own. */
const LABEL_PREFIX = /^\s*(?:الإجابة\s+النموذجية|الإجابة\s+الصحيحة|answer\s*:|model\s+answer\s*:)/iu;

/** A stem this short cannot carry a question. */
export const MIN_STEM_CHARS = 12;

function words(text: string): string[] {
  return String(text || '').match(WORD) || [];
}

/**
 * Four characters or more may be two edits away: «كوبي» against «كوكب» is two, and that is the
 * corruption this exists for. Shorter tokens have too many near neighbours and would flag half a
 * page, so they stay at one edit.
 */
export function maxEditDistance(token: string): number {
  return token.length >= 4 ? 2 : 1;
}

export function withinEditDistance(a: string, b: string, maxEdits: number): boolean {
  if (a === b) return false;
  if (Math.abs(a.length - b.length) > maxEdits) return false;
  const previous = new Array(b.length + 1).fill(0).map((_, index) => index);
  for (let i = 1; i <= a.length; i += 1) {
    let diagonal = previous[0];
    previous[0] = i;
    let rowMin = previous[0];
    for (let j = 1; j <= b.length; j += 1) {
      const saved = previous[j];
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      previous[j] = Math.min(previous[j] + 1, previous[j - 1] + 1, diagonal + cost);
      diagonal = saved;
      if (previous[j] < rowMin) rowMin = previous[j];
    }
    if (rowMin > maxEdits) return false;
  }
  const distance = previous[b.length];
  return distance > 0 && distance <= maxEdits;
}

/** One edit: a substitution at the same length, or one insertion or deletion. */
export function withinOneEdit(a: string, b: string): boolean {
  if (a === b) return false;
  if (Math.abs(a.length - b.length) > 1) return false;
  if (a.length === b.length) {
    let differences = 0;
    for (let i = 0; i < a.length; i += 1) {
      if (a[i] !== b[i]) differences += 1;
      if (differences > 1) return false;
    }
    return differences === 1;
  }
  const [shorter, longer] = a.length < b.length ? [a, b] : [b, a];
  let i = 0;
  let j = 0;
  let skipped = 0;
  while (i < shorter.length && j < longer.length) {
    if (shorter[i] === longer[j]) {
      i += 1;
      j += 1;
      continue;
    }
    skipped += 1;
    if (skipped > 1) return false;
    j += 1;
  }
  return true;
}

/**
 * Rows worth a second look, by the narrowest rule that catches a mangled common word:
 * a token that appears nowhere else in the document, one edit away from a token used three times
 * or more. Plus two structural cases that are wrong whatever the OCR did: a stem too short to be a
 * question, and a stem that begins with an answer label.
 */
export function findUnclearRows(rows: Array<{ text?: string }>, sourceText: string): UnclearReport {
  const documentWords = words(sourceText);
  const frequency = new Map<string, number>();
  for (const word of documentWords) frequency.set(word, (frequency.get(word) || 0) + 1);
  const common = [...frequency.entries()].filter(([, count]) => count >= 3).map(([word]) => word);
  const commonSet = new Set(common);
  const unclear: UnclearRow[] = [];
  let capped = false;

  (rows || []).forEach((row, index) => {
    if (unclear.length >= MAX_UNCLEAR_ROWS) {
      capped = true;
      return;
    }
    const stem = String(row?.text || '').trim();
    if (!stem) return;
    if (LABEL_PREFIX.test(stem) || stem.length < MIN_STEM_CHARS) {
      unclear.push({ index, token: '', suggestion: LABEL_PREFIX.test(stem) ? 'label' : 'short' });
      return;
    }
    for (const token of words(stem)) {
      // The mangling this catches is Arabic OCR. A Latin hapax one edit from a common Latin word is
      // ordinary English morphology - "was" beside "has", "affect" beside "effects", "phase" beside
      // "Phases" - and flagging it marked ten clean rows of an English bank for review.
      if (!/[\u0621-\u064A]/.test(token)) continue;
      if ((frequency.get(token) || 0) > 1 || commonSet.has(token)) continue;
      const twin = common.find(word => withinEditDistance(token, word, maxEditDistance(token)));
      if (twin) {
        unclear.push({ index, token, suggestion: twin });
        return;
      }
    }
  });
  return { rows: unclear, capped };
}
