/**
 * The file's own answer mark, applied to the rows a model returned.
 *
 * A paper that marks its answer in the file (a tick beside the option, a bold option, a red option) has
 * already stated the key. When the reader can see that mark, a row must never come back with no answer,
 * and a model's guess must never outrank the paper. The analyser reads the mark per block; this applies
 * it to the rows the model produced, matched on the option set or the stem, so a mark found on question 3
 * cannot settle question 7 that happens to share an option.
 */
import type { AnalyserResult, AnalyserQuestion } from './questionPaperAnalyser';

const NOISE = /[^\p{L}\p{N}]+/gu;

export function answerSignature(value: unknown): string {
  return String(value ?? '').normalize('NFKC').replace(NOISE, '').toLocaleLowerCase();
}

function optionSignature(options: unknown): string {
  if (!Array.isArray(options)) return '';
  return options.map(option => answerSignature(option)).filter(Boolean).sort().join('|');
}

function stemSignature(value: unknown): string {
  return answerSignature(value).slice(0, 120);
}

export interface MarkedAnswerResult<T> {
  questions: T[];
  /** Rows whose answer came from the file's mark. */
  fromMark: number;
  /** Rows where a model had answered something else and the paper's mark overrode it. */
  overridden: number;
  /** Rows a mark could not be attributed to, kept for the caller to report. */
  unmatched: number;
}

/**
 * Apply every answer the analyser read from a mark to the matching row.
 *
 * Only rows the analyser resolved from a mark are used: a key table or a model's own guess is not the
 * file saying which option is correct.
 */
export function applyMarkedAnswers<T extends Record<string, any>>(
  questions: T[],
  analysis: AnalyserResult | null | undefined,
): MarkedAnswerResult<T> {
  const marked = (analysis?.questions || []).filter(
    (question: AnalyserQuestion) => question.answerSource === 'marked' && question.correctIndex !== null,
  );
  if (!marked.length || !questions.length) {
    return { questions, fromMark: 0, overridden: 0, unmatched: 0 };
  }
  const byOptions = new Map<string, AnalyserQuestion>();
  const byStem = new Map<string, AnalyserQuestion>();
  for (const question of marked) {
    const options = optionSignature(question.options.map(option => option.text));
    if (options) byOptions.set(options, question);
    const stem = stemSignature(question.text);
    if (stem) byStem.set(stem, question);
  }
  let fromMark = 0;
  let overridden = 0;
  let unmatched = 0;
  const rows = questions.map(question => {
    const options = Array.isArray(question?.options) ? question.options : [];
    if (!options.length) return question;
    const source = byOptions.get(optionSignature(options)) || byStem.get(stemSignature(question.text));
    if (!source || source.correctIndex === null) {
      unmatched += 1;
      return question;
    }
    // The analyser's index is into its own option list, which is the same list in the same order: the
    // signature matched, so the order matched. Guard the index anyway, and fall back to the marked text.
    const markedText = source.options[source.correctIndex]?.text ?? '';
    let index = source.correctIndex;
    if (index >= options.length) {
      index = options.findIndex((option: unknown) => answerSignature(option) === answerSignature(markedText));
    }
    if (index < 0 || index >= options.length) {
      unmatched += 1;
      return question;
    }
    const answer = String(options[index] ?? '');
    const previous = Number.isInteger(question.correctIndex) ? question.correctIndex : -1;
    // Every row the mark settles counts, including one a model had already got right: the count says
    // how much of the key came from the paper, and a silent zero must not read as "the mark was used".
    fromMark += 1;
    if (previous === index && question.correctAnswer === answer) return question;
    if (previous >= 0 && previous !== index) overridden += 1;
    return { ...question, correctIndex: index, correctAnswer: answer, answerSource: 'marked', reviewRequired: false };
  });
  return { questions: rows, fromMark, overridden, unmatched };
}
