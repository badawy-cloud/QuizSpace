/**
 * Completeness as arithmetic.
 *
 * A transcription of a question paper numbers its own questions. If a part returns fewer rows than
 * the transcription holds numbers, the gap is a set difference, not a judgement call: the numbers are
 * in the text, the rows carry their own numbers, and what is left over is what was never asked for.
 * The gap is asked for once, by number, and whatever survives that is named rather than rounded into
 * a total that hides it.
 *
 * Coverage is decided on the questions' wording, not on the rows' numbering. A model asked to read a
 * page often returns the right questions without their numbers, and a comparison by number would call
 * every one of those missing and re-ask for questions it already has.
 */

/** A line that opens with a question number: "40 ليس من أبعاد...", "40) ...", "40. ...", "40 - ...". */
const NUMBERED_LINE = /^\s*(\d{1,3})\s*[*_`]*\s*(?:[).:\-–—]\s*[*_`]*|\s+)(\S.*)$/u;
/** A line that is only the number: the OCR puts it on its own line on some pages. */
const NUMBER_ONLY_LINE = /^\s*(\d{1,3})\s*[*_`]*\s*[).:\-–—]?\s*[*_`]*\s*$/u;

export interface NumberedQuestion {
  number: number;
  stem: string;
}

function normalize(value: unknown): string {
  return String(value ?? '')
    .replace(/[إأآا]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/[ىي]/g, 'ي')
    .replace(/[\u064B-\u0652\u0670\u0640]/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
}

/**
 * The paper's own numbered questions, with the wording that follows each number. A number on a line
 * of its own takes the next line as its stem, which is how some pages print them.
 */
/**
 * The scan reading marks the paper's own numbers up: it writes "**1.** صدر الإعلان..." and
 * "**2.**" on a line of its own. The markers are the reader's, not the paper's, so they come off
 * before the number is looked for - otherwise every page of a paper the OCR marked up this way
 * reads as unnumbered, and both the numbering cap and the coverage check go blind on it.
 */
function stripReadingMarkup(line: string): string {
  return String(line || '').replace(/^[\s*_`#>]+/u, '');
}

export function numberedQuestionLines(text: string): NumberedQuestion[] {
  const lines = String(text || '').split(/\r?\n/).map(stripReadingMarkup);
  const out: NumberedQuestion[] = [];
  const known = new Set<number>();
  for (let i = 0; i < lines.length; i += 1) {
    const line = lines[i];
    const onlyNumber = line.match(NUMBER_ONLY_LINE);
    const inline = onlyNumber ? null : line.match(NUMBERED_LINE);
    if (!onlyNumber && !inline) continue;
    let stem = inline ? inline[2].trim() : '';
    if (!stem) {
      // The number stands alone; its stem is the next line that carries words.
      for (let j = i + 1; j < Math.min(i + 3, lines.length); j += 1) {
        const next = lines[j].trim();
        if (next) { stem = next; break; }
      }
    }
    if (!onlyNumber) {
      // A key grid ("1 أ 11 د 21 أ 31 أ 41 أ") opens with a number too, but it is a row of letters,
      // not a question. A real stem has words; a grid is mostly single characters.
      const tokens = stem.split(/\s+/).filter(Boolean);
      const singles = tokens.filter(token => token.length === 1).length;
      // A stem is made of words. A row of marks and answer fragments - the reading of a page whose
      // questions were lost keeps only "☑ 20 (d) 50 (b)" - has the number but not the words, and it
      // must not pass for a numbered question, or that page reads as numbered and is never re-read.
      const wordy = tokens.filter(token => /\p{L}{2,}/u.test(token)).length;
      if (tokens.length < 3 || singles / tokens.length >= 0.4 || wordy < 2) continue;
    }
    const number = Number((onlyNumber || inline)![1]);
    if (!Number.isInteger(number) || number < 1 || number > 400 || known.has(number)) continue;
    known.add(number);
    out.push({ number, stem });
  }
  return out;
}

/** The distinct question numbers the transcription itself carries, in document order. */
export function numberedQuestionsInTranscription(text: string): number[] {
  return numberedQuestionLines(text).map(question => question.number);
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

/**
 * Whether a row answers the paper's question, judged on the wording of both. A row whose number says
 * 12 but whose words are question 14's is question 14; a row with no number at all still counts when
 * its words are the paper's. Numbers alone are the weaker signal, so they are only the tie-break.
 */
function rowCoversQuestion(row: any, question: NumberedQuestion): boolean {
  const rowNumberValue = rowNumber(row);
  if (rowNumberValue === question.number) return true;
  const rowText = normalize(String(row?.text ?? '').replace(/^\s*\d{1,3}\s*(?:[).:\-–—]\s*|\s+)/u, ''));
  const stem = normalize(question.stem);
  if (!rowText || !stem) return false;
  if (rowText === stem) return true;
  if (rowText.includes(stem) || stem.includes(rowText)) return true;
  const stemTokens = stem.split(' ').filter(token => token.length >= 3);
  if (!stemTokens.length) return false;
  const rowTokens = new Set(rowText.split(' '));
  const shared = stemTokens.filter(token => rowTokens.has(token)).length;
  return shared / stemTokens.length >= 0.6;
}

/** Questions the transcription holds that no returned row covers. */
export function uncoveredQuestions(questions: NumberedQuestion[], rows: any[]): NumberedQuestion[] {
  const list = Array.isArray(rows) ? rows : [];
  return questions.filter(question => !list.some(row => rowCoversQuestion(row, question)));
}

/** Numbers the transcription holds that no returned row covers. */
export function missingQuestionNumbers(questions: NumberedQuestion[], rows: any[]): number[] {
  return uncoveredQuestions(questions, rows).map(question => question.number);
}

/**
 * Put a detached question number back on its stem's line.
 *
 * Some pages come out of the OCR with the number alone on a line, then the section label, then the
 * stem - the badge and the label sit at the same height on the card, so the reader takes them in that
 * order. Handed that text, a model loses the number's owner (that page group returns two rows of
 * eight), and any coverage check keyed on numbers cannot match the rows it does return. Joining the
 * number to the stem, skipping a short label line in between, makes that page look like every other
 * page before anything else reads it.
 */
export function joinDetachedNumbers(text: string): string {
  const lines = String(text || '').split(/\r?\n/);
  const out: string[] = [];
  const consumed = new Set<number>();
  const isLabelLine = (value: string): boolean => {
    const trimmed = value.trim();
    if (!trimmed || trimmed.length > 40) return false;
    if (/[:؟?]$/u.test(trimmed)) return false;
    return trimmed.split(/\s+/).filter(Boolean).length <= 3;
  };
  for (let i = 0; i < lines.length; i += 1) {
    if (consumed.has(i)) continue;
    const onlyNumber = lines[i].match(NUMBER_ONLY_LINE);
    if (!onlyNumber) { out.push(lines[i]); continue; }
    const number = onlyNumber[1];
    let target = -1;
    if (i + 1 < lines.length) {
      const next = lines[i + 1];
      if (isLabelLine(next) && i + 2 < lines.length && lines[i + 2].trim()) {
        target = i + 2;
        consumed.add(i + 1);
      } else if (next.trim()) {
        target = i + 1;
      }
    }
    if (target < 0) { out.push(lines[i]); continue; }
    out.push(`${number} ${lines[target].trim()}`);
    consumed.add(target);
  }
  return out.join('\n');
}

/**
 * Give each row the paper's own number for the question it answers.
 *
 * The model numbers every part from 1, so page 2's questions arrive as 1..8 while page 1 already
 * holds 1..7. Downstream the paper's numbering caps and de-duplicates rows, so the colliding part is
 * thrown away whole - and because merge order decides who collides, a different page group vanished
 * from every run, which read like flaky OCR for hours. Renumbering against the transcription's own
 * numbered lines before the merge removes the collision; a row that matches no numbered line keeps
 * the number it came with.
 */
export function renumberRowsToPaper<T extends Record<string, any>>(rows: T[], questions: NumberedQuestion[]): T[] {
  if (!questions.length) return rows;
  return (Array.isArray(rows) ? rows : []).map((row) => {
    const match = questions.find(question => rowCoversQuestion(row, question));
    if (!match) return row;
    if (rowNumber(row) === match.number) return row;
    return { ...row, number: match.number };
  });
}
