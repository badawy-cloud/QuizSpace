// The resume prompt asked the creator to continue or clear an extracted draft without showing
// any of it. This pins the preview: a toggle inside the prompt that lists the draft's questions.
import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');
const promptAt = source.indexOf('هل تريد استكمال هذا الاختبار؟');
const prompt = source.slice(promptAt, promptAt + 4000);

describe('extracted draft resume prompt', () => {
  it('offers a way to read the draft before deciding', () => {
    expect(prompt).toContain('setShowExtractedDraftPreview');
    expect(prompt).toContain('اعرض الأسئلة قبل أن تقرر');
  });

  it('lists the draft questions themselves, not just a count', () => {
    expect(prompt).toContain('pendingExtractedDraft.questions.map(');
    expect(prompt).toContain('question.text');
  });

  it('keeps both original choices', () => {
    expect(prompt).toContain('handleResumeExtractedDraft');
    expect(prompt).toContain('handleDiscardExtractedDraft');
  });
});
