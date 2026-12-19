import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('manual editor answer controls', () => {
  it('writes the picked option straight into the row the editor saves', () => {
    expect(source).toContain('onClick={() => handleQuestionChange(qIdx, { correctIndex: optIdx })}');
    expect(source).toContain('onClick={() => handleQuestionChange(qIdx, { correctIndex: tfOpt.val })}');
  });

  it('never writes a placeholder sentence into the model answer', () => {
    expect(source).not.toContain("اكتب الإجابة النموذجية الموصى بها هنا للتقييم الذاتي");
    expect(source).toContain("correctAnswer: ''");
  });

  it('does not force a correct option on a type that has none', () => {
    expect(source).toContain("correctIndex: newType === 'mcq' ? 0 : -1");
  });

  it('keeps the ordinary draft autosave wired to the questions array', () => {
    expect(source).toContain('questions, draftOwnerId, quizToEdit, postExtractionSolvePending]);');
  });
});
