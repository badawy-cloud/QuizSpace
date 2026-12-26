/**
 * The promise he caught: Cosmo said «حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.» and then nothing happened,
 * because the model wrote the promise as prose and never called the tool. The same shape came up one turn earlier,
 * where it announced it had started generating a quiz and no generation was ever started.
 *
 * These tests pin both halves of the fix: the request he actually types must reach the real generation path, and a
 * reply that promises work the turn did not do must be recovered or replaced, never delivered as the whole answer.
 */
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const replies: string[] = [];
vi.mock('./providerChain', () => ({
  generateWithProviderChain: vi.fn(async () => ({ text: replies.shift() ?? '', provider: 'test', model: 'test' })),
}));

import {
  COSMO_PROMISE_FAILED_TEXT,
  detectQuizIntent,
  promisesWorkWithoutActing,
  recoverUnkeptPromise,
} from './cosmoTools';
import { generateWithProviderChain } from './providerChain';

const env = {
  SUPABASE_URL: 'https://smoke.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'service',
  SUPABASE_ANON_KEY: 'anon',
  TAVILY_API_KEY: '',
} as any;

const ctx = {
  env,
  request: new Request('https://worker.example/api/ai/chat', { headers: { Authorization: 'Bearer smoke' } }),
  userId: 'smoke-user',
  isGuest: false,
  requestText: 'عاوز اختبار في المنصه ب اسم physiology',
} as any;

const work = [{ role: 'user', content: 'عاوز اختبار في المنصه ب اسم physiology' }];
const toolCall = (name: string, args: unknown) => `<tool_call>${JSON.stringify({ name, args })}</tool_call>`;

beforeEach(() => {
  replies.length = 0;
  vi.mocked(generateWithProviderChain).mockClear();
  vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify([
    { id: '11111111-2222-3333-4444-555555555555', title: 'Physiology summer bank', category: 'أحياء' },
  ]), { status: 200, headers: { 'Content-Type': 'application/json' } })));
});

describe('the way he asks for a quiz', () => {
  it('reads «عاوز اختبار في المنصه ب اسم physiology» as a request, not as small talk', () => {
    const intent = detectQuizIntent('عاوز اختبار في المنصه ب اسم physiology');
    expect(intent).not.toBeNull();
    // The name he gave is the subject; the whole sentence with the ask inside it is not.
    expect(intent?.topic).toBe('physiology');
    expect(intent?.mode).toBe('generate');
  });

  it('still reads the make-verbs it always read', () => {
    expect(detectQuizIntent('اعملي اختبار ١٠ اسئلة عن الفسيولوجي')).not.toBeNull();
    expect(detectQuizIntent('عايز 5 اسئلة كويز عن التاريخ')).not.toBeNull();
  });

  it('does not build a quiz out of a question about quizzes', () => {
    expect(detectQuizIntent('عاوز أعرف حاجة عن الاختبار')).toBeNull();
    expect(detectQuizIntent('ايه الفرق بين اختبار وتقييم')).toBeNull();
    expect(detectQuizIntent('الاختبار كان صعب النهاردة')).toBeNull();
    expect(detectQuizIntent('عندي اختبار بكرة')).toBeNull();
    expect(detectQuizIntent('اشرحلي ازاي أحل سؤال في الامتحان')).toBeNull();
    // Wants something done to an existing quiz, not a new one.
    expect(detectQuizIntent('عاوز أعدل الاختبار اللي عملته امبارح')).toBeNull();
    expect(detectQuizIntent('عايز أحذف اختبار physiology')).toBeNull();
    expect(detectQuizIntent('عاوز أفتح الاختبار ده')).toBeNull();
  });
});

describe('a promise with nothing behind it', () => {
  it('flags the exact reply that left him waiting', () => {
    expect(promisesWorkWithoutActing('حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.')).toBe(true);
  });

  it('accepts the same words once the search really ran', () => {
    expect(promisesWorkWithoutActing('حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.', {
      tools: ['search_my_quizzes'],
    })).toBe(false);
  });

  it('flags a quiz it says it started when no generation was started', () => {
    const claimed = 'تمام! بدأت عملية توليد الاختبار في موضوع physiology، وهيظهر هنا في المحادثة أول ما تخلص.';
    expect(promisesWorkWithoutActing(claimed)).toBe(true);
    expect(promisesWorkWithoutActing(claimed, { actions: ['generate_quiz'] })).toBe(false);
  });

  it('flags a quiz it says it opened when nothing was opened', () => {
    const claimed = 'لقيته! فتحت ليك اختبار Physiology summer bank في المنصة، تقدّر تبدأ فيه دلوقتي.';
    expect(promisesWorkWithoutActing(claimed, { tools: ['search_my_quizzes'] })).toBe(true);
    expect(promisesWorkWithoutActing(claimed, { tools: ['search_my_quizzes'], actions: ['quiz'] })).toBe(false);
  });

  it('flags the English promise too', () => {
    expect(promisesWorkWithoutActing('One moment, let me look that up for you.')).toBe(true);
  });

  it('leaves ordinary answers alone', () => {
    expect(promisesWorkWithoutActing('الاختبار موجود في صفحة اختباراتي، اضغط عليه وهيفتح.')).toBe(false);
    expect(promisesWorkWithoutActing('اختبار physiology فيه 50 سؤالًا عن الفسيولوجي.')).toBe(false);
    expect(promisesWorkWithoutActing('معلش، مش قادر أفتح الاختبار ده من هنا.')).toBe(false);
    expect(promisesWorkWithoutActing('عدد الأسئلة اللي طلبتها 20 سؤالًا.')).toBe(false);
  });
});

