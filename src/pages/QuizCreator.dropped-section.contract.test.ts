import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('dropped section contract', () => {
  it('says a dropped part means missing questions, beside the number', () => {
    expect(source).toContain('generationCoverage.sectionsFailed > 0');
    expect(source).toContain('فأسئلته ناقصة من العدد ده');
  });

  it('says nothing when no part failed', () => {
    expect(source).toContain("                    : '';");
  });
});
