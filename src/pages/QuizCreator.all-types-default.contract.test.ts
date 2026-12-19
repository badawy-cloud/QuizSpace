import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('question types default', () => {
  it('starts with all three types, so the file decides what survives', () => {
    expect(source).toContain("React.useState<PreferredQuestionType[]>(['mcq', 'tf', 'essay'])");
  });

  it('says so when a narrowing removed rows the run returned', () => {
    expect(source).toContain('const removedByTypeNarrowing = Math.max(0, sourceQuestions.length - typeFiltered.length);');
    expect(source).toContain('لأن نوعه مش من الأنواع اللي اخترتها');
  });
});
