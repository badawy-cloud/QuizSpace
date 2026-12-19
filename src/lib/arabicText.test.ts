import { describe, expect, it } from 'vitest';
import { normalizeArabicText } from './arabicText';

/**
 * normalizeArabicText runs on every quiz question, option and explanation read from the
 * database (mapQuizRow), so anything it rewrites is what every student reads on the site.
 */
describe('normalizeArabicText keeps real Arabic words intact', () => {
  it('keeps alef maqsura, so على does not become علي', () => {
    expect(normalizeArabicText('قادرة على الحياة')).toBe('قادرة على الحياة');
    expect(normalizeArabicText('على سطح الأرض')).toBe('على سطح الأرض');
  });

  it('keeps alef maqsura inside the words that end a sentence', () => {
    expect(normalizeArabicText('أخرى')).toBe('أخرى');
    expect(normalizeArabicText('معنى')).toBe('معنى');
    expect(normalizeArabicText('حتى')).toBe('حتى');
    expect(normalizeArabicText('إلى')).toBe('إلى');
  });

  it('still folds the Persian/Urdu letters onto their Arabic ones', () => {
    expect(normalizeArabicText('یک')).toBe('يك');
    expect(normalizeArabicText('كتاب')).toBe('كتاب');
  });
});

describe('normalizeArabicText leaves the spacing a writer typed', () => {
  it('keeps the spaces between words', () => {
    expect(normalizeArabicText('ما هو أكبر محيط')).toBe('ما هو أكبر محيط');
  });

  it('collapses runs of whitespace and trims the ends', () => {
    expect(normalizeArabicText('  ما   هو \n أكبر  ')).toBe('ما هو أكبر');
  });
});
