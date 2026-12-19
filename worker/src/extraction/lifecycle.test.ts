import { describe, expect, it } from 'vitest';
import { cleanMessage } from './lifecycle';

const CANNED = 'تعذر إكمال استخراج الأسئلة من الملف. تأكد من أن الملف سليم ثم أعد المحاولة.';

describe('cleanMessage', () => {
  it('passes the empty-generation diagnosis through unchanged', () => {
    const diagnosis =
      'تعذر إنشاء أسئلة من محتوى الملف. لم تُنتَج أسئلة موثوقة من أي جزء. قسّمنا الملف إلى جزء واحد وطلبنا الأسئلة منها، فلم يُرجع النموذج أي سؤال.';
    expect(cleanMessage(new Error(diagnosis))).toBe(diagnosis);
  });

  it('passes the partial-read reason through instead of the canned line', () => {
    const reason = 'لم تكتمل قراءة جميع أجزاء المستند؛ لم يتم إرجاع نتيجة جزئية قد تُسقط أسئلة. أعد المحاولة أو قسّم الملف.';
    expect(cleanMessage(new Error(reason))).toBe(reason);
  });

  it('keeps the specific line for a file with no clear questions', () => {
    expect(cleanMessage(new Error('no valid questions after repair'))).toBe('لم يتم العثور على أسئلة واضحة في الملف المرفوع.');
  });

  it('keeps the specific line for a protected file', () => {
    expect(cleanMessage(new Error('the PDF is password protected'))).toBe('الملف محمي أو لا يمكن قراءته. أزل كلمة المرور ثم أعد المحاولة.');
  });

  it('falls back to the canned line for a technical English error', () => {
    expect(cleanMessage(new Error('TypeError: cannot read properties of undefined'))).toBe(CANNED);
  });

  it('never passes a sentence that carries a credential or a URL', () => {
    expect(cleanMessage(new Error('فشل الطلب إلى https://api.example.com/v1 مع المفتاح Bearer sk-abc123'))).toBe(CANNED);
  });

  it('falls back for an empty value', () => {
    expect(cleanMessage(undefined)).toBe(CANNED);
    expect(cleanMessage('')).toBe(CANNED);
  });
});
