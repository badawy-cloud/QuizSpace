import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanMessage, createOrGetExtractionJob } from './lifecycle';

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

describe('createOrGetExtractionJob when the insert is refused', () => {
  afterEach(() => vi.unstubAllGlobals());
  const env = { SUPABASE_URL: 'https://project.supabase.co', SUPABASE_ANON_KEY: 'anon-key', SUPABASE_SERVICE_ROLE_KEY: 'service-key' } as never;
  const input = { idempotencyKey: 'attempt-key-0001', fileStoragePath: 'u1/file.pdf', mimeType: 'application/pdf', extractionMode: 'questions' } as never;

  const stub = (create: Response, refetchBody = '[]') => {
    const calls: string[] = [];
    let gets = 0;
    vi.stubGlobal('fetch', async (url: string, init?: RequestInit) => {
      const method = init?.method ?? 'GET';
      calls.push(`${method} ${url}`);
      if (method === 'POST') return create;
      gets += 1;
      return new Response(gets === 1 ? '[]' : refetchBody, { status: 200 });
    });
    return calls;
  };

  it('reports a foreign key refusal as a failure, not as a duplicate', async () => {
    const calls = stub(new Response(JSON.stringify({
      code: '23503',
      message: 'insert or update on table "extraction_jobs" violates foreign key constraint "extraction_jobs_user_id_fkey"',
    }), { status: 409 }));
    const error = await createOrGetExtractionJob(env, 'Bearer t', 'uid-1', input).catch((thrown: Error) => thrown);
    expect(error).toBeInstanceOf(Error);
    expect((error as Error).message).toMatch(/23503/);
    expect((error as Error).message).toMatch(/extraction_jobs_user_id_fkey/);
    // One lookup and one create, and no idempotency re-fetch: there is no row to find.
    expect(calls.filter(c => c.startsWith('GET')).length).toBe(1);
    expect(calls.filter(c => c.startsWith('POST')).length).toBe(1);
  });

  it('still treats a real unique violation as a duplicate and returns the row that won', async () => {
    stub(new Response(JSON.stringify({ code: '23505', message: 'duplicate key value violates unique constraint' }), { status: 409 }), JSON.stringify([{ id: 'job-1', status: 'pending' }]));
    await expect(createOrGetExtractionJob(env, 'Bearer t', 'uid-1', input)).resolves.toMatchObject({ id: 'job-1' });
  });

  it('says a duplicate was reported but no row exists, instead of pretending the row is there', async () => {
    stub(new Response(JSON.stringify({ code: '23505', message: 'duplicate key value violates unique constraint' }), { status: 409 }));
    await expect(createOrGetExtractionJob(env, 'Bearer t', 'uid-1', input)).rejects.toThrow(/no job with that idempotency key exists/);
  });
});

describe('generate heartbeat + lease persistence (stuck at 55%)', () => {
  afterEach(() => vi.unstubAllGlobals());
  it('55% is agent start and the heartbeat walks it forward, never backward', async () => {
    const { generateHeartbeatPercentage, generateJobBudgetMs } = await import('./lifecycle');
    expect(generateHeartbeatPercentage(55, 'agent', 0, 170_000)).toBe(55);
    expect(generateHeartbeatPercentage(55, 'agent', 85_000, 170_000)).toBeGreaterThan(55);
    expect(generateHeartbeatPercentage(90, 'agent', 1_000, 170_000)).toBe(90);
    expect(generateHeartbeatPercentage(55, 'agent', 999_000, 170_000)).toBe(94);
    expect(generateJobBudgetMs(5)).toBe(170_000);
    expect(generateJobBudgetMs(20)).toBe(340_000);
  });
  it('updateClaimedJob reports zero-row token mismatch as lease lost', async () => {
    const { updateClaimedJob } = await import('./lifecycle');
    const env = { SUPABASE_URL: 'https://project.supabase.co', SUPABASE_ANON_KEY: 'anon', SUPABASE_SERVICE_ROLE_KEY: 'svc' } as never;
    vi.stubGlobal('fetch', async () => new Response('[]', { status: 200 }));
    await expect(updateClaimedJob(env, 'Bearer x', 'job-1', 'tok', { status: 'complete' })).resolves.toBe(false);
    vi.stubGlobal('fetch', async () => new Response('[{"id":"job-1"}]', { status: 200 }));
    await expect(updateClaimedJob(env, 'Bearer x', 'job-1', 'tok', { status: 'complete' })).resolves.toBe(true);
  });
});

describe('B5TF: five true/false from material validate exactly', () => {
  it('accepts 5 declarative TF statements with marked answers', async () => {
    const { validateGeneratedRows } = await import('./gatewayGenerate');
    const material = 'Fiscal policy uses government spending and taxation. Expansionary policy raises aggregate demand. Contractionary policy curbs inflation. Deficit spending can crowd out private investment. Monetary policy controls money supply.';
    const rows = [
      ['Fiscal policy uses government spending and taxation.', 'True'],
      ['Expansionary fiscal policy reduces aggregate demand.', 'False'],
      ['Contractionary fiscal policy can curb inflation.', 'True'],
      ['Deficit spending never affects private investment.', 'False'],
      ['Monetary policy controls the money supply.', 'True'],
    ].map(([text, correctAnswer], i) => ({
      number: i + 1, text, type: 'tf', options: ['True', 'False'],
      correctIndex: correctAnswer === 'True' ? 0 : 1, correctAnswer,
      explanation: `The material supports this marked answer for statement ${i + 1} directly.`,
    }));
    const result = validateGeneratedRows({ title: 'Fiscal', description: 'Generated', questions: rows },
      { count: 5, allowedTypes: ['tf'], material });
    expect(result.questions).toHaveLength(5);
    expect(result.questions.every(q => q.type === 'tf' && q.options.length === 2)).toBe(true);
    expect(result.dropped).toBe(0);
  });
});
