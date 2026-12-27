/**
 * Is this extraction believable?
 *
 * Five real papers came back wrong in every direction: 175 questions from an essay paper, 22 from a
 * table of answer letters, 31 where the paper has 25, and 0 from a clean text exam. None of them looked
 * like a failure to the job: it stored the rows and moved on.
 *
 * This decides, from the paper's own text and the rows that came out of it, whether the result can be
 * trusted. It is deliberately generous: one reason is enough to send the paper to the slower page-level
 * pass, and a paper that passes here is one we are willing to show a student. The cheap path is only
 * worth having if it cannot wave a bad extraction through.
 *
 * The rules are the four shapes of failure we have seen, not a score:
 *   - no questions at all;
 *   - a question with no answer, on a paper that prints answers;
 *   - a count that does not match the paper's own question marks and numbering;
 *   - a "question" that is a table row, a run of letters, or a fragment too short to be a question.
 */

export type SuspicionReason =
  | 'no_questions'
  | 'missing_answers'
  | 'count_mismatch'
  | 'table_like_question';

export interface ExtractedQuestionShape {
  text?: unknown;
  type?: unknown;
  options?: unknown;
  correctAnswer?: unknown;
  correctIndex?: unknown;
}

export interface ExtractionInspection {
  suspicious: boolean;
  reasons: SuspicionReason[];
  extracted: number;
  /** Question marks plus numbered-question markers the paper itself prints. */
  markers: number;
  withoutAnswer: number;
  tableLike: number;
}

const QUESTION_MARK = /[?؟]/g;
const NUMBERED = /(?:^|\n)\s*(?:\(?\d{1,3}\)?\s*[.)\-:]|(?:س|السؤال)\s*\d{1,3})/g;

/** How many questions the paper itself appears to contain, by its own punctuation and numbering. */
export function countQuestionMarkers(sourceText: string): number {
  const text = String(sourceText || '');
  if (!text.trim()) return 0;
  const marks = (text.match(QUESTION_MARK) || []).length;
  const numbered = (text.match(NUMBERED) || []).length;
  // A paper numbers its questions or asks them; the larger of the two is the better estimate, and the
  // numbering is capped by the marks so a long answer key of numbered lines does not inflate it alone.
  if (marks === 0) return numbered;
  return Math.max(marks, Math.min(numbered, marks * 3));
}

/** A question that cannot be one: a run of letters or numbers, or a fragment with no words in it. */
export function looksLikeTableRow(text: string): boolean {
  const value = String(text || '').trim();
  if (!value) return true;
  const words = value.split(/\s+/).filter(Boolean);
  if (words.length < 3) return true;
  const singleLetters = words.filter(word => /^[A-Za-z\u0621-\u064A]$/.test(word)).length;
  if (singleLetters >= Math.max(3, Math.floor(words.length * 0.6))) return true;
  const digitsOnly = words.filter(word => /^\d{1,4}$/.test(word)).length;
  if (digitsOnly >= Math.max(3, Math.floor(words.length * 0.6))) return true;
  // A row of letters separated by punctuation, like "E D E C A E" or "A|B|C|D".
  if (/^(?:[A-Za-z]\s*[|,\-–]?\s*){4,}$/.test(value)) return true;
  return false;
}

function hasAnswer(question: ExtractedQuestionShape): boolean {
  const answer = typeof question.correctAnswer === 'string' ? question.correctAnswer.trim() : '';
  const index = typeof question.correctIndex === 'number' ? question.correctIndex : -1;
  return answer.length > 0 || index >= 0;
}

/**
 * The verdict for one extraction. `answersExpected` is whether the paper prints its answers at all: a
 * paper with no answer key is not suspicious for having none, and a paper with one is.
 */
export function inspectExtraction(
  questions: ExtractedQuestionShape[],
  sourceText: string,
  options: { answersExpected?: boolean } = {},
): ExtractionInspection {
  const rows = Array.isArray(questions) ? questions : [];
  const reasons: SuspicionReason[] = [];
  const extracted = rows.length;
  if (extracted === 0) reasons.push('no_questions');

  const withoutAnswer = rows.filter(question => !hasAnswer(question)).length;
  if (extracted > 0 && withoutAnswer > 0 && options.answersExpected !== false) {
    reasons.push('missing_answers');
  }

  const markers = countQuestionMarkers(sourceText);
  if (extracted > 0 && markers > 0) {
    const allowance = Math.max(2, Math.round(markers * 0.35));
    if (Math.abs(extracted - markers) > allowance) reasons.push('count_mismatch');
  }

  const tableLike = rows.filter(question => looksLikeTableRow(String(question?.text ?? ''))).length;
  if (tableLike > 0) reasons.push('table_like_question');

  return {
    suspicious: reasons.length > 0,
    reasons,
    extracted,
    markers,
    withoutAnswer,
    tableLike,
  };
}
