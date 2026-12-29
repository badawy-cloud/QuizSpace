import { describe, expect, it } from 'vitest';
import { buildCosmoImagePrompt, decideCosmoDeterministicRoute, detectImageIntent, detectQuestionPagesIntent, detectQuizIntent, imagePromptBlocked, parseQuestionsFromText, parseToolCall, runCosmoTool } from './cosmoTools';
import { COSMO_FILE_DONE_TEXT, COSMO_FILE_PREPARING_TEXT, fileDeliveryText, COSMO_TOOL_INSTRUCTION, COSMO_FILE_NUDGE } from './cosmoTools';

describe('cosmo tool calls', () => {
  it('accepts only a whole, whitelisted tool block', () => {
    expect(parseToolCall('<tool_call>{"name":"open_page","args":{"page":"explore"}}</tool_call>')).toEqual({ name: 'open_page', args: { page: 'explore' } });
    expect(parseToolCall('هذا رد عادي')).toBeNull();
    expect(parseToolCall('مقدمة <tool_call>{"name":"open_page","args":{}}</tool_call>')).toBeNull();
    expect(parseToolCall('<tool_call>{"name":"generate_quiz","args":{"topic":"x"}}</tool_call>')).toEqual({ name: 'generate_quiz', args: { topic: 'x' } });
    expect(parseToolCall('<tool_call>{"name":"drop_table","args":{}}</tool_call>')).toBeNull();
    expect(parseToolCall('<tool_call>not json</tool_call>')).toBeNull();
  });
  it('rejects bad arguments and guests without running anything', async () => {
    const ctx = { env: {} as never, request: new Request('https://x.test'), userId: 'u1', isGuest: false };
    expect((await runCosmoTool({ name: 'open_page', args: { page: 'admin' } }, ctx)).ok).toBe(false);
    expect((await runCosmoTool({ name: 'open_quiz', args: { id: "1' or 1=1" } }, ctx)).ok).toBe(false);
    expect((await runCosmoTool({ name: 'summarize_text', args: { text: '' } }, ctx)).ok).toBe(false);
    expect((await runCosmoTool({ name: 'search_my_quizzes', args: { query: 'x' } }, { ...ctx, isGuest: true })).ok).toBe(false);
    expect((await runCosmoTool({ name: 'generate_quiz', args: { topic: '' } }, ctx)).ok).toBe(false);
    const gen = await runCosmoTool({ name: 'generate_quiz', args: { topic: 'الخلية', amount: 9999, difficulty: 'x', mode: 'extract' } }, ctx);
    expect(gen.action).toEqual({ type: 'generate_quiz', topic: 'الخلية', amount: 500, difficulty: 'متوسط', mode: 'extract' });
    const nav = await runCosmoTool({ name: 'open_page', args: { page: 'explore' } }, ctx);
    expect(nav.action).toEqual({ type: 'navigate', page: 'explore' });
  });
  it('detects a clear quiz-generation request without firing on ordinary chat', () => {
    expect(detectQuizIntent('اعملي اختبار من الملف ده')).toMatchObject({ amount: 0, difficulty: 'متوسط', mode: 'generate' });
    expect(detectQuizIntent('اعمل 20 سؤال صعب عن الخلية')).toMatchObject({ amount: 20, difficulty: 'صعب' });
    expect(detectQuizIntent('استخرج الأسئلة من الملف كما هي')).toMatchObject({ mode: 'extract' });
    expect(detectQuizIntent('افتح لي صفحة المتصدرين')).toBeNull();
    expect(detectQuizIntent('اشرح لي الأسئلة دي')).toBeNull();
    expect(detectQuizIntent('ازاي أذاكر بسرعة؟')).toBeNull();
  });
  it('create_file returns a validated file action and rejects empty or guest requests', async () => {
    // The request names the subject the file is about, so the subject guard is exercised, not bypassed.
    const ctx = { env: {} as never, request: new Request('https://x.test'), userId: 'u1', isGuest: false, requestText: 'لخصلي مادة الأحياء عن الخلية ومكوناتها في ملف PDF' };
    expect(parseToolCall('<tool_call>{"name":"create_file","args":{"title":"t","content":"c"}}</tool_call>')?.name).toBe('create_file');
    const ok = await runCosmoTool({ name: 'create_file', args: { format: 'pdf', title: 'ملخص الخلية', content: '# الخلية\n- النواة' } }, ctx);
    expect(ok.action).toEqual({ type: 'file', format: 'pdf', title: 'ملخص الخلية', content: '# الخلية\n- النواة' });
    // An unsupported format used to be quietly turned into a PDF, which let a reply describe a file nobody asked for.
    const refused = await runCosmoTool({ name: 'create_file', args: { format: 'exe', title: 'x', content: 'y' } }, ctx);
    expect(refused.ok).toBe(false);
    expect(refused.action).toBeUndefined();
    expect((await runCosmoTool({ name: 'create_file', args: { format: 'pdf', title: '', content: 'y' } }, ctx)).ok).toBe(false);
    expect((await runCosmoTool({ name: 'create_file', args: { format: 'pdf', title: 'x', content: 'y'.repeat(40_001) } }, ctx)).ok).toBe(false);
    expect((await runCosmoTool({ name: 'create_file', args: { format: 'pdf', title: 'x', content: 'y' } }, { ...ctx, isGuest: true })).ok).toBe(false);
  });
  it('create_file prompt asks for the styled-PDF structure and keeps the guardrails', () => {
    // The web renderer styles these markdown conventions: section bands, callout boxes and tables.
    for (const marker of ['> تعريف:', '> اسكيمة الحفظ:', '> معادلة:', '> تنبيه امتحان:']) {
      expect(COSMO_TOOL_INSTRUCTION).toContain(marker);
      expect(COSMO_FILE_NUDGE).toContain(marker);
    }
    expect(COSMO_TOOL_INSTRUCTION).toContain('جدول ماركداون');
    expect(COSMO_TOOL_INSTRUCTION).toContain('عنوان قصير وواضح');
    // Guardrails stay: no invented content, the topic must exist, one-sentence reply naming the download button.
    expect(COSMO_TOOL_INSTRUCTION).toContain('ولا تخترع');
    expect(COSMO_TOOL_INSTRUCTION).toContain('ممنوع تنشئ ملفًا بموضوع من عندك');
    expect(COSMO_TOOL_INSTRUCTION).toContain('بجملة واحدة');
    expect(COSMO_TOOL_INSTRUCTION).toContain('زر التنزيل هيظهر تحت الرسالة');
  });
});

