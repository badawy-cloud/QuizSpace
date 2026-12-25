/**
 * A printed answer label belongs to the question above it, never to a new row and never to an
 * option. A live sheet's «الإجابة النموذجية: …» came back as an MCQ option, and the essay it
 * belonged to had no answer at all, which is the requirement the owner keeps repeating: read the
 * correct answer from whatever mark the file uses, including an essay's model answer.
 */
export interface AttachReport {
  attached: number;
  /** Printed answer lines seen in this section at all, attributed or not. */
  labels: number;
  /** Printed lines whose letter and wording both named an option, whether or not the row needed it. */
  usable: number;
  /** Rows whose own key the printed line corrected, because letter and wording both named an option. */
  overrode: number;
  /** Labels that named a letter and a wording that disagreed: neither half was trusted. */
  disagreed: number;
  /**
   * Rows whose answer came from the label's words alone, because the letter named a different option.
   *
   * The band prints the option's own text, so those words are the file's; the letter depends on the
   * order the transcription happened to give the options. Counted separately so a run says how many
   * answers rested on that reading rather than on the letter.
   */
  wordingWon: number;
  /** Rows that were the label line itself, removed from the question list. */
  dropped: number;
  droppedSamples: string[];
}

const TRUE_FALSE_LABEL = /^\s*(?:الإجابة|الجواب|answer)\s*[:：-]\s*(صح|صحيحة|صحيح|خطأ|خاطئة|خطا|true|false|t|f|√|×)\s*$/iu;
const ANSWER_LABEL = /^\s*(?:(?:الإجابة|الاجابة|الجواب)(?:\s+(?:النموذجية|المثالية|الصحيحة|الصحيح))?|model\s+answer|correct\s+answer|answer|ans\.?)\s*[:：-]\s*(.+)$/iu;
const TRUE_VALUES = /^(صح|صحيحة|صحيح|true|t|√)$/iu;

