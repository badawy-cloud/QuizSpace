import { sectionSource } from './lessonSections';
import { describe, expect, it } from 'vitest';
import { buildFollowUpPrompt, buildLessonPrompt, buildStepRepairPrompt, detectSourceLanguage, parseFollowUpRequest, parseLessonAttachment, parseLessonRequest, parseStepRepairRequest, normaliseLessonSource } from './whiteboardLesson';

describe('whiteboard lesson request', () => {
  it('accepts a normal topic and clamps the step count', () => {
    expect(parseLessonRequest({ topic: '  دورة   الماء ', steps: 50 })).toEqual({ topic: 'دورة الماء', lang: 'ar', steps: 8 });
    expect(parseLessonRequest({ topic: 'Photosynthesis', lang: 'en' })).toEqual({ topic: 'Photosynthesis', lang: 'en', steps: 5 });
  });
  it('rejects empty, short, non-string and oversized topics', () => {
    expect(parseLessonRequest(null)).toBeNull();
    expect(parseLessonRequest({ topic: 12 })).toBeNull();
    expect(parseLessonRequest({ topic: 'ab' })).toBeNull();
    expect(parseLessonRequest({ topic: 'x'.repeat(401) })).toBeNull();
  });
  it('builds a prompt with the schema and board limits', () => {
    const p = buildLessonPrompt({ topic: 'الكسور', lang: 'ar', steps: 5 });
    expect(p).toContain('1280');
    expect(p).toContain('schema_version');
    // The lesson decides its own length now: a range, not an exact count.
    expect(p).toContain('من 3 إلى 6 خطوة');
    // The Egypt generation: an example must stay inside the lesson's own subject, and a step says its
    // point once instead of restating it in a lead line and again in the bullets under it.
    expect(p).toContain('لا تكون خطوة المثال مسألة حسابية');
    expect(p).toContain('إما جملة واحدة تحمل الادعاء');
  });
  it('accepts a png board snapshot on follow-ups and ignores other values', () => {
    const base = { question: 'لماذا؟', lang: 'ar', lessonTitle: 't', step: { title: '', narration: 'n', nodes: [] } };
    const png = `data:image/png;base64,${'A'.repeat(100)}`;
    expect(parseFollowUpRequest({ ...base, boardImage: png })?.boardImage).toBe(png);
    expect(parseFollowUpRequest({ ...base, boardImage: 'data:image/jpeg;base64,AAAA' })?.boardImage).toBeUndefined();
    expect(parseFollowUpRequest({ ...base, boardImage: 42 })?.boardImage).toBeUndefined();
    expect(parseFollowUpRequest({ ...base, boardImage: `data:image/png;base64,${'A'.repeat(4_000_001)}` })?.boardImage).toBeUndefined();
    expect(parseFollowUpRequest(base)?.boardImage).toBeUndefined();
    expect(buildFollowUpPrompt(parseFollowUpRequest(base)!)).toContain('أجب عن سؤاله');
  });
  it('passes validation feedback through to the prompt', () => {
    const req = parseLessonRequest({ topic: 'الخلايا', feedback: ['step 2, text 4 runs over the edge of shape 3.', 42, '   '] });
    expect(req?.feedback).toEqual(['step 2, text 4 runs over the edge of shape 3.']);
    const p = buildLessonPrompt(req!);
    expect(p).toContain('محاولة سابقة');
    expect(p).toContain('runs over the edge');
    expect(buildLessonPrompt({ topic: 'الخلايا', lang: 'ar', steps: 5 })).not.toContain('محاولة سابقة');
  });
});

describe('parseLessonAttachment', () => {
  it('accepts supported files and rejects oversize or unsupported ones', () => {
    const a = parseLessonAttachment({ attachment: { data: 'QUJD', mimeType: 'application/pdf', name: 'درس.pdf' } });
    expect(a).toEqual({ data: 'QUJD', mimeType: 'application/pdf', name: 'درس.pdf' });
    expect(parseLessonAttachment({ attachment: { data: 'x'.repeat(14_000_001), mimeType: 'application/pdf' } })).toBeNull();
    expect(parseLessonAttachment({ attachment: { data: 'QUJD', mimeType: 'application/zip' } })).toBeNull();
    expect(parseLessonAttachment({})).toBeNull();
  });

  it('lets an attachment stand in for the topic', () => {
    expect(parseLessonRequest({ topic: '', attachment: { data: 'QUJD', mimeType: 'text/plain' } })).toMatchObject({ topic: '', lang: 'ar' });
    expect(parseLessonRequest({ topic: '' })).toBeNull();
  });
});

