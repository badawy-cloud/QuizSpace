import { describe, expect, it } from 'vitest';
import { repairReversedOptionMarkers, analyseQuestionPaper } from './questionPaperAnalyser';

/**
 * A right-to-left run inside a left-to-right line comes out of the text layer with its marker after the
 * text: "FSH )أ" is "أ) FSH". The parser then sees no option at all, so p4's two Arabic rows lost their
 * first two options and the star that marks one of them landed next to a different option.
 */
describe('a bidi-reversed option marker is repaired', () => {
  it('rewrites the marker back in front of its text', () => {
    expect(repairReversedOptionMarkers('FSH )أ LH ) ب * ج) البروجسترون')).toBe('أ) FSH ب) LH * ج) البروجسترون');
  });

  it('leaves ordinary text alone', () => {
    expect(repairReversedOptionMarkers('أ) FSH ب) LH')).toBe('أ) FSH ب) LH');
  });

  it('keeps the marker of a reversed option visible to the reader', () => {
    // The row on its own is one line, so the paper's own line structure decides the rest; what this
    // asserts is that the reversed markers are gone before anything parses the line.
    const repaired = repairReversedOptionMarkers('10. أي هرمون يحفز عملية التبويض في الأبقار؟ FSH )أ LH ) ب * ج) البروجسترون د) الأوكسيتوسين');
    expect(repaired).toContain('أ) FSH');
    expect(repaired).toContain('ب) LH');
    // No option text is left sitting in front of its own marker.
    expect(repaired).not.toMatch(/\S+\s+\)\s*[أ-ي](?:\s|$)/u);
  });
});
