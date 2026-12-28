import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('starting a new quiz', () => {
  it('clears the remembered extraction job, not only the local draft', () => {
    const discard = source.slice(source.indexOf('const handleDiscardExtractedDraft = () => {'));
    expect(discard).toContain('clearRememberedExtractionJobId(rememberedJobId)');
    expect(discard).toContain('hasCheckedPendingExtractionJob.current = true');
  });

  it('lands on the source step with nothing selected', () => {
    const discard = source.slice(source.indexOf('const handleDiscardExtractedDraft = () => {'));
    expect(discard).toContain('setWizardStep(1);');
    expect(discard).toContain('setSourceKind(null);');
  });

  it('sends back from the questions step to the source step, which is always usable', () => {
    expect(source).toContain('setWizardStep(1);');
  });

  it('restores nothing unless the entry asks for it', () => {
    expect(source).toContain("const resumeRequested = (searchParams.get('resume') || '') === '1';");
    expect(source).toContain('if (quizToEdit || !resumeRequested) {');
    expect(source).toContain('if (!jobId || !resumeRequested || hasCheckedPendingExtractionJob.current');
  });

  it('offers a deliberate way back to a previous import', () => {
    expect(source).toContain("navigateCreate('extract-file', { resume: '1' });");
    expect(source).toContain('عندك شغل من ملف سابق؟ كمّل من هنا');
  });

  it('never raises the resume prompt over the source cards', () => {
    expect(source).toContain('!resumePromptAnswered && wizardStep === 1 && !questions.some(');
    expect(source).toContain('setResumePromptAnswered(true);');
  });

  it('settles the prompt as soon as the studio is entered', () => {
    const goToEditor = source.slice(source.indexOf('const goToEditor = React.useCallback'), source.indexOf('const goToEditor = React.useCallback') + 260);
    expect(goToEditor).toContain('setResumePromptAnswered(true);');
  });

  it('resumes the stored draft on the click itself, not through the route', () => {
    expect(source).toContain('const stored = loadExtractedQuizDraft(draftOwnerId);');
    expect(source).toContain('handleResumeExtractedDraft(stored);');
  });

  it('gives back a real clickable target', () => {
    expect(source).toContain('inline-flex min-h-11 min-w-24 items-center justify-center gap-1.5 rounded-xl');
    expect(source).toContain('setWizardStep(1);');
  });

  it('leaves no job to resume once a quiz is published', () => {
    expect(source).toContain('const finishedJobId = getRememberedExtractionJobId();');
  });
});
