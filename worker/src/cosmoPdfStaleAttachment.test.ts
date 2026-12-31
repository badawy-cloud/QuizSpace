/**
 * Live defect 2026-12-31: in a chat where meat-cover.png remained as the chat file, the explicit
 * new-topic request «اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط» showed the step
 * «Reading the file: meat-cover.png» and answered «صيغة غير مدعومة / ما قدرتش أجهّز الملف المرة
 * دي... ابعته مرة كمان» with no PDF card, identically on retry. The stale attachment was extracted
 * into the turn and the model copied its "png" format into create_file. The model is faked;
 * routing, extraction skipping, format choice and wrapping are real.
 */
import { beforeEach, describe, expect, it, vi } from 'vitest';

const replies: string[] = [];
const modelCalls: string[] = [];
vi.mock('./providerChain', async (importOriginal) => {
  const original = await importOriginal<typeof import('./providerChain')>();
  return {
    ...original,
    generateWithProviderChain: vi.fn(async (_env: unknown, messages: Array<{ content: unknown }>) => {
      modelCalls.push(messages.map(m => String(m.content)).join('\n'));
      return { text: replies.shift() ?? 'تم', provider: 'test', model: 'test' };
    }),
  };
});

import { runCosmoToolTurn } from './cosmoToolTurn';
import { prepareCosmoUserContent } from './routes/aiRoutes';

const env = {
  SUPABASE_URL: 'https://placeholder.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
} as never;

const MASTITIS_REQUEST = 'اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط';
const MASTITIS_CONTENT = '# ملخص التهاب الضرع\n- تعريف: التهاب يصيب ضرع الحيوان ويقلل إنتاج اللبن.\n- الأسباب: بكتيريا تدخل قناة الحلمة مع ضعف النظافة.\n- العلامات: تورم وسخونة وألم وتغير شكل اللبن.\n- التشخيص: فحص الضرع واختبار كاليفورنيا لالتهاب الضرع.\n- الوقاية: نظافة الحلب وتطهير الحلمات قبل الحلب وبعده.';
const STALE_PNG = { data: 'aGVsbG8=', mimeType: 'image/png', name: 'meat-cover.png' };

const turn = (prompt: string, extra: Record<string, unknown> = {}) => runCosmoToolTurn({
  env,
  request: new Request('https://worker.example/api/ai/chat'),
  userId: 'u1',
  isGuest: false,
  messages: [
    { role: 'system', content: 's' },
    { role: 'user', content: prompt },
  ],
  prompt,
  ...extra,
} as never);

beforeEach(() => {
  replies.length = 0;
  modelCalls.length = 0;
});

describe('explicit new-topic PDF request vs a stale chat attachment', () => {
  it('(1) prior png attachment + PDF new topic: PDF action, no extraction of the png, no unsupported-format', async () => {
    // The route prepares the turn first: the stale png must not be extracted into it at all.
    const prepared = await prepareCosmoUserContent(
      { prompt: MASTITIS_REQUEST, attachment: STALE_PNG, attachments: [STALE_PNG], conversationId: 'c1' },
      env,
      'u1',
    );
    expect(prepared).toBe(MASTITIS_REQUEST);
    expect(modelCalls).toHaveLength(0);

    // Even if the model still copies the stale file's format, the member's PDF wins.
    replies.push(`<tool_call>{"name":"create_file","args":{"format":"png","title":"ملخص التهاب الضرع","content":${JSON.stringify(MASTITIS_CONTENT)}}}</tool_call>`);
    const events: Array<{ cosmo_tool?: { label?: string }; cosmo_action?: { type?: string; format?: string; content?: string } }> = [];
    const result = await turn(MASTITIS_REQUEST, {
      // The polluted context the live turn carried: history plus the picture's analysis.
      messages: [
        { role: 'system', content: 's' },
        { role: 'user', content: 'إيه اللي في الصورة دي؟' },
        { role: 'assistant', content: 'دي صورة غلاف عن اللحوم.' },
        { role: 'user', content: `${MASTITIS_REQUEST}\n\nتحليل بصري للمرفق:\nغلاف meat-cover.png عن تصنيع اللحوم` },
      ],
      attachmentName: 'meat-cover.png',
      attachment: STALE_PNG,
      attachments: [STALE_PNG],
      onEvent: (event: never) => events.push(event),
    });
    expect(result.madeFile).toBe(true);
    expect(result.text).not.toContain('صيغة غير مدعومة');
    expect(result.text).not.toContain('ابعته مرة كمان');
    expect(events.map(e => e.cosmo_tool?.label).join(' ')).not.toContain('صيغة غير مدعومة');
    const action = events.find(e => e.cosmo_action)?.cosmo_action;
    expect(action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(action?.content).toContain('التهاب الضرع');
    expect(action?.content).toContain('اختبار كاليفورنيا');
    // The delivery round never saw the stale picture or its analysis.
    expect(modelCalls.join('\n')).not.toContain('meat-cover.png');
    expect(modelCalls.join('\n')).not.toContain('تحليل بصري للمرفق');
    expect(modelCalls.join('\n')).toContain('التهاب الضرع');
  });

  it('(2) fresh-chat PDF request with no attachment produces the PDF action', async () => {
    replies.push(MASTITIS_CONTENT);
    const events: Array<{ cosmo_action?: { type?: string; format?: string; content?: string } }> = [];
    const result = await turn(MASTITIS_REQUEST, {
      onEvent: (event: never) => events.push(event),
    });
    expect(result.madeFile).toBe(true);
    const action = events.find(e => e.cosmo_action)?.cosmo_action;
    expect(action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(action?.content).toContain('التهاب الضرع');
    expect(result.text).not.toContain('صيغة غير مدعومة');
  });

  it('(3) a PDF request referencing the attachment still uses the attachment', async () => {
    const lectureText = 'محاضرة التهاب الضرع: العلامة المميزة هي تجلط اللبن وظهور قشور فيه، والعلاج يبدأ بعزل الحيوان المصاب.';
    const attachment = {
      data: Buffer.from(lectureText, 'utf8').toString('base64'),
      mimeType: 'text/plain',
      name: 'mastitis-lecture.txt',
    };
    const prompt = 'اعمل PDF من الملف المرفق فيه ملخص';
    // Referenced, so the file is extracted into the turn as before.
    const prepared = await prepareCosmoUserContent({ prompt, attachment }, env, 'u1');
    expect(String(prepared)).toContain('تجلط اللبن');

    replies.push('# ملخص المحاضرة\n- العلامة المميزة لالتهاب الضرع في المحاضرة: تجلط اللبن وظهور قشور فيه.\n- أول خطوة في العلاج: عزل الحيوان المصاب عن باقي القطيع.\n- المتابعة اليومية لشكل اللبن تكشف الحالات بدري قبل ما تنتشر.');
    const events: Array<{ cosmo_action?: { type?: string; format?: string; content?: string } }> = [];
    const result = await turn(prompt, {
      messages: [
        { role: 'system', content: 's' },
        { role: 'user', content: String(prepared) },
      ],
      attachmentName: attachment.name,
      attachment,
      attachments: [attachment],
      onEvent: (event: never) => events.push(event),
    });
    expect(result.madeFile).toBe(true);
    const action = events.find(e => e.cosmo_action)?.cosmo_action;
    expect(action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(action?.content).toContain('تجلط اللبن');
    // The delivery round was given the attachment's own text to summarise.
    expect(modelCalls.join('\n')).toContain('تجلط اللبن');
    expect(modelCalls.join('\n')).toContain('عزل الحيوان المصاب');
  });
});
