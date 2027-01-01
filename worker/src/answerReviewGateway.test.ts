import { describe, expect, it, vi } from 'vitest';
import {
  ANSWER_REVIEW_GATEWAY_PROMPT_MAX,
  answerReviewCarriesMemberFile,
  buildAnswerReviewGatewayPrompt,
  callAnswerReviewViaGateway,
} from './services/answerReviewService';
import { resetAgentPoolForTests } from './agentPool';

const personal = {
  COSMO_CLIENT_TOKEN: 'c',
  COSMO_ASSISTANT_TOKEN: 'a',
  PERSONAL_MUSE_GATEWAY_MODE: '1',
} as any;

describe('answer review carrying a member file (personal mode, 2027-01-01)', () => {
  it('detects every file-carrying shape and preserves questions-only review', () => {
    expect(answerReviewCarriesMemberFile({ attachmentCount: 1, prompt: 'حل الأسئلة' })).toBe(true);
    expect(answerReviewCarriesMemberFile({ hasImage: true, prompt: 'حل الأسئلة' })).toBe(true);
    expect(answerReviewCarriesMemberFile({ ocrText: 'نص الصفحة الممسوحة', prompt: 'حل الأسئلة' })).toBe(true);
    expect(answerReviewCarriesMemberFile({
      prompt: 'الأسئلة:\n[]\n\nمقتطف المصدر النصي للتحقق فقط:\nنص من ملف العضو',
    })).toBe(true);
    expect(answerReviewCarriesMemberFile({
      prompt: 'حل الأسئلة',
      preparedContent: 'حل الأسئلة\n\nSOURCE DOCUMENT: lecture.pdf\nمحتوى الملف',
    })).toBe(true);
    expect(answerReviewCarriesMemberFile({
      prompt: 'حل الأسئلة',
      historyTexts: ['الملف المرفق في المحادثة دي كان «lecture.pdf»، وده النص اللي اتقرا منه قبل كده'],
    })).toBe(true);
    // Questions only: no attachment, no OCR, no excerpt — the existing
    // provider review path is preserved for this shape.
    expect(answerReviewCarriesMemberFile({
      attachmentCount: 0,
      prompt: 'الأسئلة:\n[{"questionIndex":1,"text":"Q?","options":["A","B"]}]',
      preparedContent: 'الأسئلة:\n[{"questionIndex":1,"text":"Q?","options":["A","B"]}]',
      historyTexts: [],
    })).toBe(false);
  });

  it('builds a bounded gateway prompt that forbids external providers and guessing', () => {
    const prompt = buildAnswerReviewGatewayPrompt({
      systemInstruction: 'Strict solver.',
      preparedContent: 'x'.repeat(200_000),
      expectedAnswerCount: 3,
    });
    expect(prompt.length).toBeLessThanOrEqual(ANSWER_REVIEW_GATEWAY_PROMPT_MAX + 200);
    expect(prompt).toContain('ممنوع تبعت محتوى الملف');
    expect(prompt).toContain('راجع 3 سؤال');
    expect(prompt).toContain('سيبه بره الرد بدل ما تخمّن');
    expect(prompt).toContain('اتقص لحد حجم مهمة البوابة');
  });

  it('runs the batch as an answer-review gateway job and holds the reply to the contract', async () => {
    resetAgentPoolForTests();
    const seen: Array<{ path: string; body: any }> = [];
    let requestId = '';
    const fetchFn = vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      const body = init.body ? JSON.parse(init.body) : {};
      seen.push({ path, body });
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') {
        requestId = body.request_id;
        return json({ id: 'gw-ar', gateway_id: 'gw-ar', request_id: body.request_id, uid: body.user_ref, read_token: 'r' }, 201);
      }
      if (path === '/v1/messages/gw-ar') {
        return json({
          status: 'done',
          reply: '{"answers":[{"questionIndex":1,"correctIndex":2,"explanation":"المصدر بيقول كده"}]}',
          request_id: requestId,
          uid: 'm-anon',
        });
      }
      return json({ error: 'unexpected' }, 500);
    });
    const result = await callAnswerReviewViaGateway(personal, {
      uid: 'm-anon',
      prompt: 'batch + source excerpt',
      expectedAnswerCount: 3,
    }, { fetchFn: fetchFn as any });
    expect(result.model).toBe('personal-muse');
    expect(result.text).toContain('"correctIndex":2');
    const create = seen.find(entry => entry.path === '/v1/messages');
    expect(create?.body.kind).toBe('answer-review');
    expect(seen.some(entry => entry.path.includes('/assistant/claim'))).toBe(false);
  });

  it('refuses to run outside personal mode, where the job would claim itself to a provider', async () => {
    const fetchFn = vi.fn(async () => { throw new Error('gateway must not be called'); });
    await expect(callAnswerReviewViaGateway(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' } as any,
      { uid: 'm-anon', prompt: 'batch', expectedAnswerCount: 1 },
      { fetchFn: fetchFn as any },
    )).rejects.toThrow(/personal-Muse mode only/);
    expect(fetchFn).not.toHaveBeenCalled();
  });
});
