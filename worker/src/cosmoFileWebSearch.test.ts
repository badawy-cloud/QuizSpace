/**
 * Live failures 2026-12-31 (chat #CSM-QJF12E): a named-topic PDF hijacked by a stale attachment
 * and then re-asked, and an explicit web search dying behind the generic gateway-unavailable
 * line. The model and the search provider are faked; routing, wrapping and error naming are real.
 */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const replies: string[] = [];
const modelCalls: string[] = [];
vi.mock('./providerChain', () => ({
  generateWithProviderChain: vi.fn(async (_env: unknown, messages: Array<{ content: unknown }>) => {
    modelCalls.push(messages.map(m => String(m.content)).join('\n'));
    return { text: replies.shift() ?? 'تم', provider: 'test', model: 'test' };
  }),
}));

import { runCosmoToolTurn } from './cosmoToolTurn';
import {
  detectWebSearchIntent,
  enforceFileTruth,
  runCosmoTool,
  webSearchFailureText,
  webSearchQueryFromPrompt,
  COSMO_ASK_TOPIC_TEXT,
} from './cosmoTools';
import { cosmoPoolEligible } from './cosmoGateway';

const env = {
  // A readable counter: web search fails closed when its daily cap cannot be
  // read, so the fixture must answer the count and plan reads like Supabase.
  SUPABASE_URL: 'https://x.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
  TAVILY_API_KEY: 'test-key',
} as never;

const supabaseStub = (url: string): Response | null => {
  if (!String(url).includes('x.supabase.co')) return null;
  if (String(url).includes('/rest/v1/users?')) {
    return new Response(JSON.stringify([{ is_premium: false }]), { status: 200, headers: { 'Content-Type': 'application/json' } });
  }
  return new Response('[]', { status: 200, headers: { 'content-range': '0-0/0' } });
};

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

const MASTITIS_CONTENT = '# ملخص التهاب الضرع\n- تعريف: التهاب يصيب ضرع الحيوان ويقلل إنتاج اللبن.\n- الأسباب: بكتيريا تدخل قناة الحلمة مع ضعف النظافة.\n- العلامات: تورم وسخونة وألم وتغير شكل اللبن.\n- التشخيص: فحص الضرع واختبار كاليفورنيا لالتهاب الضرع.\n- الوقاية: نظافة الحلب وتطهير الحلمات قبل الحلب وبعده.';

beforeEach(() => {
  replies.length = 0;
  modelCalls.length = 0;
});
afterEach(() => { vi.unstubAllGlobals(); });

describe('named-topic PDF wins over a stale attachment', () => {
  it('produces a pdf file action with content, never choices about the earlier picture', async () => {
    replies.push(MASTITIS_CONTENT);
    const events: Array<{ cosmo_action?: { type?: string; format?: string; content?: string } }> = [];
    const result = await turn('اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط', {
      attachmentName: 'meat-cover.png',
      attachment: { data: 'aGVsbG8=', mimeType: 'image/png', name: 'meat-cover.png' },
      onEvent: (event: never) => events.push(event),
    });
    expect(result.madeFile).toBe(true);
    expect(result.text).not.toContain('أستخرج أسئلته');
    expect(result.text).not.toContain('الملف يكون عن إيه');
    const action = events.find(e => e.cosmo_action)?.cosmo_action;
    // The shape both clients parse: type file, format pdf, content the card draws from.
    expect(action).toMatchObject({ type: 'file', format: 'pdf' });
    expect(action?.content).toContain('التهاب الضرع');
    // The delivery instruction names the request and tells the model to ignore the stale file.
    expect(modelCalls[0]).toContain('التهاب الضرع');
    expect(modelCalls[0]).toContain('تجاهل أي ملف أو صورة مرفقة من رسالة سابقة');
  });

  it('a specified topic is never re-asked when delivery fails', () => {
    const out = enforceFileTruth(COSMO_ASK_TOPIC_TEXT, false, true, false, 'meat-cover.png', 'اعمل PDF صفحة واحدة فيه ملخص التهاب الضرع في 5 نقط');
    expect(out).not.toContain('الملف يكون عن إيه');
    expect(out).not.toContain('أستخرج أسئلته');
    expect(out).toContain('مش هسألك عنه تاني');
  });

  it('a topicless file request still asks its one question', async () => {
    replies.push(COSMO_ASK_TOPIC_TEXT);
    const result = await turn('اعمل PDF');
    expect(result.madeFile).toBe(false);
    expect(result.text).toBe(COSMO_ASK_TOPIC_TEXT);
  });
});

