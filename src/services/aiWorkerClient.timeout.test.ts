import { describe, expect, it } from 'vitest';
import { EXTRACTION_TIMEOUT_FLOOR_MS, EXTRACTION_TIMEOUT_MAX_MS, EXTRACTION_TIMEOUT_PER_PAGE_MS, extractionTimeoutForPages } from './aiWorkerClient';

describe('extractionTimeoutForPages', () => {
  it('gives a few pages their own budget', () => {
    expect(extractionTimeoutForPages(2)).toBe(2 * EXTRACTION_TIMEOUT_PER_PAGE_MS);
  });

  it('caps a long scan at the ceiling rather than scaling forever', () => {
    // 11 pages at three minutes each is 33 minutes, so the ceiling is what a long scan actually gets.
    expect(extractionTimeoutForPages(11)).toBe(EXTRACTION_TIMEOUT_MAX_MS);
  });

  it('gives a single page a page-sized budget with room for a retry, not the old flat cliff', () => {
    // A one-page request used to inherit a flat 150 s. A page is about ten seconds of model time and
    // a retry or a slow provider can take far longer, so the floor is its own, larger budget.
    expect(extractionTimeoutForPages(1)).toBe(EXTRACTION_TIMEOUT_FLOOR_MS);
    expect(extractionTimeoutForPages(1)).toBeGreaterThan(150_000);
  });

  it('stops at the ceiling instead of waiting forever', () => {
    expect(extractionTimeoutForPages(400)).toBe(EXTRACTION_TIMEOUT_MAX_MS);
  });

  it('treats a missing or nonsense page count as one page', () => {
    expect(extractionTimeoutForPages(0)).toBe(EXTRACTION_TIMEOUT_FLOOR_MS);
    expect(extractionTimeoutForPages(Number.NaN)).toBe(EXTRACTION_TIMEOUT_FLOOR_MS);
  });
});
