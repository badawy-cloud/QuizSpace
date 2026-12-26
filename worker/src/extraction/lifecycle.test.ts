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
