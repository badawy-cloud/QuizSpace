/**
 * A printed answer label belongs to the question above it, never to a new row and never to an
 * option. A live sheet's «الإجابة النموذجية: …» came back as an MCQ option, and the essay it
 * belonged to had no answer at all, which is the requirement the owner keeps repeating: read the
 * correct answer from whatever mark the file uses, including an essay's model answer.
 */
export interface AttachReport {
  attached: number;
  /** Rows that were the label line itself, removed from the question list. */
  dropped: number;
  droppedSamples: string[];
}

const TRUE_FALSE_LABEL = /^\s*(?:الإجابة|الجواب|answer)\s*[:：-]\s*(صح|صحيحة|صحيح|خطأ|خاطئة|خطا|true|false|t|f|√|×)\s*$/iu;
const ANSWER_LABEL = /^\s*(?:الإجابة\s+النموذجية|الإجابة\s+المثالية|الإجابة\s+الصحيحة|model\s+answer|correct\s+answer|answer)\s*[:：-]\s*(.+)$/iu;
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

function hasKey(row: any): boolean {
  if (row?.type === 'essay') return Boolean(String(row?.correctAnswer || '').trim());
  return typeof row?.correctIndex === 'number' && row.correctIndex >= 0;
}

/**
 * Attach each labelled answer to the nearest question above it that has no key, and take label
 * lines out of the question list. A label with nothing above it is dropped and named, not published.
 */
export function attachLabeledAnswers(rows: any[], sectionText: string): { rows: any[]; report: AttachReport } {
  const report: AttachReport = { attached: 0, dropped: 0, droppedSamples: [] };
  const text = String(sectionText || '');
  const list = Array.isArray(rows) ? [...rows] : [];

  const positions = list.map(row => {
    const stem = String(row?.text || '').trim();
    return stem ? text.indexOf(stem.slice(0, 40)) : -1;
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
      if (!representedByRow) {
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
