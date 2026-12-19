import { describe, expect, it } from 'vitest';
import { generatedQuestionTarget } from './generatedTarget';

describe('generatedQuestionTarget', () => {
  it('follows the size of the material', () => {
    expect(generatedQuestionTarget(3_500)).toBe(10);
    expect(generatedQuestionTarget(35_000)).toBe(100);
    expect(generatedQuestionTarget(100_000)).toBe(286);
    expect(generatedQuestionTarget(300_000)).toBe(858);
  });

  it('does not flatten at the old 120-question ceiling past 42,000 characters', () => {
    const atFortyTwoThousand = generatedQuestionTarget(42_000);
    expect(atFortyTwoThousand).toBe(120);
    // the old constant made every one of these the same number
    expect(generatedQuestionTarget(100_000)).toBeGreaterThan(atFortyTwoThousand);
    expect(generatedQuestionTarget(200_000)).toBeGreaterThan(generatedQuestionTarget(100_000));
    expect(generatedQuestionTarget(400_000)).toBeGreaterThan(generatedQuestionTarget(200_000));
  });

  it('keeps a small floor and a runaway guard', () => {
    expect(generatedQuestionTarget(0)).toBe(3);
    expect(generatedQuestionTarget(200)).toBe(3);
    expect(generatedQuestionTarget(10_000_000)).toBe(1_200);
  });
});
