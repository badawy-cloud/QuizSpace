import { beforeEach, describe, expect, it, vi } from 'vitest';

const getDocument = vi.hoisted(() => vi.fn());
const extractText = vi.hoisted(() => vi.fn());

// The worker runtime is the case that matters: when pdf.js cannot start, getDocument throws and the
// reader used to fall through to plain unpdf text with no readability guard, so a scrambled layer
// reached the model as if it were the paper. These tests pin the guard on that second reader.
vi.mock('unpdf/pdfjs', async importOriginal => ({
  ...(await importOriginal<Record<string, unknown>>()),
  getDocument,
}));
vi.mock('unpdf', async importOriginal => ({
  ...(await importOriginal<Record<string, unknown>>()),
  extractText,
}));

import { extractPdfTextContent } from './documentExtraction';

const READABLE = 'صدر الإعلان العالمي لحقوق الإنسان في عام';
// A layer read through a font with no usable glyph map: the Arabic words that did map, sitting in
// Greek and symbol noise.
const SCRAMBLED = `${READABLE} ${'×Υˆ'.repeat(20)}`;

describe('PDF text reader when pdf.js cannot start', () => {
  beforeEach(() => {
    getDocument.mockReset();
    extractText.mockReset();
    getDocument.mockImplementation(() => {
      throw new Error('pdf.js is unavailable in this runtime');
    });
    vi.spyOn(console, 'warn').mockImplementation(() => {});
  });

  it('rejects a scrambled fallback layer and says which reader produced it', async () => {
    extractText.mockResolvedValue({ text: SCRAMBLED });

    const text = await extractPdfTextContent(new Uint8Array([1, 2, 3]));

    expect(text).toBe('');
    expect(console.warn).toHaveBeenCalledTimes(1);
    const warning = String(vi.mocked(console.warn).mock.calls[0][0]);
    expect(warning).toContain('not readable Arabic');
    expect(warning).toContain('pdf-text-fallback');
    expect(warning).toContain(`${SCRAMBLED.length} characters`);
  });

  it('keeps a readable fallback layer', async () => {
    extractText.mockResolvedValue({ text: READABLE });

    const text = await extractPdfTextContent(new Uint8Array([1, 2, 3]));

    expect(text).toContain('الإعلان العالمي');
    expect(console.warn).not.toHaveBeenCalled();
  });
});
