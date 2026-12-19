import { describe, expect, it } from 'vitest';
import { isFirstAttemptNumber } from './attemptNumber';

describe('isFirstAttemptNumber', () => {
  it('accepts a genuine first attempt', () => {
    expect(isFirstAttemptNumber(1)).toBe(true);
    expect(isFirstAttemptNumber('1')).toBe(true);
  });

  it('rejects retakes', () => {
    expect(isFirstAttemptNumber(2)).toBe(false);
    expect(isFirstAttemptNumber(16)).toBe(false);
  });

  it('fails closed when the column is missing or unusable', () => {
    expect(isFirstAttemptNumber(undefined)).toBe(false);
    expect(isFirstAttemptNumber(null)).toBe(false);
    expect(isFirstAttemptNumber('')).toBe(false);
    expect(isFirstAttemptNumber('abc')).toBe(false);
    expect(isFirstAttemptNumber(NaN)).toBe(false);
    expect(isFirstAttemptNumber(0)).toBe(false);
  });
});
