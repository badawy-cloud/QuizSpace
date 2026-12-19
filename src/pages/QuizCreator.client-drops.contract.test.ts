import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('client-side row drops', () => {
  it('counts what the client removed after the worker returned it', () => {
    expect(source).toContain('const removedOnClient = Math.max(0, sourceQuestions.length - draftQuestions.length);');
  });

  it('says the two numbers out loud instead of showing a quieter total', () => {
    expect(source).toContain('الملف رجّع ${sourceQuestions.length} سؤال، والمحرر أخد ${draftQuestions.length}');
  });

  it('clears the notice when nothing was dropped', () => {
    expect(source).toContain('setRowsDroppedNotice(null);');
  });
});