describe('buildLessonPrompt with a source file', () => {
  it('embeds the source text and asks the model to derive the topic', () => {
    const p = buildLessonPrompt({ topic: '', lang: 'ar', steps: 5, sourceText: 'الفصل الأول: الخلية وحدة البناء', sourceName: 'bio.pdf' });
    expect(p).toContain('bio.pdf');
    expect(p).toContain('الفصل الأول: الخلية وحدة البناء');
    expect(p).toContain('استخرج موضوع الدرس');
  });
  it('follows the file language rather than the interface language', () => {
    // The owner's rule: an English file yields an English lesson even when the interface is Arabic,
    // and an Arabic file yields an Arabic lesson even when the interface is English. The bilingual
    // directive is gone with it, because there is no second board language to balance.
    const englishFileArabicUi = buildLessonPrompt({ topic: 'دورة الماء', lang: 'ar', steps: 5, sourceText: 'Evaporation Condensation Precipitation Collection and the water cycle' });
    expect(englishFileArabicUi).toContain('clear simple English');
    expect(englishFileArabicUi).toContain('"lang":"en"');
    expect(englishFileArabicUi).not.toContain('قاعدة لغة السبورة (صارمة');
    const arabicFileEnglishUi = buildLessonPrompt({ topic: 'الخلية', lang: 'en', steps: 5, sourceText: 'الخلية وحدة البناء الأساسية في الكائنات الحية وتتكون من غشاء وسيتوبلازم ونواة' });
    expect(arabicFileEnglishUi).toContain('العربية الفصحى المبسطة');
    expect(arabicFileEnglishUi).toContain('"lang":"ar"');
  });

  it('stays monolingual when the file language matches the UI language or no file is attached', () => {
    const ar = buildLessonPrompt({ topic: 'دورة الماء', lang: 'ar', steps: 5, sourceText: 'الخلية وحدة البناء الأساسية في الكائنات الحية وتتكون من غشاء وسيتوبلازم ونواة' });
    expect(ar).not.toContain('قاعدة لغة السبورة (صارمة');
    expect(ar).toContain('فقط');
    const en = buildLessonPrompt({ topic: 'الخلية', lang: 'en', steps: 5, sourceText: 'Evaporation Condensation Precipitation Collection' });
    expect(en).not.toContain('قاعدة لغة السبورة (صارمة');
    const noFile = buildLessonPrompt({ topic: 'دورة الماء', lang: 'ar', steps: 5 });
    expect(noFile).not.toContain('قاعدة لغة الدرس');
    expect(noFile).toContain('فقط');
  });

  it('detects the source language from its letters', () => {
    expect(detectSourceLanguage('Evaporation Condensation Precipitation Collection')).toBe('en');
    expect(detectSourceLanguage('الخلية وحدة البناء الأساسية في الكائنات الحية وتتكون من غشاء وسيتوبلازم ونواة')).toBe('ar');
    expect(detectSourceLanguage('H2O + CO2 = H2CO3, 3 + 4 = 7')).toBeNull();
  });
});

describe('normaliseLessonSource', () => {
  it('keeps the paragraph breaks the sectioner splits on', () => {
    const raw = 'بند 1: نص.\n\nبند 2: نص.\n\n\n\nبند 3: نص.   \n';
    const out = normaliseLessonSource(raw);
    expect(out).toContain('بند 1: نص.\n\nبند 2');
    expect(out).not.toContain('\n\n\n');
    expect(out.endsWith('بند 3: نص.')).toBe(true);
  });

  it('sections a long document instead of collapsing it into one', () => {
    const filler = 'تحدث المصري القديم عن الزراعة والري والحصاد، وبنى المعابد من الحجر، وكتب بالهيروغليفية، واحتفل بالفيضان كل عام.';
    const raw = Array.from({ length: 900 }, (_, i) => `بند ${i + 1}: ${filler}`).join('\n\n');
    const out = normaliseLessonSource(raw);
    expect(out.length).toBeGreaterThan(100_000);
    expect(sectionSource(out).length).toBeGreaterThan(4);
  });
});

describe('the table rule and the step that goes back for its table', () => {
  it('tells the writer a comparison is a table and never a columns layout', () => {
    const p = buildLessonPrompt({ topic: 'التبخر والتكاثف', lang: 'ar', steps: 5 });
    expect(p).toContain('قاعدة الجدول');
    expect(p).toContain('لا تُكتب هذه الخطوة أعمدةً');
    expect(p).toContain('خطوة مقارنة بلا عنصر table مرفوضة وتُعاد');
    expect(p).toContain('صف رأس يسمّي كل عمود');
  });

  it('parses a step repair request and asks for exactly one table', () => {
    const req = parseStepRepairRequest({ lang: 'ar', lessonTitle: 'التبخر', step: { title: 'خطأ شائع', narration: 'الماء لا يوصل الكهرباء.', nodes: [{ type: 'text', text: 'الخطأ' }] }, reason: 'no table node: the step arrived as prose' });
    expect(req).not.toBeNull();
    expect(req!.reason).toBe('no table node: the step arrived as prose');
    expect(req!.step.nodes).toHaveLength(1);
    const p = buildStepRepairPrompt(req!);
    expect(p).toContain('عنصر table واحد');
    expect(p).toContain('خطأ شائع');
    expect(p).toContain('الخطأ | الصواب');
    expect(parseStepRepairRequest({})).toBeNull();
    expect(parseStepRepairRequest({ step: { title: '', narration: '' } })).toBeNull();
  });
});
describe('an example comes from the lesson own subject', () => {
  it('forbids borrowing an example from another subject and allows dropping the step', () => {
    const p = buildLessonPrompt({ topic: 'مصر القديمة', lang: 'ar', steps: 5 });
    expect(p).toContain('لا تستعر مثالًا من مادة أخرى إطلاقًا');
    expect(p).toContain('كوب ماء يتبخر');
    expect(p).toContain('فاحذف خطوة المثال من الدرس');
  });

  it('gives the flood and the map as drawings that fill the box', () => {
    const p = buildLessonPrompt({ topic: 'فيضان النيل', lang: 'ar', steps: 5 });
    expect(p).toContain('فيضان: ضفة النهر تنكسر');
    expect(p).toContain('M 60 300 L 190 300 M 310 300 L 450 300');
    expect(p).toContain('M 60 190 L 432 190');
    expect(p).toContain('فارسم الحدث نفسه');
  });
});