import { detectConvertIntent, detectFileIntent } from './cosmoTools';
describe('detectFileIntent', () => {
  it('fires for a request to produce a file, not for reading an attached one', () => {
    expect(detectFileIntent('لخصلي مادة الأحياء عن الخلية ومكوناتها في ملف PDF')).toBe(true);
    expect(detectFileIntent('اعملي ملف txt فيه قائمة مذاكرة')).toBe(true);
    expect(detectFileIntent('لخص من الملف المرفق pdf')).toBe(false);
    expect(detectFileIntent('اشرح لي الخلية')).toBe(false);
  });
});

import { enforceFileTruth, sanitizeCosmoText, COSMO_FILE_FAILED_TEXT, COSMO_ASK_TOPIC_TEXT, hasPointableSubject } from './cosmoTools';
describe('file truth', () => {
  it('strips invented tool tags but keeps ordinary text', () => {
    const raw = 'دلوقتي هأنشئ ملف\n<create_file>\nfilename="a.pdf"\ncontent=""\n</create_file>\nتم';
    expect(sanitizeCosmoText(raw)).not.toMatch(/create_file|filename/);
    expect(sanitizeCosmoText('<made_up_tool x="1">abc={1}</made_up_tool> ok')).toBe('ok');
    expect(sanitizeCosmoText('اكتب <user_id> هنا')).toContain('<user_id>');
  });
  it('describes the card that is on screen, whatever draws the bytes', () => {
    // The card and its download button are already under the reply he is reading.
    expect(fileDeliveryText({ type: 'file', format: 'pdf', title: 'x', content: 'y' })).toBe(COSMO_FILE_DONE_TEXT);
    expect(fileDeliveryText({ type: 'file', format: 'csv', title: 'x', content: 'y' })).toBe(COSMO_FILE_DONE_TEXT);
    // A Word or Excel edit is built on the server, so it really is ready.
    expect(fileDeliveryText({ type: 'file', format: 'docx', title: 'x', link: { url: 'u', path: 'p', expiresAt: 'e' } })).toBe(COSMO_FILE_DONE_TEXT);
    // So is a PDF the server built (pages extracted, merged, a form filled): it has a link, not text to draw.
    expect(fileDeliveryText({ type: 'file', format: 'pdf', title: 'x', link: { url: 'u', path: 'p', expiresAt: 'e' } })).toBe(COSMO_FILE_DONE_TEXT);
    // The line the student reads must never say ready while the card says building.
    expect(COSMO_FILE_PREPARING_TEXT).not.toMatch(/جاهز|جهّزت/);
  });
  it('never lets a reply claim a file that was not produced', () => {
    // Asked for a file, none made, nothing broke: the turn ends by asking for the topic, not with a failure notice.
    expect(enforceFileTruth('تم إنشاء الملف بنجاح ✅', false, true)).toBe(COSMO_ASK_TOPIC_TEXT);
    expect(enforceFileTruth('هجهزلك الملف حالًا', false, true)).toBe(COSMO_ASK_TOPIC_TEXT);
    // A tool or provider error is the one case that still gets the failure notice.
    expect(enforceFileTruth('تم إنشاء الملف بنجاح ✅', false, true, true)).toBe(COSMO_FILE_FAILED_TEXT);
    expect(enforceFileTruth('الملف جاهز، زر التنزيل تحت', false, false)).toBe(COSMO_FILE_FAILED_TEXT);
    expect(enforceFileTruth('اشرح لي الخلية', false, false)).toBe('اشرح لي الخلية');
    expect(enforceFileTruth('الملف جاهز', true, true)).toBe('الملف جاهز');
    expect(detectFileIntent('لخص الملف ده في ملف PDF', true)).toBe(true);
    expect(detectFileIntent('لخص الملف ده في ملف PDF', false)).toBe(false);
  });
  it('attached/read file is the subject: never asks what it is about (owner 2026-12-28)', () => {
    const name = 'Veterinary Economics.pdf';
    for (const reply of [COSMO_ASK_TOPIC_TEXT, 'تم إنشاء الملف بنجاح ✅', 'قبل ما أعمله، الملف يكون عن إيه؟']) {
      const out = enforceFileTruth(reply, false, true, false, name);
      expect(out).not.toContain('الملف يكون عن إيه، وإيه');
      expect(out).toContain(name);
      expect(out).toContain('أستخرج أسئلته كما هي');
      expect(out).toContain('أولّد أسئلة جديدة');
    }
    // No attachment: original ask-topic behaviour unchanged.
    expect(enforceFileTruth('هجهزلك الملف حالًا', false, true, false, null)).toBe(COSMO_ASK_TOPIC_TEXT);
  });
});

