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
