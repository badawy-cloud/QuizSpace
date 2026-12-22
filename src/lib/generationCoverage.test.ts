import { describe, expect, it } from 'vitest';
import { mergeGenerationCoverage } from './generationCoverage';
import type { GenerationCoverage } from '../types';

const part = (overrides: Partial<GenerationCoverage>): GenerationCoverage => ({
  sourceChars: 1_000,
  sectionCount: 1,
  sectionsProcessed: 1,
  sectionsFailed: 0,
  sectionsEmpty: 0,
  questionsWithoutMarkedAnswer: 0,
  questionsProposed: 10,
  questionsRepaired: 9,
  questionsDropped: 1,
  droppedByReason: { tooFewOptions: 1, unresolvableAnswerKey: 0, unsupportedGrounding: 0, duplicates: 0 },
  questionsReturned: 9,
  ...overrides,
});

describe('mergeGenerationCoverage', () => {
  it('describes every call that contributed questions, not just the last one', () => {
    const merged = mergeGenerationCoverage([part({ questionsReturned: 16 }), part({ questionsReturned: 7 })], 23);
    expect(merged?.sectionCount).toBe(2);
    expect(merged?.questionsProposed).toBe(20);
    expect(merged?.questionsReturned).toBe(23);
  });

  it('reports the editor count rather than the sum of what each call claimed', () => {
    expect(mergeGenerationCoverage([part({ questionsReturned: 16 }), part({ questionsReturned: 7 })], 21)?.questionsReturned).toBe(21);
  });

  it('adds the drop reasons up', () => {
    const merged = mergeGenerationCoverage([
      part({ droppedByReason: { tooFewOptions: 1, unresolvableAnswerKey: 2, unsupportedGrounding: 3, duplicates: 4, notInSource: 7 } }),
      part({ droppedByReason: { tooFewOptions: 5, unresolvableAnswerKey: 0, unsupportedGrounding: 0, duplicates: 0, notInSource: 3 } }),
    ], 10);
    // notInSource is carried too: it is usually the largest reason a scanned page loses its rows,
    // and the banner cannot name a reason the merge throws away.
    expect(merged?.droppedByReason).toEqual({ tooFewOptions: 6, unresolvableAnswerKey: 2, unsupportedGrounding: 3, duplicates: 4, notInSource: 10 });
    expect(merged?.questionsDropped).toBe(2);
  });

  it('has nothing to say when no call reported coverage', () => {
    expect(mergeGenerationCoverage([], 5)).toBeNull();
    expect(mergeGenerationCoverage([undefined, null], 5)).toBeNull();
  });

  it('keeps the guard samples bounded', () => {
    const samples = Array.from({ length: 30 }, (_, index) => ({ question: `q${index}`, term: 'term' }));
    const merged = mergeGenerationCoverage([part({ groundingDropSamples: samples }), part({ groundingDropSamples: samples })], 5);
    expect(merged?.groundingDropSamples?.length).toBe(40);
  });
});
