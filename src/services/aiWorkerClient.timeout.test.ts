import { describe, expect, it } from 'vitest';
import { EXTRACTION_TIMEOUT_MAX_MS, extractionTimeoutForPages } from './aiWorkerClient';

describe('extractionTimeoutForPages', () => {
  it('gives a long scan the time its pages need', () => {
    expect(extractionTimeoutForPages(11)).toBe(660_000);
  });

  it('never goes below the ordinary request timeout', () => {
    expect(extractionTimeoutForPages(1)).toBe(150_000);
  });

  it('stops at the ceiling instead of waiting forever', () => {
    expect(extractionTimeoutForPages(400)).toBe(EXTRACTION_TIMEOUT_MAX_MS);
  });

  it('treats a missing or nonsense page count as one page', () => {
    expect(extractionTimeoutForPages(0)).toBe(150_000);
    expect(extractionTimeoutForPages(Number.NaN)).toBe(150_000);
  });
});
