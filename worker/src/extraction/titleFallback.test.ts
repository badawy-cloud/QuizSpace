import { describe, expect, it, vi } from 'vitest';
import { buildTitlePrompt, chooseTitleWithModelFallback } from './titleFallback';

const arabicSections = [
  'تقاس الكتلة بالكيلوجرام، وتقاس السرعة بالمتر لكل ثانية.',
  'السرعة كمية متجهة، والحرارة تنتقل من الجسم الأسخن إلى الأبرد.',
  'درجة الحرارة تقاس بالكلفن في النظام الدولي.',
];

describe('chooseTitleWithModelFallback', () => {
  it('uses the derived subject and never calls the model when the document names itself', async () => {
    const callModel = vi.fn(async () => 'عنوان من الموديل');
    const named = ['الكتلة والسرعة', 'تقاس الكتلة بالكيلوجرام، وتقاس السرعة بالمتر لكل ثانية.', 'الكتلة لا تتغير، والسرعة كمية متجهة.'];
    const result = await chooseTitleWithModelFallback({
      sourceFileName: 'lesson.pdf',
      sourceText: named.join('\n'),
      sectionSummaries: arabicSections,
      callModel,
    });
    expect(result.fromModel).toBe(false);
    expect(callModel).not.toHaveBeenCalled();
    expect(result.title).toBe('الكتلة والسرعة');
  });

  it('makes one call when the derived subject is generic, and takes the model title when the summaries support it', async () => {
    const callModel = vi.fn(async () => 'الكتلة والسرعة والحرارة');
    const result = await chooseTitleWithModelFallback({
      sourceFileName: 'scan.pdf',
      sourceText: 'نص قصير',
      sectionSummaries: arabicSections,
      callModel,
    });
    expect(callModel).toHaveBeenCalledTimes(1);
    expect(result).toEqual({ title: 'الكتلة والسرعة والحرارة', fromModel: true });
  });

  it('refuses a model title the summaries do not support', async () => {
    const callModel = vi.fn(async () => 'فيزياء طولية');
    const result = await chooseTitleWithModelFallback({
      sourceFileName: 'scan.pdf',
      sourceText: 'نص قصير',
      sectionSummaries: arabicSections,
      callModel,
    });
    expect(result.fromModel).toBe(false);
    expect(result.title).toBe('اختبار من محتوى الملف');
  });

  it('falls back to the material-naming title when the provider throws', async () => {
    const callModel = vi.fn(async () => {
      throw new Error('provider down');
    });
    const result = await chooseTitleWithModelFallback({
      sourceFileName: 'scan.pdf',
      sourceText: 'نص قصير',
      sectionSummaries: arabicSections,
      callModel,
    });
    expect(result).toEqual({ title: 'اختبار من محتوى الملف', fromModel: false });
  });

  it('does not call the model when there are no summaries to read', async () => {
    const callModel = vi.fn(async () => 'عنوان');
    const result = await chooseTitleWithModelFallback({
      sourceFileName: 'scan.pdf',
      sourceText: '',
      sectionSummaries: [],
      callModel,
    });
    expect(callModel).not.toHaveBeenCalled();
    expect(result.fromModel).toBe(false);
  });

  it('never puts the file name in the prompt', () => {
    const prompt = buildTitlePrompt(arabicSections);
    expect(prompt).not.toContain('scan.pdf');
    expect(prompt).toContain('السرعة كمية متجهة');
  });
});