describe('hasPointableSubject', () => {
  it('refuses a request that names only a format, a verb and a language', () => {
    expect(hasPointableSubject('اعملي ملف pdf فيه شرح إنجليزي')).toBe(false);
    expect(hasPointableSubject('make me a pdf')).toBe(false);
    expect(hasPointableSubject('اكتبلي ملف txt فيه ملخص')).toBe(false);
    expect(hasPointableSubject('')).toBe(false);
    expect(hasPointableSubject(undefined)).toBe(false);
  });
  it('accepts a request that names what the file is about', () => {
    expect(hasPointableSubject('اعملي ملف PDF فيه شرح التمثيل الضوئي')).toBe(true);
    expect(hasPointableSubject('اعملي ملف pdf عن دورة الماء في الطبيعة')).toBe(true);
    expect(hasPointableSubject('make a pdf about photosynthesis')).toBe(true);
    // The attachment text is part of the source, so a file built from a real document passes.
    expect(hasPointableSubject('لخص الملف ده\nPAGE TWO\nPAGE THREE')).toBe(true);
  });
});

describe('detectConvertIntent', () => {
  const docx = { name: 'a.docx', mimeType: '' };
  it('sends a plain "turn this into a PDF" to the conversion tool', () => {
    expect(detectConvertIntent('حوّل الملف ده لPDF', docx)).toBe(true);
    expect(detectConvertIntent('convert this file to pdf', docx)).toBe(true);
    expect(detectConvertIntent('صدّر الشيت بصيغة PDF', { name: 'a.xlsx', mimeType: '' })).toBe(true);
  });
  it('leaves a summary, an edit, and a non-office file alone', () => {
    expect(detectConvertIntent('لخص الملف ده في ملف PDF', docx)).toBe(false);
    expect(detectConvertIntent('غيّر 5000 إلى 7500 وحوّله PDF', docx)).toBe(false);
    expect(detectConvertIntent('حوّل الملف ده لPDF', { name: 'a.pdf', mimeType: 'application/pdf' })).toBe(false);
    expect(detectConvertIntent('حوّل الملف ده لPDF', null)).toBe(false);
  });
});


