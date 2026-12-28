import { normalizeAnswerText } from './extraction/schemas';

const ARABIC_DIACRITICS_AND_TATWEEL = /[\u064B-\u065F\u0670\u0640]/gu;
const ARABIC_ALEF_VARIANTS = /[أإآٱ]/gu;
const ARABIC_YA_VARIANTS = /[ىئ]/gu;
const CONTENT_STOP_WORDS = new Set([
  'ما', 'ماذا', 'متى', 'كيف', 'كم', 'هل', 'هو', 'هي', 'في', 'من', 'إلى', 'على', 'عن',
  'ماهو', 'ماهي', 'الذي', 'التي', 'هذا', 'هذه', 'ذلك', 'تلك', 'كان', 'كانت', 'تم', 'يتم',
  'تبلغ', 'يبلغ', 'تقريبًا', 'تقريبا', 'نحو', 'حوالي', 'أي', 'احدى', 'إحدى', 'وما', 'وهو', 'وهي',
]);

/** Normalizes Arabic spelling and removes diacritics for conservative comparison. */
export function normalizeArabicQuestionContent(value: unknown): string {
  return normalizeAnswerText(value)
    .replace(ARABIC_DIACRITICS_AND_TATWEEL, '')
    .replace(ARABIC_ALEF_VARIANTS, 'ا')
    .replace(ARABIC_YA_VARIANTS, 'ي')
    .replace(/[ؤ]/gu, 'و')
    .replace(/[ـ\p{P}\p{S}]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function contentWords(question: any): Set<string> {
  const normalized = normalizeArabicQuestionContent(question?.text || '');
  return new Set(normalized.split(' ').map(word => word.replace(/^و(?=.{3,})/u, '')).filter(word => word.length > 1 && !CONTENT_STOP_WORDS.has(word)));
}

/**
 * Two rows the paper numbered differently are two questions, however alike their stems: a bank asks
 * "What is the name of the apparatus shown in the figure?" at Q1 (kymograph) and again at Q22
 * (sphygmomanometer), and stem identity alone deleted one of them. Only rows with no paper number,
 * or the same one, may merge.
 */
export function differentPaperNumbers(left: any, right: any): boolean {
  // Numbering restarts per section (MCQ 15, true/false 15, essay 15 are three questions), so the
  // section is part of the identity when both rows carry one.
  if (left?.paperSection && right?.paperSection && left.paperSection !== right.paperSection) return true;
  const a = Number(left?.paperNumber ?? (left?.analyserResolved ? left?.number : NaN));
  const b = Number(right?.paperNumber ?? (right?.analyserResolved ? right?.number : NaN));
  return Number.isInteger(a) && a > 0 && Number.isInteger(b) && b > 0 && a !== b;
}

function sameFactByConservativeOverlap(left: any, right: any): boolean {
  if (differentPaperNumbers(left, right)) return false;
  if (normalizeArabicQuestionContent(left?.correctAnswer) !== normalizeArabicQuestionContent(right?.correctAnswer)) return false;
  const a = contentWords(left);
  const b = contentWords(right);
  if (a.size < 3 || b.size < 3) return false;
  let shared = 0;
  for (const word of a) if (b.has(word)) shared += 1;
  const overlap = shared / Math.min(a.size, b.size);
  const union = new Set([...a, ...b]).size;
  const jaccard = shared / Math.max(1, union);
  return overlap >= 0.8 && jaccard >= 0.65;
}

function completenessScore(question: any): number {
  const options = Array.isArray(question?.options) ? question.options : [];
  return options.length * 100 + String(question?.text || '').trim().length + String(question?.explanation || '').trim().length * 0.2;
}

/** Merges only pairs with the same normalized answer and very high content-word overlap. */
export function deduplicateSimilarQuestions<T extends Record<string, any>>(questions: T[]): {
  questions: T[];
  duplicatesDropped: number;
  duplicatePairs: Array<{ kept: string; dropped: string }>;
} {
  const kept: T[] = [];
  const duplicatePairs: Array<{ kept: string; dropped: string }> = [];
  for (const question of questions) {
    const duplicateIndex = kept.findIndex(existing => sameFactByConservativeOverlap(existing, question));
    if (duplicateIndex < 0) {
      kept.push(question);
      continue;
    }
    const existing = kept[duplicateIndex];
    // A paper-numbered row is the paper's own reading; a later unnumbered copy (a figure pass)
    // never replaces it, however complete it looks - that is how complete stems came back truncated.
    const existingIsPaper = Number.isInteger(Number((existing as any).paperNumber)) && Number((existing as any).paperNumber) > 0;
    const candidateIsPaper = Number.isInteger(Number((question as any).paperNumber)) && Number((question as any).paperNumber) > 0;
    if (!(existingIsPaper && !candidateIsPaper) && completenessScore(question) > completenessScore(existing)) {
      kept[duplicateIndex] = question;
      duplicatePairs.push({ kept: question.text, dropped: existing.text });
    } else {
      duplicatePairs.push({ kept: existing.text, dropped: question.text });
    }
  }
  return { questions: kept.map((question, index) => ({ ...question, number: Number.isInteger(Number(question.number)) && Number(question.number) > 0 ? Number(question.number) : index + 1 })), duplicatesDropped: duplicatePairs.length, duplicatePairs };
}

/**
 * Two rows with the same stem are one question read twice.
 *
 * A scan is read section by section, and each section renumbers from one, so the same question can
 * come back from two sections with its options in a different order and its answer attached to only
 * one of them. The near-duplicate pass above compares answers and content, which keeps a pair whose
 * answers differ; a reader still sees the same question twice. This pass keys on the stem alone and
 * keeps the copy that carries an answer.
 */
/** A stem without the paper's own label in front: "(5) ", "5. ", "س5) ", "أ) ". */
export function stemWithoutLabel(text: unknown): string {
  let stem = normalizeArabicQuestionContent(text);
  // A copy can carry two labels: the paper's own and the model's renumbering in front of it
  // ("4. (5) In a herd of 240 cows..."), so labels come off until none is left.
  for (let pass = 0; pass < 4; pass += 1) {
    const next = stem.replace(/^\s*(?:[a-d]|[أ-ي]|\d{1,3})\s+/u, '').trim();
    if (next === stem) break;
    stem = next;
  }
  return stem;
}

/**
 * One stem, one row - and the same question read twice is one question even when one copy was cut short.
 *
 * p4's two-column sheet came back with every question twice: once carrying the paper's label and cut at
 * the column edge ("(5) In a herd of 240 cows, 15% showed silent heat."), once clean and complete. The
 * label is not part of the question, and a copy that is a prefix of the other is the same question read
 * a second time, so they collapse; the complete copy wins, and an answered copy beats an unanswered one.
 */
export function dedupeOnStem<T extends Record<string, any>>(questions: T[]): { questions: T[]; dropped: number } {
  const kept: T[] = [];
  const indexByStem = new Map<string, number>();
  const answered = (row: any) => row?.correctIndex !== null && row?.correctIndex !== undefined;
  const sameQuestion = (a: string, b: string) => {
    if (a === b) return true;
    const [shorter, longer] = a.length <= b.length ? [a, b] : [b, a];
    return shorter.length >= 40 && longer.startsWith(shorter);
  };
  for (const question of Array.isArray(questions) ? questions : []) {
    const stem = stemWithoutLabel(question?.text);
    if (!stem) {
      kept.push(question);
      continue;
    }
    const at = kept.findIndex(row => !differentPaperNumbers(row, question) && sameQuestion(stemWithoutLabel((row as any)?.text), stem));
    if (at === undefined || at < 0) {
      indexByStem.set(stem, kept.length);
      kept.push(question);
      continue;
    }
    const existing = kept[at] as any;
    const existingAnswered = answered(existing);
    const candidateAnswered = answered(question);
    // The complete copy wins over a cut one; between two complete copies the answered one wins.
    const existingStem = stemWithoutLabel(existing?.text);
    if (candidateAnswered && !existingAnswered) kept[at] = question;
    else if (candidateAnswered === existingAnswered && stem.length > existingStem.length) kept[at] = question;
  }
  return { questions: kept, dropped: Math.max(0, (questions?.length || 0) - kept.length) };
}
