import { describe, expect, it } from 'vitest';
import { pdfItemsToText, looksReadable } from './pdfTextLines';

// Visual-order glyph items as pdf.js returns them for an Arabic PDF: left to right, one glyph each.
const glyph = (str: string, x: number, y = 700) => ({ str, transform: [12, 0, 0, 12, x, y], width: 8 });

describe('pdfItemsToText', () => {
  it('rebuilds Arabic words from detached glyphs in visual order', () => {
    // "قلب" drawn left to right: ب (final), ل (medial), ق (initial)
    const items = [glyph('\uFE90', 10), glyph('\uFEE0', 20), glyph('\uFED8', 30)];
    expect(pdfItemsToText(items)).toBe('قلب');
  });

  it('orders overlapping glyphs by their right edge', () => {
    const items = [{ str: 'ا', transform: [12, 0, 0, 12, 70, 700], width: 2 }, { str: 'ر', transform: [12, 0, 0, 12, 70, 700], width: 8 }];
    expect(pdfItemsToText(items)).toBe('را');
  });

  it('keeps lines top to bottom and swaps the broken lam-alef order', () => {
    const items = [glyph('ل', 10, 600), glyph('إ', 20, 600), glyph('ا', 30, 600), glyph('م', 10, 700)];
    expect(pdfItemsToText(items)).toBe('م\nالإ');
  });
});

describe('looksReadable', () => {
  it('rejects detached single letters and accepts words', () => {
    expect(looksReadable('ن ا س ن ا ل ج ه ا ز ا ل د و ر ي')).toBe(false);
    expect(looksReadable('يتكون الجهاز الدوري من القلب والأوعية الدموية والدم')).toBe(true);
  });
});
