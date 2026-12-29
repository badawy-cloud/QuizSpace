import { describe, expect, it } from 'vitest';
import { textLayerItems, COSMO_OCR_MAX_PAGES, ocrBatches, OCR_BATCH_MAX_B64_CHARS } from './cosmoOcr';

describe('per-page Cosmo OCR preparation', () => {
  it('keeps a real Arabic text layer as extracted text', () => {
    expect(textLayerItems([
      { str: 'هذه صفحة نصية قابلة للنسخ', transform: [12, 0, 0, 12, 10, 700], width: 160 },
    ])).toContain('هذه صفحة نصية قابلة للنسخ');
  });

  it('returns empty for a page with no text layer, signalling that it needs a rendered image', () => {
    expect(textLayerItems([])).toBe('');
  });

  it('caps one document at 50 pages, or $0.035 worst case at the stated image-page rate', () => {
    expect(COSMO_OCR_MAX_PAGES).toBe(50);
  });

  it('byte-budgets OCR batches so a 0.66 MB lecture PDF cannot hit the body limit', () => {
    // Regression 2026-12-29: five rendered pages of a small PDF passed the worker's old 2 MB
    // default and generation died with "Request body is too large" before reading a page.
    const page = { data: 'x'.repeat(900_000) };
    const batches = ocrBatches(Array.from({ length: 12 }, () => page));
    for (const batch of batches) {
      expect(batch.length).toBeLessThanOrEqual(5);
      expect(batch.reduce((sum, image) => sum + image.data.length, 0)).toBeLessThanOrEqual(OCR_BATCH_MAX_B64_CHARS);
    }
    expect(batches.flat()).toHaveLength(12);
  });

  it('keeps one dense page in its own batch instead of dropping it', () => {
    const dense = { data: 'x'.repeat(OCR_BATCH_MAX_B64_CHARS + 1) };
    expect(ocrBatches([dense, { data: 'y' }])).toEqual([[dense], [{ data: 'y' }]]);
  });
});
