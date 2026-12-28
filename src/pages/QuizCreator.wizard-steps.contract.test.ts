import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');
const header = readFileSync(resolve(process.cwd(), 'src/components/FileProcessPageHeader.tsx'), 'utf8');
const methods = readFileSync(resolve(process.cwd(), 'src/lib/createMethod.ts'), 'utf8');

describe('QuizCreator separate page per creation source contract', () => {
  it('the chooser at /create only lists the methods, each card its own route', () => {
    expect(source).toContain('data-testid="create-chooser"');
    expect(source).toContain('{CREATE_METHODS.map((method) => {');
    expect(source).toContain('data-create-method={method.slug}');
    expect(source).toContain('onClick={() => navigateCreate(method.slug)}');
    // No wizard steps, source tabs or mode switches remain on the chooser.
    expect(source).not.toContain('data-guide="create-steps"');
    expect(source).not.toContain("setActiveMode('paste'); setWizardStep(2);");
    expect(source).not.toContain("setActiveMode('ai'); setWizardStep(2);");
    for (const slug of ['extract-file', 'generate-file', 'extract-image', 'generate-image', 'text', 'topic', 'manual', 'import']) {
      expect(methods).toContain(`slug: '${slug}'`);
    }
  });

  it('the route drives the page: one method, fixed door, draft preserved', () => {
    expect(source).toContain('const routeMethod = quizToEdit ? null : resolveCreateMethod(searchParams, window.location);');
    expect(source).toContain('if (routeMethod.extractionMode) setExtractionMode(routeMethod.extractionMode);');
    expect(source).toContain("data-testid={`create-method-page-${routeMethod.slug}`}");
    expect(source).toContain('onClick={backToChooser}');
    expect(source).toContain('الرجوع مش بيمسح المسودة');
    // Back/cancel only navigate; they never clear file, name or questions.
    const closeAt = source.indexOf('const closeFilePage');
    const closeBody = source.slice(closeAt, closeAt + 220);
    expect(closeBody).toContain('navigateCreate(null)');
    expect(closeBody).not.toContain('setUploadedFile(null)');
    expect(closeBody).not.toContain("setTitle('')");
    expect(closeBody).not.toContain('setQuestions(');
  });

  it('no extraction UI on a generation page and no generation UI on an extraction page', () => {
    // The file page head has no mode switch at all.
    expect(header).not.toContain('radiogroup');
    expect(header).not.toContain('onModeChange');
    expect(header).toContain('الصفحة دي للتوليد بس: مفيهاش استخراج');
    expect(header).toContain('الصفحة دي للاستخراج بس: مفيهاش توليد');
    // The start button runs only the route-fixed door.
    expect(source).toContain('handleProcessDocument(extractionMode);');
    expect(source).toContain("fileStartLabel(extractionMode, isAr, sourceKind === 'image' ? 'image' : 'file')");
  });

  it('file and image pages each take only their own source, honestly', () => {
    expect(source).toContain("accept={sourceKind === 'image' ? 'image/*'");
    expect(source).toContain("if (sourceKind === 'image' && !isImage) {");
    expect(source).toContain("if (sourceKind === 'file' && isImage) {");
    expect(source).toContain('الصفحة دي للصور بس');
    expect(source).toContain('الصفحة دي للملفات بس');
    // Google Drive attaches documents, so it lives on the file pages only.
    expect(source).toContain("{gdriveAccount && sourceKind === 'file' && !uploadedFile ? (");
  });

  it('name box with the AI-name lock sits before the source panel on each method page', () => {
    const nameAt = source.indexOf('data-guide="create-step-2"');
    const editorAt = source.indexOf("{(wizardStep >= 2 || quizToEdit) && activeMode === 'manual' && routeMethodSlug !== 'import' && (");
    expect(nameAt).toBeGreaterThan(0);
    expect(editorAt).toBeGreaterThan(nameAt);
    expect(source).toContain('className="order-2 space-y-4');
    expect(source).toContain('ولّد الاسم بالذكاء الاصطناعي');
    expect(source).toContain('disabled={aiNameLocked}');
    // Start buttons hold until the name is filled or AI naming is locked on.
    expect(source).toContain('disabled={isGeneratingAi || isGenerating || (!aiNameLocked && !title.trim())}');
    expect(source).toContain('(!aiNameLocked && !title.trim()) || (!pastedText.trim()');
    expect(source).toContain('disabled={isProcessingOcr || isGenerating || (!aiNameLocked && !title.trim())}');
  });

  it('a typed name wins and the AI name fills only a locked field, after the run', () => {
    expect(source).toContain('const manualTitle = !aiNameLockedRef.current ? title.trim() :');
    expect(source).toContain('setTitle(manualTitle || result.title);');
    expect(source).toContain('if (aiNameLockedRef.current) setAiNameLocked(false);');
    expect(source).toContain('fillGenericTitleAfterRun(title, imported);');
  });

  it('text and topic start on their own page, with no next-step in between', () => {
    expect(source).not.toContain('{wizardStep >= 3 && (');
    expect(source).toContain('handleGenerateAiQuiz();');
    expect(source).toContain('handleGenerateFromPastedText();');
    expect(source).toContain('كمّل في نفس الصفحة تحت');
  });

  it('import is its own page and lands the questions in the manual editor', () => {
    expect(source).toContain("routeMethodSlug === 'import' && wizardStep === 2");
    expect(source).toContain('variant="page"');
    expect(source).toContain("navigateCreate('manual');");
  });

  it('lands on the questions review when a run fills the editor', () => {
    expect(source).toContain("setActiveMode('manual');\n    setWizardStep(3);");
  });

  it('hides every source panel until its page is chosen', () => {
    for (const mode of ['ai', 'paste', 'ocr']) {
      expect(source).toContain(`{wizardStep >= 2 && activeMode === '${mode}' && !quizToEdit && (`);
    }
  });

  it('animation respects reduced motion', () => {
    expect(source).toContain('motion-safe:animate-fade-in');
    expect(source).toContain('motion-reduce:hidden');
    expect(header).toContain('motion-safe:animate-pulse');
  });

  it('AI-name lock sits in the head of every non-file page too (text/topic/manual/import)', () => {
    expect(source).toContain('data-testid="create-ai-name"');
    expect(source).toContain('!routeMethod.isFilePage');
    // Step-2 name panel no longer duplicates it on non-file pages.
    expect(source).toContain("(!routeMethod || routeMethod.isFilePage)");
    // Manual page: locked name is generated from the written questions.
    expect(source).toContain("routeMethodSlug !== 'manual'");
    expect(source).toContain("fillGenericTitleAfterRun('', questions)");
  });
});
