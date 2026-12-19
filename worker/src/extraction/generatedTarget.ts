/**
 * How many questions a generated document should aim for.
 *
 * This used to be capped flat at 120 for every generated file, so any source past 42,000 characters
 * (120 x 350) asked for the same number of questions: a 40-page file and a 200-page file came back
 * the same size, and the count stopped following the material. The source is now split into small
 * sections (about 20 questions each), so the per-reply limit is what bounds a request and this only
 * needs to be a runaway guard rather than the number the count converges on.
 *
 * Lives on its own with no imports so the rule can be tested without a provider or a database.
 */
export const CHARS_PER_GENERATED_QUESTION = 350;
export const MAX_GENERATED_QUESTIONS = 1_200;

export function generatedQuestionTarget(textLength: number): number {
  return Math.min(MAX_GENERATED_QUESTIONS, Math.max(3, Math.ceil(Math.max(0, textLength) / CHARS_PER_GENERATED_QUESTION)));
}