describe('Cosmo image generation tool (owner 2026-12-28)', () => {
  it('detects clear image/design requests only', () => {
    expect(detectImageIntent('اعملي صورة لبقرة في مزرعة')).toBe(true);
    expect(detectImageIntent('ارسملي بوستر عن الجهاز الهضمي')).toBe(true);
    expect(detectImageIntent('generate an image of a cow')).toBe(true);
    expect(detectImageIntent('اشرحلي الصورة دي')).toBe(false);
    expect(detectImageIntent('اعملي اختبار عن الأبقار')).toBe(false);
  });
  it('blocks disallowed prompts plainly', () => {
    expect(imagePromptBlocked('nude woman')).toBe(true);
    expect(imagePromptBlocked('صورة جنسية')).toBe(true);
    expect(imagePromptBlocked('educational diagram of a cow stomach')).toBe(false);
  });
  it('regression: exact live Arabic phrases route deterministically before any model refusal', () => {
    expect(decideCosmoDeterministicRoute('اعملي صورة تعليمية بسيطة لكرش البقرة')).toBe('generate_image');
    expect(decideCosmoDeterministicRoute('ارسم كرش البقرة')).toBe('generate_image');
    expect(decideCosmoDeterministicRoute('صمم صورة عن الجهاز الهضمي')).toBe('generate_image');
    expect(decideCosmoDeterministicRoute('اعمل الأسئلة في صور مصممة مع شوية رسومات واجمع كل الأسئلة وحطهم في PDF')).toBe('design_question_pages');
    expect(decideCosmoDeterministicRoute('حط الأسئلة في صور واجمعهم في PDF')).toBe('design_question_pages');
    expect(detectQuestionPagesIntent('اشرحلي الأسئلة دي')).toBe(false);
    expect(COSMO_TOOL_INSTRUCTION).toContain('ممنوع تمامًا ترفض طلب صورة');
    expect(COSMO_TOOL_INSTRUCTION).toContain('generate_image');
    expect(COSMO_TOOL_INSTRUCTION).toContain('design_question_pages');
  });
  it('parses questions already in the conversation for designed pages', () => {
    const parsed = parseQuestionsFromText('1. ما وظيفة الكرش؟\nأ. التخمر\nب. التنفس\nالإجابة: أ. التخمر\n2. أين تقع المنفحة؟');
    expect(parsed).toHaveLength(2);
    expect(parsed[0].options).toEqual(['التخمر', 'التنفس']);
    expect(parsed[0].answer).toContain('التخمر');
  });
  it('regression: deictic image request carries conversation subject, never a generic robot', () => {
    const prompt = buildCosmoImagePrompt('لا أنا عاوزك تعملي صوره توضح ده', [
      { role: 'user', text: 'اشرحلي الحب من ناحية نفسية واجتماعية' },
      { role: 'assistant', text: 'الحب مرتبط بالمخ والهرمونات: الدوبامين للمكافأة، والأوكسيتوسين للارتباط، والسيروتونين للمزاج، مع عوامل نفسية واجتماعية.' },
    ]);
    for (const term of ['dopamine', 'oxytocin', 'serotonin', 'human brain', 'hearts']) expect(prompt).toContain(term);
    expect(prompt).toContain('no robot');
    expect(prompt).not.toMatch(/female robot|robot woman/i);
  });
  it('parseToolCall accepts generate_image', () => {
    const call = parseToolCall('<tool_call>{"name":"generate_image","args":{"prompt":"a cow","caption":"بقرة"}}</tool_call>');
    expect(call?.name).toBe('generate_image');
  });
});
