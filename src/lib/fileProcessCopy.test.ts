import { describe, expect, it } from 'vitest';
import {
  fileModeTitle,
  fileProcessErrorMessage,
  fileProgressTitle,
  fileResultSummary,
  fileStartLabel,
} from './fileProcessCopy';

describe('file process copy keeps the two doors apart', () => {
  it('names each mode by what it actually does', () => {
    expect(fileModeTitle('literal', true)).toContain('استخراج الأسئلة الموجودة');
    expect(fileModeTitle('generate', true)).toContain('توليد أسئلة جديدة');
    expect(fileStartLabel('literal', true)).not.toContain('ولّد');
    expect(fileProgressTitle('generate', true)).toContain('توليد');
    expect(fileProgressTitle('generate', true)).not.toContain('استخراج');
    expect(fileProgressTitle('literal', true)).toContain('استخراج');
  });

  it('generation never shows the extraction «مفيش أسئلة اتقرأت» copy', () => {
    const raws = [
      'مفيش أسئلة صالحة اتقرأت من الملف ده. جرّب ملفًا أوضح.',
      'تعذر استخراج أسئلة موجودة من هذا الملف بوضع الاستخراج.',
      'لم يتم العثور على أسئلة قابلة للحل في الملف.',
      'No existing questions could be extracted from this file in extraction mode.',
      '',
      null,
    ];
    for (const raw of raws) {
      const message = fileProcessErrorMessage('generate', raw, true);
      expect(message).not.toContain('اتقرأت');
      expect(message).not.toContain('تعذر استخراج');
      expect(message).toContain('اتولّدت');
    }
  });

  it('extraction never claims questions were generated', () => {
    const message = fileProcessErrorMessage(
      'literal',
      'قرينا الصورة، لكن محرك التوليد لم يرجع أي أسئلة منها.',
      true,
    );
    expect(message).toContain('اتقرأت');
    expect(message).toContain('ما اتولّدش أسئلة بدلها');
  });

  it('mode-neutral failures keep their own wording in both doors', () => {
    for (const mode of ['literal', 'generate'] as const) {
      expect(fileProcessErrorMessage(mode, 'يجب تسجيل الدخول أولاً.', true)).toContain('تسجيل الدخول');
      expect(fileProcessErrorMessage(mode, 'المحرك الذكي مشغول حالياً بسبب الضغط العالي.', true)).toContain('مشغول');
    }
  });

  it('result summaries say where the questions came from', () => {
    expect(fileResultSummary('literal', 12, 'final.pdf', true)).toContain('اتستخرج 12 سؤال موجود في «final.pdf»');
    expect(fileResultSummary('literal', 12, 'final.pdf', true)).toContain('من غير توليد');
    expect(fileResultSummary('generate', 10, 'lecture.pdf', true)).toContain('اتولّد 10 سؤال جديد من شرح «lecture.pdf»');
    expect(fileResultSummary('generate', 10, 'lecture.pdf', true)).toContain('مش منقولة');
    // A resumed job whose door is unknown is labelled neutrally, never guessed.
    expect(fileResultSummary(null, 5, 'x.pdf', true)).not.toContain('اتستخرج');
    expect(fileResultSummary(null, 5, 'x.pdf', true)).not.toContain('اتولّد');
  });
});
