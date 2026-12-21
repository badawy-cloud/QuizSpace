import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');
// The save mapping moved to a lib so the provenance test can walk it end to end.
const saveMapping = readFileSync(resolve(process.cwd(), 'src/lib/sanitizeQuestionsForSave.ts'), 'utf8');

/**
 * The real sequence this pins: a teacher types a question word by word. The input used to
 * render `cleanQuizText(question.text)`, which trims the value on every keystroke, so the
 * space typed between two words was dropped and "ما هو أكبر محيط" arrived as
 * "ماهوأكبرمحيط". The field has to show the raw draft; normalization belongs at preview and
 * at publish, where the whole string is normalized once.
 */
describe('the manual question editor shows the raw draft while typing', () => {
  it('binds the question text input to the stored draft, not to the normalized value', () => {
    expect(source).toContain("value={question.text ?? ''}");
    expect(source).not.toContain('value={cleanQuizText(question.text)}');
  });

  it('binds each option input to the stored draft too', () => {
    expect(source).toContain("value={option ?? ''}");
    expect(source).not.toContain('value={cleanQuizText(option)}');
  });

  it('still normalizes the whole question when it is published', () => {
    expect(saveMapping).toContain('text: cleanQuizText(q.text)');
  });
});
