import { describe, expect, it } from 'vitest';
import { titleLooksLikeDocumentLine } from '../../worker/src/extraction/schemas';

/**
 * The title the reader is offered must not be a line of the paper.
 *
 * p2's .docx came back titled "(b) 240 days" on every run, and the extraction-side guard never saw
 * it: that title arrives from the small title call that runs after the questions are on screen, which
 * reads question stems. This test pins the rule the post-run path now applies.
 */
describe('a document line is not a quiz title', () => {
  it('rejects the option lines and bare values that come out of question stems', () => {
    expect(titleLooksLikeDocumentLine('(b) 240 days')).toBe(true);
    expect(titleLooksLikeDocumentLine('B) Chloroplast')).toBe(true);
    expect(titleLooksLikeDocumentLine('أ) 8 kg')).toBe(true);
    expect(titleLooksLikeDocumentLine('3. Mitochondria')).toBe(true);
    expect(titleLooksLikeDocumentLine('240 days')).toBe(true);
    expect(titleLooksLikeDocumentLine('38.5 C')).toBe(true);
  });

  it('keeps a real title', () => {
    expect(titleLooksLikeDocumentLine('Animal Physiology Midterm')).toBe(false);
    expect(titleLooksLikeDocumentLine('مراجعة الفصل الثالث في الفسيولوجيا')).toBe(false);
    expect(titleLooksLikeDocumentLine('Economics 101 - Costs and Production')).toBe(false);
  });
});
