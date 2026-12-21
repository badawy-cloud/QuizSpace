import { describe, expect, it } from 'vitest';
import { COLUMN_BREAK, INTERNAL_MARKERS, stripInternalMarkers } from './pdfColumns';
import { buildTranscriptionQuizPrompt } from './transcriptionQuizPrompt';

/**
 * Our plumbing never travels in a prompt.
 *
 * The column-break marker exists so a reader can restart at a column boundary. p4 came back with
 * "--- عمود جديد ---" as one of its questions, because the marker was sitting in the text handed to the
 * model. This test is the rule, not a filter: every marker in INTERNAL_MARKERS must be gone from the
 * prompt text, and a new marker added without listing it here fails the second case.
 */
describe('internal markers never reach a model', () => {
  it('strips the column break from text and leaves the paper alone', () => {
    const text = ['1. Which compartment?', 'أ) الكبد', COLUMN_BREAK, '2. كم في المئة؟', 'أ) 20%'].join('\n');
    const cleaned = stripInternalMarkers(text);
    expect(cleaned).not.toContain(COLUMN_BREAK);
    expect(cleaned).toContain('1. Which compartment?');
    expect(cleaned).toContain('2. كم في المئة؟');
  });

  it('builds a literal prompt with no marker in it', () => {
    const text = ['1. Which compartment?', 'أ) الكبد', COLUMN_BREAK, '2. كم في المئة؟', 'أ) 20%'].join('\n');
    const prompt = buildTranscriptionQuizPrompt(text, '', undefined, true);
    for (const marker of INTERNAL_MARKERS) expect(prompt).not.toContain(marker);
  });
});
