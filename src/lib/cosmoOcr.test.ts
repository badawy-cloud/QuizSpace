import { describe, expect, it } from 'vitest';
import { textLayerItems, COSMO_OCR_MAX_PAGES } from './cosmoOcr';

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
});
