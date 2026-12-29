import { describe, expect, it } from 'vitest';
import { generatedQuestionTarget } from './generatedTarget';

describe('generatedQuestionTarget (auto count)', () => {
  it('follows material size within a reliable auto range', () => {
    expect(generatedQuestionTarget(3_000)).toBe(5);
    expect(generatedQuestionTarget(6_000)).toBe(10);
    expect(generatedQuestionTarget(12_000)).toBe(20);
    expect(generatedQuestionTarget(18_000)).toBe(30);
  });
  it('caps auto so one run finishes instead of asking for hundreds', () => {
    // SECTION 9 regression: auto asked for ~1 question per 350 chars with no
    // practical cap, chunk targets exceeded one agent reply and the whole
    // generation failed. Manual counts still go to 500 via chunking.
    expect(generatedQuestionTarget(100_000)).toBe(30);
    expect(generatedQuestionTarget(10_000_000)).toBe(30);
    expect(generatedQuestionTarget(0)).toBe(5);
  });
});
