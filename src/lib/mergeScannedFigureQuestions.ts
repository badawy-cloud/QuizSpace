import { deduplicateSimilarQuestions } from '../../worker/src/transcriptionQuestionDedup';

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
  return { questions: result.questions, duplicatesDropped: result.duplicatesDropped };
}
