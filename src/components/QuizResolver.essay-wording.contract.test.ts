import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/components/QuizResolver.tsx'), 'utf8');

describe('QuizResolver essay wording contract', () => {
  it('treats an essay with no model answer as needing a person, not as wrong', () => {
    expect(source).toContain('const essayNeedsPerson = (question: Question): boolean =>');
    expect(source).toContain("question.type === 'essay' && !(question.correctAnswer || '').trim();");
  });

  it('says so before it would say the answer is wrong', () => {
    const needsPersonAt = source.indexOf('essayNeedsPerson(currentQuestion)');
    const wrongAt = source.indexOf("(isAr ? 'الإجابة خاطئة' : 'Incorrect answer')");
    expect(needsPersonAt).toBeGreaterThan(0);
    expect(wrongAt).toBeGreaterThan(needsPersonAt);
  });
});
