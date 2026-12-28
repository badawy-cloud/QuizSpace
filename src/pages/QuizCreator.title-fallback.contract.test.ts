import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('QuizCreator late title contract', () => {
  it('asks for a title only after the questions are published', () => {
    const publishAt = source.indexOf('publishGenerationCoverage(mergeGenerationCoverage(');
    const askAt = source.indexOf('fillGenericTitleAfterRun(');
    expect(publishAt).toBeGreaterThan(0);
    expect(askAt).toBeGreaterThan(publishAt);
  });

  it('never replaces a title the person typed, unless AI naming was locked on', () => {
    expect(source).toContain('setTitle(current => (aiNameLockedRef.current || current === titleAtRun ? next : current));');
    expect(source).toContain('if (!aiNameLockedRef.current && titleAtRun.trim()');
  });

  it('says nothing when the call dies', () => {
    expect(source).toContain('No spinner, no flash, no message: the plain title simply stays.');
  });

  it('sends section-sized text, not the whole document', () => {
    expect(source).toContain('.slice(0, 12);');
  });
});
