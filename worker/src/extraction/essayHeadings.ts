/**
 * A page that is a list of essay headings, read as a list.
 *
 * Dr. Mona's paper has 13 essay questions across pages 6 to 9. Each one is a short line - "Define
 * puberty", "Enumerate 3 function of estrogen hormone" - with its model answer underneath. Asked to
 * extract such a page, the model returned all six headings of page 8 and only one of the three on
 * page 9: on a page whose answers are numbered lists it collapses the headings into the first one.
 *
 * So the headings are found in the page itself rather than hoped for from the model. A heading is a
 * short line that is not an option, not a numbered answer line, and is followed by body text. Every
 * heading that the model did not return becomes a row whose stem is the paper's own line, which is
 * the one thing a scan is allowed to produce.
 */

const MAX_HEADING_WORDS = 10;

function isOptionLine(line: string): boolean {
  return /^\s*[A-Da-d][\)\.\-]\s+\S/.test(line) || /^\s*[أ-د][\)\.\-]\s+\S/.test(line);
}

function isAnswerNumberLine(line: string): boolean {
  return /^\s*\d+\s*[-–\.\)]\s+\S/.test(line);
}

/** The page marker the create flow puts in front of each page's text is not a heading. */
function isPageMarker(line: string): boolean {
  return /^-{2,}\s*(صفحة|page)\s*\d+\s*-{2,}$/i.test(line.trim());
}

/**
 * A section label is not a question: "Section I: True or False", "Part 2 - Short answers",
 * "ESSAY QUESTIONS:". p6 prints two of them in bold, right above its essay headings, and they came
 * back as two essay rows whose "model answer" was the whole section that followed.
 */
export function isSectionLabel(line: string): boolean {
  return /^(section|part|unit|chapter)\s*[IVXivx\d]+\b/u.test(line.trim())
    || /^(section|part|unit|chapter)\b[^?]{0,40}:/iu.test(line.trim());
}

/** A heading asks the student to do something; a title names the paper. */
const IMPERATIVE = /^(list|define|explain|compare|contrast|enumerate|describe|state|write|give|mention|discuss|name|outline|identify|calculate|draw|show|why|how|what|when|which|who|prove|derive|find|solve|arrange|classify|justify|illustrate)\b/iu;

function isBullet(line: string): boolean {
  return /^\s*[•\-–*]\s+\S/.test(line);
}

function words(line: string): string[] {
  return line.trim().split(/\s+/).filter(Boolean);
}

export interface EssayHeading {
  text: string;
  answer: string;
}

/**
 * The essay headings on one page, with the body text under each as the model answer.
 *
 * Only a page with no options at all is read this way: a page with A) B) C) D) lines is an MCQ page
 * and its short lines are stems, not headings.
 */
export function findEssayHeadings(pageText: string): EssayHeading[] {
  const lines = String(pageText || '').split(/\r?\n/);
  if (lines.some(isOptionLine)) return [];
  const candidates: number[] = [];
  // OCR wraps a sentence across lines: "…around the end of / estrus phase" is one sentence, and the
  // tail must not become a heading. A wrap follows a long line that does not close its sentence.
  let previousWasLongAndOpen = false;
  lines.forEach((raw, index) => {
    const line = raw.trim();
    if (!line) return;
    const isContinuation = previousWasLongAndOpen;
    previousWasLongAndOpen = words(line).length > 10 && !/[.:?!؟]\s*$/.test(line);
    if (isContinuation) return;
    if (line.length < 8) return;
    if (line.startsWith('|')) return;
    // A section label in capitals ("ESSAY QUESTIONS") is not a question on the paper.
    if (line === line.toUpperCase() && words(line).length >= 2) return;
    if (isOptionLine(line) || isAnswerNumberLine(line) || isBullet(line) || isPageMarker(line)) return;
    if (isSectionLabel(line)) return;
    // "Answer: True" is the key to the statement above it, not a heading of its own. p6 prints one
    // under every true/false statement, and each was becoming an essay row whose answer was the next
    // statement.
    if (/^answer\s*[:：]/iu.test(line)) return;
    if (words(line).length > MAX_HEADING_WORDS) return;
    if (/\.\s*$/.test(line) && !/[?؟]\s*$/.test(line)) return;
    const body = lines.slice(index + 1).map(part => part.trim()).filter(Boolean);
    if (!body.length) return;
    candidates.push(index);
  });
  // The paper's own title sits above its first section and looks like a heading: short, bold, followed
  // by text. It is not a question - it asks the student nothing - so the first candidate is dropped
  // when it names the paper rather than setting a task, and only when the page has headings to spare.
  if (candidates.length >= 3) {
    const first = candidates[0];
    const firstLine = lines[first].trim();
    if (!IMPERATIVE.test(firstLine) && !/[?؟]\s*$/.test(firstLine)) candidates.shift();
  }
  // A short answer line ("Estrogen") looks like a heading until you notice it has no body of its
  // own: the next non-empty line is the next heading. Drop one such line at a time and re-check,
  // because dropping it also changes what counts as the body of the heading above it.
  const kept = [...candidates];
  for (;;) {
    let victim = -1;
    let victimWords = Infinity;
    kept.forEach((index, position) => {
      const next = position + 1 < kept.length ? kept[position + 1] : lines.length;
      const body = lines.slice(index + 1, next).map(part => part.trim()).filter(Boolean);
      if (body.length) return;
      // The answer line is the short one: "Estrogen" is one word where the heading above it is
      // seven. Dropping the shorter of the two leaves the heading its answer.
      const count = words(lines[index]).length;
      if (count < victimWords) { victim = position; victimWords = count; }
    });
    if (victim < 0) break;
    kept.splice(victim, 1);
  }
  if (kept.length < 2) return [];
  return kept.map((index, position) => {
    const next = position + 1 < kept.length ? kept[position + 1] : lines.length;
    const answer = lines
      .slice(index + 1, next)
      .map(part => part.trim())
      .filter(Boolean)
      .join(' ')
      .slice(0, 1200);
    return { text: lines[index].trim(), answer };
  });
}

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
 * The headings the rows do not already cover, as essay rows. A heading the model returned is left
 * alone: its row may carry a better answer than the page's own text.
 */
