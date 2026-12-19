import { describe, expect, it } from 'vitest';
import { extractionCountSuffix } from './extraction/lifecycle';

/**
 * A real import: the uploaded question bank held 94 numbered questions, two of them word for word
 * identical. The extractor kept one copy, stored 93, and told the user only "93 questions ready".
 * The user then found a missing question and went hunting a parse bug that did not exist. The
 * summary has to account for every question the source held.
 */
describe('extraction summary accounts for every question in the source', () => {
  it('names the duplicate it collapsed instead of silently reporting the smaller count', () => {
    const suffix = extractionCountSuffix({
      questions: new Array(93).fill({ text: 'q' }),
      sourceQuestionCount: 94,
      duplicateQuestions: ['The abdomen of a Cat must be rounded and distended'],
    });
    expect(suffix).toContain('94');
    expect(suffix).toContain('93');
    expect(suffix).toContain('مكرر');
    expect(suffix).toContain('Cat');
  });

  it('says how many were left out when the source held more than the result', () => {
    const suffix = extractionCountSuffix({ questions: new Array(93).fill({ text: 'q' }), sourceQuestionCount: 95 });
    expect(suffix).toContain('95');
    expect(suffix).toContain('2');
  });

  it('says nothing extra when every question was kept', () => {
    expect(extractionCountSuffix({ questions: new Array(94).fill({ text: 'q' }), sourceQuestionCount: 94 })).toBe('');
  });
});
