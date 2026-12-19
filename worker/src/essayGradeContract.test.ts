import { describe, expect, it } from 'vitest';
import fs from 'node:fs';

/**
 * The reference answer must never come from the request. This reads the route itself, because the
 * hole was a single argument and a signature alone does not stop it coming back.
 */
describe('the essay grading route', () => {
  const source = fs.readFileSync(new URL('./routes/aiRoutes.ts', import.meta.url), 'utf8');

  it('reads the model answer from the server key table', () => {
    expect(source).toContain('resolveEssayModelAnswer(env, body.quizId, body.question)');
  });

  it('never passes the request body model answer to the grader', () => {
    expect(source).not.toMatch(/gradeEssayWithFallback\([^)]*body\.modelAnswer/s);
  });
});