export function headingsAsRows<T extends Record<string, any>>(rows: T[], pageText: string): { rows: T[]; added: number } {
  const headings = findEssayHeadings(pageText);
  const input = Array.isArray(rows) ? [...rows] : [];
  if (!headings.length) return { rows: input, added: 0 };
  const index = new Map<string, number>();
  input.forEach((row, position) => {
    const key = normalize(row?.text || '');
    if (key && !index.has(key)) index.set(key, position);
  });
  let changed = 0;
  for (const heading of headings) {
    const key = normalize(heading.text);
    if (!key) continue;
    const at = index.get(key);
    if (at === undefined) {
      // A heading the model did not return at all becomes a row of its own.
      input.push({
        text: heading.text,
        type: 'essay',
        options: [],
        correctAnswer: heading.answer,
        correctIndex: -1,
        generatedBy: 'headings/deterministic',
        reviewRequired: true,
      } as any);
      index.set(key, input.length - 1);
      changed += 1;
      continue;
    }
    // A heading the model returned as a multiple-choice row is still an essay question: the page
    // gives it no options, so a row with options invents them. The type is corrected and the page's
    // own text becomes the model answer.
    const row: any = input[at];
    // An essay row that came back with no model answer is the common case on a paper that prints one
    // under each heading: the model reads the heading and skips the paragraph. The page's own text is
    // the answer, and a student cannot check themselves against a question with no answer.
    const missingAnswer = !String(row?.correctAnswer ?? '').trim() && Boolean(heading.answer);
    if (row?.type !== 'essay' || (Array.isArray(row?.options) && row.options.length) || missingAnswer) {
      input[at] = {
        ...row,
        type: 'essay',
        options: [],
        correctIndex: -1,
        // The page's own text is the model answer; a label like "B" from the multiple-choice row
        // is not an answer to an essay question.
        correctAnswer: heading.answer || row?.correctAnswer || '',
        reviewRequired: true,
      };
      changed += 1;
    }
  }
  return { rows: input as T[], added: changed };
}

/** A line with the file's own typography: how heavy it is, how big, and where it sits on the page. */
export interface TypographicLine {
  text: string;
  bold?: boolean;
  size?: number;
  y?: number;
}

/**
 * The essay headings on a page, read by how the page looks rather than by how its sentences end.
 *
 * A person does not decide a line is a heading because it stops with a full stop - p6's eight
 * short-answer headings all end with one ("List the functions of estrogen in the female reproductive
 * tract."), and the shape rule threw every one of them away. They decide by the look and the position:
 * a heavier or larger line, set off from the text above it, standing alone before a block of text.
 *
 * Sentence shape is used only as a tie-breaker when the file carries no typography at all, which is the
 * scanned case - and there the existing reader already works.
 */
export function findEssayHeadingsFromLines(lines: TypographicLine[]): EssayHeading[] {
  const rows = (Array.isArray(lines) ? lines : [])
    .map(line => ({ text: String(line?.text || '').trim(), bold: Boolean(line?.bold), size: Number(line?.size) || 0, y: Number(line?.y) }))
    .filter(line => line.text);
  if (!rows.length) return [];
  if (rows.some(row => isOptionLine(row.text))) return [];
  // The body size is the size the page uses most, not the median: a page with as many headings as
  // paragraphs has its median sitting between the two, and nothing then looks larger than the body.
  const sizeCounts = new Map<number, number>();
  for (const row of rows) if (row.size > 0) sizeCounts.set(row.size, (sizeCounts.get(row.size) || 0) + 1);
  let bodySize = 0;
  let best = -1;
  for (const [size, count] of sizeCounts) {
    if (count > best || (count === best && size < bodySize)) { bodySize = size; best = count; }
  }
  const gaps = rows
    .map((row, index) => (index === 0 ? 0 : Math.abs((rows[index - 1].y ?? 0) - (row.y ?? 0))))
    .filter(gap => gap > 0)
    .sort((a, b) => a - b);
  const bodyGap = gaps.length ? gaps[Math.floor(gaps.length / 2)] : 0;
  const headings: EssayHeading[] = [];
  rows.forEach((row, index) => {
    if (isSectionLabel(row.text) || isPageMarker(row.text) || /^answer\s*[:：]/iu.test(row.text)) return;
    if (words(row.text).length > 14) return;
    // How the line looks: heavier than the body, or set larger than it.
    const heavy = row.bold || (bodySize > 0 && row.size >= bodySize * 1.12);
    if (!heavy) return;
    // Where it sits: a heading stands alone in front of a block of text that is not set the same way.
    // The gap above is a supporting signal, not a veto: a page with wide section spacing has headings
    // that sit closer to their own answer than to the section above, and requiring the gap cost three
    // of p6's eight headings.
    const body = rows.slice(index + 1).filter(next => !next.bold && next.size < row.size * 1.12).map(next => next.text);
    if (!body.length) return;
    headings.push({ text: row.text, answer: body.slice(0, 4).join(' ').trim() });
  });
  // The paper's title is heavy and short like a heading, but it names the paper instead of asking the
  // student anything, and it is the first heavy line on the page.
  if (headings.length >= 3 && !IMPERATIVE.test(headings[0].text) && !/[?؟]\s*$/.test(headings[0].text)) {
    headings.shift();
  }
  return headings;
}
