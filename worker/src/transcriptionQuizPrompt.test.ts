import { describe, expect, it } from 'vitest';
import { buildTranscriptionDedupPrompt } from './transcriptionDedupPrompt';
import { buildTranscriptionQuizPrompt } from './transcriptionQuizPrompt';
import { deduplicateSimilarQuestions, normalizeArabicQuestionContent } from './transcriptionQuestionDedup';

describe('buildTranscriptionQuizPrompt', () => {
  it('instructs the composer to compare tested facts before writing each item', () => {
    const prompt = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nنص المصدر.', '');
    expect(prompt).toContain('قبل إضافة سؤال جديد');
    expect(prompt).toContain('سجّل الحقيقة التي يختبرها');
    expect(prompt).toContain('كل حقيقة تعليمية مفيدة مختلفة في هذا الجزء');
    expect(prompt).toContain('مرّ على النص من أوله إلى آخره');
    expect(prompt).toContain('قارن الحقيقة المقصودة دلاليًا');
    expect(prompt).toContain('ادمجهما في سؤال واحد');
  });

  it('keeps different quantities distinct and requires an honest post-dedup count', () => {
    const prompt = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nنص المصدر.', '');
    expect(prompt).toContain('وأي قيد أو رقم مختلف في السؤالين يجعلهما حقيقتين مختلفتين');
    expect(prompt).toContain('عدد الأسئلة هو عدد الحقائق المفيدة المختلفة');
    expect(prompt).toContain('لا تملأ العدد بأسئلة جديدة لتعويض المكرر');
    expect(prompt).toContain('أخرج الأسئلة المحتفظ بها فقط وبترقيم متتابع');
  });

  it('asks the second pass to compare the complete candidate list against the transcript and return an honest count', () => {
    const prompt = buildTranscriptionDedupPrompt(
      '--- صفحة 1 ---\nنص المصدر الكامل.',
      { questions: [{ number: 1, text: 'سؤال مرشح', correctAnswer: 'مايو 1964' }] },
      ['mcq'],
    );
    expect(prompt).toContain('راجع مجموعة الأسئلة كلها معًا');
    expect(prompt).toContain('قارن سجل كل سؤال بجميع السجلات الأخرى');
    expect(prompt).toContain('عدد الأسئلة الفريدة فقط');
    expect(prompt).toContain('الاختبار المرشح كاملًا');
    expect(prompt).toContain('التفريغ الكامل');
  });

  it('normalizes Arabic alef, ya, diacritics, and tatweel', () => {
    expect(normalizeArabicQuestionContent('إِحْتِفَالٌ بـالْعَـالِي')).toBe('احتفال بالعالي');
  });

  it('drops a same-answer near-duplicate with very high content overlap and keeps the fuller options', () => {
    const result = deduplicateSimilarQuestions([
      { number: 1, text: 'متى تم افتتاح السد العالي رسميًا؟', correctAnswer: '15 يناير 1971', options: ['15 يناير 1971', '1960'] },
      { number: 2, text: 'متى افتتح السد العالي رسميًا؟', correctAnswer: '15 يناير 1971', options: ['15 يناير 1971', '1960', '1964', '1970'] },
    ]);
    expect(result.duplicatesDropped).toBe(1);
    expect(result.questions).toHaveLength(1);
    expect(result.questions[0].options).toHaveLength(4);
    // The fuller copy wins whole, number included: dedupe preserves a row's own
    // number instead of renumbering by position, so a paper row keeps its badge
    // identity (Q22 must not come back as whatever index it lands on).
    expect(result.questions[0].number).toBe(2);
  });

  it('does not merge distinct facts that share the same answer but have low content overlap', () => {
    const result = deduplicateSimilarQuestions([
      { number: 1, text: 'متى تم افتتاح السد العالي رسميا', correctAnswer: '15 يناير 1971', options: ['15 يناير 1971', '1960', '1964', '1970'] },
      { number: 2, text: 'متى وقع افتتاح المتحف القومي في القاهرة', correctAnswer: '15 يناير 1971', options: ['15 يناير 1971', '1960', '1964', '1970'] },
    ]);
    expect(result.duplicatesDropped).toBe(0);
    expect(result.questions).toHaveLength(2);
  });
});

describe('question phrasing requirement', () => {
  const prompt = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nنص المصدر.', 'استخرج الأسئلة الموجودة فقط');

  it('requires every row to be phrased as a question', () => {
    expect(prompt).toContain('كل سطر يبدأ بـ * يجب أن يكون سؤالًا، لا جملة خبرية');
  });

  it('forbids adding facts to make a statement interrogative, and drops what cannot be turned', () => {
    expect(prompt).toContain('لا تضف واقعة أو رقمًا أو اسمًا غير موجود في المصدر');
    expect(prompt).toContain('يُحذف ولا يُخرَج كجملة خبرية');
  });

  it('names the description case so a topic line is not shipped as a row', () => {
    expect(prompt).toContain('الوصف العام للموضوع ليس سؤالًا');
  });
});

describe('the type markers in the composer prompt', () => {
  const prompt = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nنص المصدر.', '');

  it('teaches the three type tags with a literal example of each', () => {
    expect(prompt).toContain('*[mcq]');
    expect(prompt).toContain('*[tf]');
    expect(prompt).toContain('*[essay]');
  });

  it('teaches the essay model-answer line, and only when the source prints one', () => {
    expect(prompt).toContain('سطر الإجابة النموذجية إلا إذا كان المصدر يطبع إجابة نموذجية');
    expect(prompt).toContain('فاحذف سطر الإجابة كله');
  });

  it('forbids em dashes and parenthetical instructions in generated text', () => {
    expect(prompt).toContain('الشرطة الطويلة');
    expect(prompt).toContain('Answer should describe');
  });

  it('no longer asks for a JSON field the plain-text format cannot carry', () => {
    expect(prompt).not.toContain('بما فيها type');
  });

  it('narrows the tags when only some types are allowed', () => {
    const mcqOnly = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nنص المصدر.', '[QUESTION_TYPES_ALLOWED: mcq]');
    expect(mcqOnly).toContain('الأنواع المسموحة فقط: mcq');
    expect(mcqOnly).toContain('لا تكتب أي سؤال من نوع آخر');
  });
});

describe('the output language follows the source', () => {
  const english = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nThe High Dam lies south of Aswan. It holds 169 billion cubic metres at a level of 183 metres.', '');
  const arabic = buildTranscriptionQuizPrompt('--- صفحة 1 ---\nيقع السد العالي جنوب أسوان، ويحتفظ بنحو 169 مليار متر مكعب عند منسوب 183 مترًا.', '');

  it('tells the composer the rule in English for an English page', () => {
    expect(english).toContain('Write every question, every option and every answer in English');
    expect(english).toContain('Write everything in the language of the source.');
  });

  it('shows an English example for an English page, so the example cannot teach the wrong language', () => {
    expect(english).toContain('⟨EXAMPLE-STEM⟩');
    expect(english).not.toContain('⟨مثال-نص-السؤال⟩');
    // No real content in the example: a weak model copies what it reads, and a copied example is
    // indistinguishable from a real question downstream.
    expect(english).not.toContain('Riyadh');
    expect(arabic).not.toContain('الرياض');
  });

  it('keeps the Arabic rule and example for an Arabic page', () => {
    expect(arabic).toContain('اكتب كل سؤال وكل خيار وكل إجابة بالعربية');
    expect(arabic).toContain('⟨مثال-نص-السؤال⟩');
    expect(arabic).not.toContain('⟨EXAMPLE-STEM⟩');
  });
});
