import type { GenerationCoverage } from '../types';

/**
 * One banner for one quiz.
 *
 * The banner and the editor were fed from different places: the editor is filled by the creator's
 * own generation path (one call, or one per rendered page), while the banner listened for an event
 * that only the generator hook published. When both paths ran on the same file the banner kept the
 * first call's numbers and the editor held the second call's questions — 16 against 23 on a
 * one-page Arabic file. The rule now: whichever call fills the editor also publishes its coverage,
 * and when several calls were merged the banner shows the sum with the merged question count.
 */
export function mergeGenerationCoverage(
  coverages: Array<GenerationCoverage | null | undefined>,
  mergedQuestionCount: number,
): GenerationCoverage | null {
  const parts = coverages.filter((coverage): coverage is GenerationCoverage => Boolean(coverage));
  if (!parts.length) return null;
  const total = (pick: (coverage: GenerationCoverage) => number | undefined): number =>
    parts.reduce((sum, coverage) => sum + (pick(coverage) || 0), 0);
  return {
    sourceChars: total(coverage => coverage.sourceChars),
    sectionCount: total(coverage => coverage.sectionCount),
    sectionsProcessed: total(coverage => coverage.sectionsProcessed),
    sectionsFailed: total(coverage => coverage.sectionsFailed),
    sectionsEmpty: total(coverage => coverage.sectionsEmpty),
    questionsWithoutMarkedAnswer: total(coverage => coverage.questionsWithoutMarkedAnswer),
    questionsProposed: total(coverage => coverage.questionsProposed),
    questionsRepaired: total(coverage => coverage.questionsRepaired),
    questionsDropped: total(coverage => coverage.questionsDropped),
    droppedByReason: {
      tooFewOptions: total(coverage => coverage.droppedByReason?.tooFewOptions),
      unresolvableAnswerKey: total(coverage => coverage.droppedByReason?.unresolvableAnswerKey),
      unsupportedGrounding: total(coverage => coverage.droppedByReason?.unsupportedGrounding),
      duplicates: total(coverage => coverage.droppedByReason?.duplicates),
      notInSource: total(coverage => coverage.droppedByReason?.notInSource),
    },
    groundingDropSamples: parts.flatMap(coverage => coverage.groundingDropSamples || []).slice(0, 40),
    // Every part that wants to say something gets to say it, once.
    warnings: [...new Set(parts.flatMap(coverage => coverage.warnings || []))],
    // The count the reader sees beside it is the editor's own, so this has to be the merged count and
    // not the sum of what each call claimed to return.
    questionsReturned: mergedQuestionCount,
  };
}

/** Publishes the coverage of the call that actually filled the editor. */
export function publishGenerationCoverage(coverage: GenerationCoverage | null): void {
  if (typeof window === 'undefined') return;
  if (!coverage) {
    window.dispatchEvent(new CustomEvent('quizspace:generation-coverage-clear'));
    return;
  }
  window.dispatchEvent(new CustomEvent('quizspace:generation-coverage', { detail: coverage }));
}