describe('explicit web search', () => {
  it('is pool-ineligible, so the routes must not read its exclusion as a gateway failure', () => {
    expect(detectWebSearchIntent('ابحث في الويب عن سعر الدولار النهارده وقولي المصدر')).toBe(true);
    expect(cosmoPoolEligible('ابحث في الويب عن سعر الدولار النهارده وقولي المصدر')).toBe(false);
    expect(webSearchQueryFromPrompt('ابحث في الويب عن سعر الدولار النهارده وقولي المصدر')).toBe('سعر الدولار النهارده');
    expect(detectWebSearchIntent('اشرح الخلية')).toBe(false);
  });

  it('runs the real search tool and answers with the source link', async () => {
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      const counted = supabaseStub(url);
      if (counted) return counted;
      if (String(url).includes('api.tavily.com')) {
        return new Response(JSON.stringify({
          results: [{ title: 'سعر الدولار اليوم', url: 'https://example.com/usd-egp', content: 'سعر الدولار مقابل الجنيه اليوم 50 جنيهًا في البنوك.' }],
        }), { status: 200, headers: { 'Content-Type': 'application/json' } });
      }
      return new Response('{}', { status: 200 });
    }));
    replies.push('سعر الدولار النهارده 50 جنيهًا حسب [سعر الدولار اليوم](https://example.com/usd-egp).');
    const result = await turn('ابحث في الويب عن سعر الدولار النهارده وقولي المصدر');
    expect(result.used).toContain('web_search');
    expect(result.text).toContain('50');
    expect(result.text).toContain('https://example.com/usd-egp');
    expect(result.text).not.toContain('مش متاح دلوقتي');
  });

  it('answers from results the client already embedded, without searching twice', async () => {
    const fetchFn = vi.fn(async () => new Response('{}', { status: 200 }));
    vi.stubGlobal('fetch', fetchFn);
    replies.push('السعر 50 جنيهًا.');
    const prompt = 'ابحث في الويب عن سعر الدولار النهارده وقولي المصدر\n\nاستخدم نتائج البحث الحديثة التالية فقط عند الحاجة. اذكر المصادر بروابطها\n\n[1] سعر الدولار اليوم\nURL: https://example.com/usd-egp\nسعر الدولار 50 جنيهًا.';
    const result = await turn(prompt);
    expect(fetchFn).not.toHaveBeenCalledWith(expect.stringContaining('tavily'), expect.anything());
    expect(result.text).toContain('50');
    // The model forgot the link, so the source list is appended deterministically.
    expect(result.text).toContain('المصادر:');
    expect(result.text).toContain('https://example.com/usd-egp');
  });

  it('names the provider cause instead of the generic unavailable line', async () => {
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      const counted = supabaseStub(url);
      if (counted) return counted;
      if (String(url).includes('api.tavily.com')) return new Response('quota', { status: 429 });
      return new Response('{}', { status: 200 });
    }));
    const result = await turn('ابحث في الويب عن سعر الدولار النهارده وقولي المصدر');
    expect(result.toolErrored).toBe(true);
    expect(result.text).toContain('حصة مزود البحث');
    expect(result.text).not.toContain('كوزمو مش متاح دلوقتي');
  });

  it('maps each known search failure to its own Arabic cause', () => {
    expect(webSearchFailureText(new Error('Web search provider failed (401).'))).toContain('رفض مفتاح السيرفر');
    expect(webSearchFailureText(new Error('Web search provider failed (429).'))).toContain('حصة مزود البحث');
    expect(webSearchFailureText(new Error('Web search provider failed (503).'))).toContain('مزود البحث نفسه واقع');
    expect(webSearchFailureText(Object.assign(new Error('aborted'), { name: 'AbortError' }))).toContain('وقت أطول من المسموح');
    expect(webSearchFailureText(new Error('Web search is not configured on the server.'))).toContain('غير مفعّل');
  });

  it('the tool itself returns the named cause on a provider failure', async () => {
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      const counted = supabaseStub(url);
      if (counted) return counted;
      if (String(url).includes('api.tavily.com')) return new Response('down', { status: 503 });
      return new Response('[]', { status: 200, headers: { 'content-range': '0-0/0' } });
    }));
    const out = await runCosmoTool(
      { name: 'web_search', args: { query: 'سعر الدولار' } },
      { env, request: new Request('https://worker.example'), userId: 'u1', isGuest: false },
    );
    expect(out.ok).toBe(false);
    expect(out.result).toContain('مزود البحث نفسه واقع');
  });
});
