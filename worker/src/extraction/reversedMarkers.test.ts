import { describe, expect, it } from 'vitest';
import { repairReversedOptionMarkers } from './questionPaperAnalyser';

/**
 * A right-to-left run inside a left-to-right line comes out of the text layer with its marker after the
 * text: "FSH )أ" is "أ) FSH", and the mark can sit inside the marker too (") *أ مرة واحدة"). The parser
 * then sees no option at all - p4's two Arabic rows lost their first two options that way, and one lost
 * the star that is the paper's own answer.
 */
describe('a bidi-reversed option marker is repaired', () => {
  it('puts the marker back in front of its text', () => {
    expect(repairReversedOptionMarkers('FSH )أ LH ) ب * ج) البروجسترون')).toBe('أ) FSH ب) LH * ج) البروجسترون');
  });

  it('keeps the mark that sat inside the marker', () => {
    expect(repairReversedOptionMarkers(') *أ مرة واحدة')).toBe('أ) مرة واحدة *');
  });

  it('leaves ordinary option text alone', () => {
    expect(repairReversedOptionMarkers('أ) FSH ب) LH')).toBe('أ) FSH ب) LH');
  });
});

describe('a reversed marker after multi-word option text', () => {
  it('keeps the whole option text and its tick', () => {
    expect(repairReversedOptionMarkers('18 يوم )أ')).toBe('أ) 18 يوم');
    expect(repairReversedOptionMarkers('21 يوم )ب ✓')).toBe('ب) 21 يوم *');
    expect(repairReversedOptionMarkers('30 مادة (د ✓')).toBe('د) 30 مادة *');
    expect(repairReversedOptionMarkers('1948 (أ) ✓')).toBe('أ) 1948 *');
  });
});

describe('badge chips printed after their text', () => {
  it('puts the chip label in front', () => {
    expect(repairReversedOptionMarkers('1945 ب)')).toBe('ب) 1945');
    expect(repairReversedOptionMarkers('الجيل الثاني ج) ✓')).toBe('ج) الجيل الثاني *');
  });
});
