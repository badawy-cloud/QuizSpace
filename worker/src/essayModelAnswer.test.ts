import { describe, expect, it, vi, afterEach } from 'vitest';
import { resolveEssayModelAnswer } from './essayModelAnswer';

const env = {
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  SUPABASE_SERVICE_ROLE_KEY: 'service-role-key',
} as any;

afterEach(() => { vi.unstubAllGlobals(); });

describe('resolveEssayModelAnswer', () => {
  it('reads the stored answer with the service role, never with the caller session', async () => {
    const fetchMock = vi.fn(async () => new Response(JSON.stringify('تنظيم المياه وتوليد الكهرباء'), { status: 200 }));
    vi.stubGlobal('fetch', fetchMock);
    const answer = await resolveEssayModelAnswer(env, 'quiz-1', 'اشرح وظائف السد.');
    expect(answer).toBe('تنظيم المياه وتوليد الكهرباء');
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe('https://example.supabase.co/rest/v1/rpc/essay_model_answer');
    expect((init.headers as Record<string, string>).Authorization).toBe('Bearer service-role-key');
    expect(JSON.parse(String(init.body))).toEqual({ p_quiz_id: 'quiz-1', p_question_text: 'اشرح وظائف السد.' });
  });

  it('returns nothing when the quiz stores no model answer', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify(null), { status: 200 })));
    expect(await resolveEssayModelAnswer(env, 'quiz-1', 'سؤال')).toBe('');
  });

  it('returns nothing when the lookup fails, so grading falls back instead of inventing a key', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('nope', { status: 500 })));
    expect(await resolveEssayModelAnswer(env, 'quiz-1', 'سؤال')).toBe('');
    vi.stubGlobal('fetch', vi.fn(async () => { throw new Error('offline'); }));
    expect(await resolveEssayModelAnswer(env, 'quiz-1', 'سؤال')).toBe('');
  });

  it('returns nothing without a service role key rather than asking the anon key', async () => {
    const fetchMock = vi.fn(async () => new Response(JSON.stringify('x'), { status: 200 }));
    vi.stubGlobal('fetch', fetchMock);
    expect(await resolveEssayModelAnswer({ ...env, SUPABASE_SERVICE_ROLE_KEY: undefined } as any, 'q', 'س')).toBe('');
    expect(fetchMock).not.toHaveBeenCalled();
  });
});
