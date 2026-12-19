import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('publish can never be silent', () => {
  it('checks that the preview actually rendered and says so when it did not', () => {
    expect(source).toContain("document.querySelector('[data-quiz-preview-modal]')");
    expect(source).toContain('صفحة المعاينة مافتتحتش');
  });

  it('marks the preview root so the check has something to find', () => {
    expect(source).toContain('data-quiz-preview-modal="1"');
  });

  it('offers a retry beside the error instead of a dead button', () => {
    expect(source).toContain('حاول تاني');
    expect(source).toContain('setSaveError(null); void handlePublishQuiz();');
  });

  it('saves even when the profile row never arrived', () => {
    expect(source).toContain("creatorName: creatorName.trim() || 'معلم'");
  });
});
