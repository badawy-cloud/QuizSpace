import { deduplicateSimilarQuestions } from '../../worker/src/transcriptionQuestionDedup';
import { mergeExtractedRows } from './mergeExtractedQuestions';

export interface ScannedQuestion {
  text?: unknown;
  correctAnswer?: unknown;
  options?: unknown;
  explanation?: unknown;
  number?: unknown;
}

/** Merge figure-derived questions without reintroducing page questions about the same fact. */
export function mergeScannedFigureQuestions<T extends ScannedQuestion>(pageQuestions: T[], figureQuestions: T[]): {
  questions: T[];
  duplicatesDropped: number;
} {
  const result = deduplicateSimilarQuestions([...pageQuestions, ...figureQuestions]);
  // The near-duplicate pass above keeps a pair whose answers differ, which is right for two questions
  // about the same fact and wrong for one question read twice: p5's page read and its figure read came
  // back with the same ration question answered 8 kg and 10 kg. A student sees one statement marked two
  // ways and cannot tell which the paper meant, so the stem alone is the identity here too.
  const merged: T[] = [];
  mergeExtractedRows(merged, result.questions);
  return {
    questions: merged,
    duplicatesDropped: result.duplicatesDropped + (result.questions.length - merged.length),
  };
}