function normalize(value: unknown): string {
  return String(value ?? '')
    .replace(/[إأآا]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/[ىي]/g, 'ي')
    .replace(/[\u064B-\u0652]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
}

/** «(د) 2021» and «ب» both name an option by its letter; a Latin a-d does the same. */
const LABEL_LETTER = /^[\s(\[]*([\u0621-\u064Aa-fA-F])[\s)\].,:،؛-]*/u;
const LETTER_INDEX: Record<string, number> = { 'ا': 0, 'أ': 0, 'إ': 0, 'آ': 0, 'a': 0, 'ب': 1, 'b': 1, 'ج': 2, 'c': 2, 'د': 3, 'd': 3, 'ه': 4, 'e': 4, 'و': 5, 'f': 5 };

function labelLetterIndex(value: unknown): number {
  const match = String(value ?? '').match(LABEL_LETTER);
  if (!match) return -1;
  const index = LETTER_INDEX[match[1]] ?? LETTER_INDEX[match[1].toLowerCase()];
  return typeof index === 'number' ? index : -1;
}

/** The label's own wording, with the letter and its brackets taken off the front. */
function labelWording(value: unknown): string {
  return String(value ?? '').replace(LABEL_LETTER, '').trim();
}

/**
 * Which option a printed label names. The letter and the wording are read separately so the caller
 * can require them to agree: a label whose two halves disagree names nothing and is left alone.
 */
/** An option's own words, with the letter the file printed beside it taken off. */
function optionWording(option: unknown): string {
  const tokens = String(option ?? '').trim().split(/\s+/).filter(Boolean);
  const bare = (token: string) => String(token || '').replace(/[()\[\].,:،؛-]/g, '');
  const isLetter = (token: string) => {
    const cleaned = bare(token);
    if (Array.from(cleaned).length !== 1) return false;
    return typeof (LETTER_INDEX[normalize(cleaned)] ?? LETTER_INDEX[cleaned.toLowerCase()]) === 'number';
  };
  if (tokens.length > 1 && isLetter(tokens[tokens.length - 1])) return normalize(tokens.slice(0, -1).join(' '));
  if (tokens.length > 1 && isLetter(tokens[0])) return normalize(tokens.slice(1).join(' '));
  return normalize(tokens.join(' '));
}

function labelTargets(value: unknown, options: string[]): { byLetter: number; byText: number; exact: number[] } {
  const byLetter = labelLetterIndex(value);
  const wording = normalize(labelWording(value));
  let byText = -1;
  if (wording) {
    // Exact wording first: a short option («ستة») never survives a length guard, and it is exactly
    // the kind of option a letter-only read gets wrong.
    byText = options.findIndex(option => normalize(option) === wording);
    if (byText < 0) {
      byText = options.findIndex(option => {
        const candidate = normalize(option);
        return candidate.length >= 4 && (wording.includes(candidate) || candidate.includes(wording));
      });
    }
  }
  // Options whose own words are exactly the label's words, letter stripped. More than one is a tie
  // and decides nothing; a near match never counts.
  const exact: number[] = [];
  if (wording) options.forEach((option, index) => { if (optionWording(option) === wording) exact.push(index); });
  return { byLetter, byText, exact };
}

function hasKey(row: any): boolean {
  if (row?.type === 'essay') return Boolean(String(row?.correctAnswer || '').trim());
  return typeof row?.correctIndex === 'number' && row.correctIndex >= 0;
}

/**
 * Attach each labelled answer to the nearest question above it that has no key, and take label
 * lines out of the question list. A label with nothing above it is dropped and named, not published.
 */
export function attachLabeledAnswers(rows: any[], sectionText: string): { rows: any[]; report: AttachReport } {
  const report: AttachReport = { attached: 0, labels: 0, usable: 0, overrode: 0, disagreed: 0, wordingWon: 0, dropped: 0, droppedSamples: [] };
  const text = String(sectionText || '');
  const list = Array.isArray(rows) ? [...rows] : [];

  // A row's stem is the model's reading of the line, not the line itself, so an exact search misses
  // the rows that most need a printed key. Longer prefixes first, then the opening words.
  const locate = (stem: string): number => {
    const attempts = [stem.slice(0, 40), stem.slice(0, 24), stem.split(/\s+/).slice(0, 4).join(' ')].filter(part => part.trim().length >= 6);
    for (const attempt of attempts) {
      const at = text.indexOf(attempt);
      if (at >= 0) return at;
    }
    // A row written from the file often opens with words of its own that the file never printed, so
    // every prefix misses and the row is left with no position - and a row with no position can never
    // receive the printed key. Fall back to a window of words taken from inside the stem: the file's
    // own wording is in there, just not at the front.
    const words = stem.split(/\s+/).filter(Boolean);
    for (let size = 5; size >= 3; size -= 1) {
      for (let start = 0; start + size <= words.length; start += 1) {
        const window = words.slice(start, start + size).join(' ');
        if (window.length < 8) continue;
        const at = text.indexOf(window);
        if (at >= 0) return at;
      }
    }
    return -1;
  };
  const positions = list.map(row => {
    const stem = String(row?.text || '').trim();
    return stem ? locate(stem) : -1;
  });

  const labelLines: Array<{ offset: number; kind: 'tf' | 'answer'; value: string }> = [];
  let offset = 0;
  for (const line of text.split('\n')) {
    const tf = line.match(TRUE_FALSE_LABEL);
    if (tf) labelLines.push({ offset, kind: 'tf', value: tf[1] });
    else {
      const answer = line.match(ANSWER_LABEL);
      if (answer) labelLines.push({ offset, kind: 'answer', value: answer[1].trim() });
    }
    offset += line.length + 1;
  }

  report.labels = labelLines.filter(label => label.kind === 'answer').length;
  const consumed = new Set<number>();
  for (const label of labelLines) {
    let target = -1;
    for (let i = 0; i < list.length; i += 1) {
      if (consumed.has(i)) continue;
      if (positions[i] < 0 || positions[i] >= label.offset) continue;
      if (hasKey(list[i])) continue;
      if (target < 0 || positions[i] > positions[target]) target = i;
    }
    if (target < 0) {
      // Counted once: when the label itself arrived as a row, the filter below removes it and counts
      // it there. Two counters for one broken line would double the number a reader sees.
      const representedByRow = list.some(row => ANSWER_LABEL.test(String(row?.text || '').trim()) || TRUE_FALSE_LABEL.test(String(row?.text || '').trim()));
      // A question sits above this label even when it already carried its own key: the second pass
      // still reconciles that row, so counting the label as dropped named a loss that never happened.
      const hasQuestionAbove = positions.some(position => position >= 0 && position < label.offset);
      if (!representedByRow && !hasQuestionAbove) {
        report.dropped += 1;
        if (report.droppedSamples.length < 20) report.droppedSamples.push(label.value.slice(0, 140));
      }
      continue;
    }
    const row = list[target];
    if (label.kind === 'tf') {
      const options: string[] = Array.isArray(row.options) ? row.options : [];
      // Resolve the label's own value first, then find the option that says the same thing.
      const labelSaysTrue = TRUE_VALUES.test(String(label.value).trim());
      const matchingIndex = options.findIndex(option => TRUE_VALUES.test(String(option).trim()) === labelSaysTrue);
      row.correctIndex = matchingIndex >= 0 ? matchingIndex : (labelSaysTrue ? 0 : 1);
      row.answerSource = 'marked';
      consumed.add(target);
      report.attached += 1;
      continue;
    }
    if (row.type === 'essay') {
      row.correctAnswer = label.value;
      row.answerSource = 'marked';
      consumed.add(target);
      report.attached += 1;
      continue;
    }
    const options: string[] = Array.isArray(row.options) ? row.options : [];
    const wanted = normalize(label.value);
    const optionIndex = options.findIndex(option => {
      const candidate = normalize(option);
      return candidate.length >= 4 && (wanted.includes(candidate) || candidate.includes(wanted));
    });
    if (optionIndex >= 0) {
      row.correctIndex = optionIndex;
      row.answerSource = 'marked';
      consumed.add(target);
      report.attached += 1;
    }
  }

  // Second pass: a printed line that names a letter and that question's own wording is better
  // evidence than the mark a reader thought it saw. Every row kept its model-given key, so a label
  // whose two halves agree corrects it; one whose halves disagree is left alone and counted.
  for (const label of labelLines) {
    if (label.kind !== 'answer') continue;
    let target = -1;
    for (let i = 0; i < list.length; i += 1) {
      if (consumed.has(i)) continue;
      if (positions[i] < 0 || positions[i] >= label.offset) continue;
      if (target < 0 || positions[i] > positions[target]) target = i;
    }
    if (target < 0) continue;
    const row = list[target];
    // The nearest question above owns the line. If that question is an essay, the line is its model
    // answer and the first pass already handled it; it is never handed to an earlier MCQ instead.
    if (row?.type === 'essay') continue;
    const options: string[] = Array.isArray(row?.options) ? row.options : [];
    if (options.length < 2) continue;
    const { byLetter, byText, exact } = labelTargets(label.value, options);
    const letterOk = byLetter >= 0 && byLetter < options.length;
    const textOk = byText >= 0 && byText < options.length;
    if (!letterOk || !textOk) continue;
    if (byLetter !== byText) {
      // The line says one thing by its letter and another by its words. When the words are exactly one
      // option's own text they are the file's own reading and the letter is the half that depends on
      // the order the transcription gave the options, so the words win - and the row is counted and
      // logged, so a run says how many answers rested on that. A near match or a tie decides nothing
      // and the row keeps what it had.
      const decided = exact.length === 1 ? exact[0] : -1;
      if (decided < 0) {
        report.disagreed += 1;
        consumed.add(target);
        continue;
      }
      report.wordingWon += 1;
      console.info('SCAN-ANSWER-WORDING', JSON.stringify({
        row: target + 1,
        stem: String(row?.text || '').slice(0, 70),
        label: String(label.value || '').slice(0, 70),
        letterSaid: byLetter,
        wordsSaid: decided,
      }));
      consumed.add(target);
      if (row.correctIndex === decided) continue;
      row.correctIndex = decided;
      row.correctAnswer = options[decided];
      row.answerSource = 'label';
      report.attached += 1;
      continue;
    }
    report.usable += 1;
    consumed.add(target);
    if (row.correctIndex === byLetter && normalize(row.correctAnswer) === normalize(options[byLetter])) continue;
    row.correctIndex = byLetter;
    row.correctAnswer = options[byLetter];
    row.answerSource = 'label';
    report.overrode += 1;
    report.attached += 1;
  }

  const kept = list.filter(row => {
    const stem = String(row?.text || '').trim();
    const isLabelRow = ANSWER_LABEL.test(stem) || TRUE_FALSE_LABEL.test(stem);
    if (isLabelRow) {
      report.dropped += 1;
      if (report.droppedSamples.length < 20) report.droppedSamples.push(stem.slice(0, 140));
      return false;
    }
    return true;
  });
  return { rows: kept, report };
}
