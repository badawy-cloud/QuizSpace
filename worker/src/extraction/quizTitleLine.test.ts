import { describe, expect, it } from 'vitest';
import { chooseQuizTitle, titleLooksLikeDocumentLine } from './schemas';

/**
 * p2's .docx came back titled "(b) 240 days" on three separate runs: the model offered an option line
 * as the quiz title, and because that line is genuinely in the document, the "supported by the source"
 * check let it through. A draft titled with an option line looks broken in the quiz list.
 */
describe('a title that is really a line of the paper', () => {
  const source = `Quiz 2 - Reproductive Physiology
Q1. The average gestation length in cattle is:
(a) 183 days     (b) 240 days     (c) 283 days     (d) 340 days`;

  it('rejects an option line offered as the title', () => {
    expect(titleLooksLikeDocumentLine('(b) 240 days')).toBe(true);
    expect(chooseQuizTitle('(b) 240 days', 'p2_eng_Q_inline.docx', source)).not.toBe('(b) 240 days');
  });

  it('rejects a bare value and a numbered fragment', () => {
    expect(titleLooksLikeDocumentLine('240 days')).toBe(true);
    expect(titleLooksLikeDocumentLine('12%')).toBe(true);
    expect(titleLooksLikeDocumentLine('3. The normal rectal temperature')).toBe(true);
  });

  it('keeps a real title from the paper', () => {
    expect(titleLooksLikeDocumentLine('Quiz 2 - Reproductive Physiology')).toBe(false);
    expect(chooseQuizTitle('Quiz 2 - Reproductive Physiology', 'p2_eng_Q_inline.docx', source)).toBe('Quiz 2 - Reproductive Physiology');
  });

  it('keeps the Arabic form of a real title', () => {
    expect(titleLooksLikeDocumentLine('امتحان الإنتاج الحيواني')).toBe(false);
  });
});