describe('recovering the promise', () => {
  it('runs the tool the model only talked about, and answers from its result', async () => {
    replies.push(
      toolCall('search_my_quizzes', { query: 'physiology' }),
      'لقيت اختبار اسمه Physiology summer bank في اختباراتك.',
    );
    const recovered = await recoverUnkeptPromise(
      env,
      work,
      'حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.',
      ctx,
      {},
      {},
    );
    expect(recovered?.tool).toBe('search_my_quizzes');
    expect(recovered?.text).toContain('Physiology summer bank');
    // The tool really ran: one model round for the call, one to answer with the result.
    expect(vi.mocked(generateWithProviderChain)).toHaveBeenCalledTimes(2);
  });

  it('never delivers a second promise: an unkept promise becomes the honest line', async () => {
    replies.push('هدوّر تاني وأقولك. لحظة واحدة.');
    const recovered = await recoverUnkeptPromise(
      env,
      work,
      'حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.',
      ctx,
      {},
      {},
    );
    expect(recovered?.text).toBe(COSMO_PROMISE_FAILED_TEXT);
  });

  it('keeps an honest "I cannot do this here" answer as it is', async () => {
    replies.push('معلش، مش قادر أفتح الاختبار ده من هنا.');
    const recovered = await recoverUnkeptPromise(
      env,
      work,
      'حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.',
      ctx,
      {},
      {},
    );
    expect(recovered?.text).toBe('معلش، مش قادر أفتح الاختبار ده من هنا.');
  });

  it('shows a failure instead of silence when the retry breaks', async () => {
    vi.mocked(generateWithProviderChain).mockRejectedValueOnce(new Error('provider down'));
    const recovered = await recoverUnkeptPromise(
      env,
      work,
      'حاضر، هدوّر على الاختبار ده في المنصة. لحظة واحدة.',
      ctx,
      {},
      {},
    );
    expect(recovered?.text).toBe(COSMO_PROMISE_FAILED_TEXT);
  });

  it('does not touch an answer that promised nothing', async () => {
    const recovered = await recoverUnkeptPromise(env, work, 'الاختبار موجود في صفحة اختباراتك.', ctx, {}, {});
    expect(recovered).toBeNull();
    expect(vi.mocked(generateWithProviderChain)).not.toHaveBeenCalled();
  });
});

describe('both chat doors run the recovery', () => {
  it('wires it into /api/ai/chat and /api/ai/chat/stream, only when nothing was done', () => {
    const source = readFileSync(resolve(process.cwd(), 'worker/src/routes/aiRoutes.ts'), 'utf8');
    const chatStart = source.indexOf("if (path === '/api/ai/chat')");
    const streamStart = source.indexOf("if (path === '/api/ai/chat/stream')");
    expect(chatStart).toBeGreaterThan(-1);
    expect(streamStart).toBeGreaterThan(chatStart);
    const chat = source.slice(chatStart, streamStart);
    const stream = source.slice(streamStart);
    // The app streams text-only messages and falls back to the POST route; the web uses both doors too, so a promise
    // left unkept on one of them is still a promise left unkept.
    // Both doors now run the SAME turn: the recovery used to be written twice, once per route, and a route
    // that forgot it was one edit away from promising into the void.
    expect(chat).toContain('runCosmoToolTurn(');
    expect(stream).toContain('runCosmoToolTurn(');
    const turn = readFileSync(resolve(process.cwd(), 'worker/src/cosmoToolTurn.ts'), 'utf8');
    expect(turn).toContain('recoverUnkeptPromise(');
    expect(turn).toContain('!madeFile && !startedQuiz');
  });
});

describe('claiming an open that never happened', () => {
  it('flags «تم فتح اختبار ...» with nothing opened', () => {
    const claimed = 'تم فتح اختبار Physiology summer bank دلوقتي. تقدر تبدأ تحل فيه، ولو محتاج مساعدة في أي سؤال أنا موجود!';
    expect(promisesWorkWithoutActing(claimed)).toBe(true);
  });

  it('flags it even when open_quiz ran and failed, because nothing opened', () => {
    const claimed = 'تم فتح اختبار Physiology summer bank دلوقتي.';
    expect(promisesWorkWithoutActing(claimed, { tools: ['open_quiz'] })).toBe(true);
  });

  it('accepts it once the quiz action was really sent', () => {
    const claimed = 'تم فتح اختبار Physiology summer bank دلوقتي.';
    expect(promisesWorkWithoutActing(claimed, { tools: ['open_quiz'], actions: ['quiz'] })).toBe(false);
  });

  it('flags the passive form he saw on screen too', () => {
    expect(promisesWorkWithoutActing('الاختبار اتفتح على شاشتك دلوقتي، وهتلاقي زر «ابدأ الاختبار» في نص الصفحة.')).toBe(true);
    expect(promisesWorkWithoutActing('الاختبار اتفتح على شاشتك دلوقتي.', { actions: ['quiz'] })).toBe(false);
  });

  it('flags a page it says it opened with no navigation sent', () => {
    expect(promisesWorkWithoutActing('فتحت لك صفحة اختباراتي.')).toBe(true);
    expect(promisesWorkWithoutActing('فتحت لك صفحة اختباراتي.', { actions: ['navigate'] })).toBe(false);
  });
});
