import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');

describe('QuizCreator wizard contract', () => {
  it('offers the three sources he named on step one', () => {
    expect(source).toContain('data-guide="create-steps"');
    expect(source).toContain("title: 'ملف'");
    expect(source).toContain("title: 'صورة'");
    expect(source).toContain("title: 'يدوي'");
  });

  it('keeps the upload step before the questions step', () => {
    const step2At = source.indexOf('data-guide="create-step-2"');
    const editorAt = source.indexOf("{(wizardStep >= 2 || quizToEdit) && activeMode === 'manual' && (");
    expect(step2At).toBeGreaterThan(0);
    expect(editorAt).toBeGreaterThan(step2At);
  });

  it('puts the name and description on the upload step, not with the questions', () => {
    const step2At = source.indexOf('data-guide="create-step-2"');
    const nameAt = source.indexOf('اسم الاختبار', step2At);
    const nextAt = source.indexOf('التالي', step2At);
    expect(nameAt).toBeGreaterThan(step2At);
    expect(nextAt).toBeGreaterThan(nameAt);
  });

  it('holds the next button until the name is filled or AI naming is locked on', () => {
    expect(source).toContain("disabled={activeMode !== 'manual' && !aiNameLocked && !title.trim()}");
    expect(source).toContain('ولّد الاسم بالذكاء الاصطناعي');
    expect(source).toContain('disabled={aiNameLocked}');
  });

  it('lands on the questions step when a run fills the editor', () => {
    expect(source).toContain("setActiveMode('manual');\n    setWizardStep(3);");
  });

  it('starts topic/paste runs from the questions step, and file runs from the file page', () => {
    const gates = source.split('{wizardStep >= 3 && (').length - 1;
    expect(gates).toBe(2);
    // The file operation has its own page: its single start button runs the
    // chosen door directly, with no squeezed next-step in between.
    expect(source).toContain('openFilePage(card.id as');
    expect(source).toContain('handleProcessDocument(extractionMode);');
    expect(source).toContain('fileStartLabel(extractionMode, isAr)');
  });

  it('keeps paste and topic generation reachable from step one, on the same path', () => {
    expect(source).toContain("setActiveMode('paste'); setWizardStep(2);");
    expect(source).toContain("setActiveMode('ai'); setWizardStep(2);");
    expect(source).toContain('لصق نص');
    expect(source).toContain('توليد من موضوع');
  });

  it('hides the source panels until a source is chosen', () => {
    for (const mode of ['ai', 'paste', 'ocr']) {
      expect(source).toContain(`{wizardStep >= 2 && activeMode === '${mode}' && !quizToEdit && (`);
    }
  });
});
