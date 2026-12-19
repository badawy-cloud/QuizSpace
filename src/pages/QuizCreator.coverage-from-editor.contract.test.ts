import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('coverage published from the editor', () => {
  it('publishes the editor own question count whenever it changes', () => {
    expect(source).toContain('const next = { ...generationCoverage, questionsReturned: questions.length };');
    expect(source).toContain('publishGenerationCoverage(next);');
    expect(source).toContain('}, [generationCoverage, questions.length]);');
  });

  it('cannot loop on its own echo', () => {
    expect(source).toContain('if (last && last === generationCoverage && last.questionsReturned === questions.length) return;');
  });

  it('prints one number in the banner, not two', () => {
    const start = source.indexOf('role="status"');
    const banner = source.slice(start, start + 4000);
    expect(banner).toContain('generationCoverage.questionsReturned');
    expect(banner).not.toContain('${questions.length}');
  });

  it('makes the install line read the same published number', () => {
    expect(source).toContain('تم تثبيت إجابات {generationCoverage?.questionsReturned ?? verifiedQuestionsCount} سؤالًا داخل المحرر.');
  });

  it('keeps the parts read from the run', () => {
    const start = source.indexOf('role="status"');
    const banner = source.slice(start, start + 4000);
    expect(banner).toContain('generationCoverage.sectionsProcessed');
    expect(banner).toContain('generationCoverage.sectionCount');
  });
});
