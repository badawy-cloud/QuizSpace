import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');
const header = readFileSync(resolve(process.cwd(), 'src/components/FileProcessPageHeader.tsx'), 'utf8');

describe('QuizCreator dedicated file page contract', () => {
  it('opens a dedicated full view for file/image instead of squeezing into the create step', () => {
    expect(source).toContain('const [filePageOpen, setFilePageOpen]');
    expect(source).toContain("openFilePage(card.id as 'file' | 'image')");
    expect(source).toContain('<FileProcessPageHeader');
    // The create steps and studio header step aside while the file page is open.
    expect(source).toContain('{!quizToEdit && !filePageOpen && (');
    expect(source).toContain("{filePageOpen && !quizToEdit ? 'flex flex-col gap-6' : 'space-y-8'}");
    // Sections are ordered: page head, name, then upload/settings/start or review.
    expect(source).toContain("${filePageOpen ? 'order-2' : ''}");
    expect(source).toContain("${filePageOpen ? 'order-3' : ''}");
  });

  it('shows the file name at the top, the mode title, and the 3-hour deletion note', () => {
    expect(header).toContain('data-testid="file-process-page"');
    expect(header).toContain('اسم الملف');
    expect(header).toContain('بيتمسح نهائيًا بعد 3 ساعات بالكتير');
    expect(header).toContain('role="radiogroup"');
    expect(header).toContain('fileModeTitle(mode, isAr)');
  });

  it('back and cancel preserve the draft', () => {
    expect(source).toContain('const closeFilePage = React.useCallback(() => {');
    expect(source).toContain('onBack={closeFilePage}');
    expect(source).toContain('onCancel={closeFilePage}');
    expect(header).toContain('إلغاء — المسودة محفوظة');
    expect(header).toContain('رجوع للمصادر');
    // Closing never clears the file, the name, or the questions.
    const closeAt = source.indexOf('const closeFilePage');
    const closeBody = source.slice(closeAt, closeAt + 220);
    expect(closeBody).not.toContain('setUploadedFile(null)');
    expect(closeBody).not.toContain("setTitle('')");
    expect(closeBody).not.toContain('setQuestions(');
  });

  it('keeps upload, count/settings, organised start, progress and result/review on the page', () => {
    expect(source).toContain('ارفع الملف وظبّط الإعدادات');
    expect(source).toContain('id="file-question-count"');
    expect(source).toContain('إعدادات العملية وبدؤها');
    expect(source).toContain('fileProgressTitle(fileRunModeRef.current ?? extractionMode, isAr)');
    expect(source).toContain('مراحل معالجة الملف');
    expect(source).toContain('noteFileResult(draftQuestions.length)');
    expect(source).toContain('noteFileResult(solvedQuestions.length)');
    expect(header).toContain('fileResultSummary(result.mode, result.count, result.fileName, isAr)');
    expect(header).toContain('عملية ملف جديدة');
  });

  it('progress animation is reduced-motion safe', () => {
    expect(source).toContain('motion-safe:animate-blob');
    expect(source).toContain('motion-reduce:hidden');
    expect(source).toContain('motion-safe:animate-ping');
    expect(source).not.toContain('tracking-wide animate-pulse');
    expect(header).toContain('motion-safe:animate-pulse');
  });

  it('errors are mode-specific and the doors stay separate', () => {
    expect(source).toContain('fileProcessErrorMessage(activeExtractionMode, userFriendlyMessage, isAr)');
    expect(source).toContain('fileRunModeRef.current = activeExtractionMode;');
    // The paste-generation handoff is generation-only.
    expect(source).toContain("activeExtractionMode === 'generate' && extractedText");
    expect(header).toContain('وضعان مستقلان تمامًا');
  });

  it('the AI name lock fills the name and a manual name is never overwritten', () => {
    expect(source).toContain('const manualTitle = !aiNameLockedRef.current ? title.trim() :');
    expect(source).toContain('if (!aiNameLockedRef.current && titleAtRun.trim()');
    expect(source).toContain('if (aiNameLockedRef.current) setAiNameLocked(false);');
    expect(header).toContain('افتح حقل الاسم واكتبه بنفسك');
  });
});
