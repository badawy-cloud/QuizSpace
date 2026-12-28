import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  callAiWithParallelAnswerReviewFallback,
  validateAnswerReviewResponse,
  type Env,
} from './index';

const env = {
  GROQ_API_KEY: 'test-key',
  DEEPSEEK_API_KEY: 'test-key',
  SUPABASE_URL: 'https://placeholder.supabase.co',
  SUPABASE_ANON_KEY: 'test-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
  EXTRACTION_JOBS: { send: vi.fn(async () => undefined) },
} as unknown as Env;

const validResponse = (questionIndex = 1) => JSON.stringify({
  answers: [{ questionIndex, correctIndex: 2 }],
});

function providerResponse(content: string): Response {
  return new Response(JSON.stringify({ choices: [{ message: { content } }] }), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
}

afterEach(() => {
  vi.restoreAllMocks();
});

describe('answer review protocol', () => {
  it('accepts a compact complete response and rejects an empty response', () => {
    expect(validateAnswerReviewResponse(validResponse(), 1, 'test-model')).toContain('"answers"');
    expect(() => validateAnswerReviewResponse('{"answers":[]}', 1, 'test-model')).toThrow();
  });

  it('accepts a non-empty partial response when explicitly enabled', () => {
    const partial = JSON.stringify({ answers: [{ questionIndex: 2, correctIndex: 1 }] });
    expect(validateAnswerReviewResponse(partial, 6, 'test-model', { allowPartial: true })).toContain('"questionIndex":2');
    expect(() => validateAnswerReviewResponse(partial, 6, 'test-model')).toThrow();
  });

  it('rejects answer indexes outside the requested batch', () => {
    expect(() => validateAnswerReviewResponse(JSON.stringify({ answers: [{ questionIndex: 7, correctIndex: 0 }] }), 6, 'test-model', { allowPartial: true })).toThrow();
  });

  it('finds the valid JSON after an incomplete reasoning object', () => {
    const response = 'Reasoning note: {\"step\":1}\nFinal: ' + validResponse();
    expect(validateAnswerReviewResponse(response, 1, 'test-model')).toContain('\"answers\"');
  });

  it('rejects a malformed answer-review response from the only text provider', async () => {
    const models: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (_input: RequestInfo | URL, init?: RequestInit) => {
      const payload = JSON.parse(String(init?.body || '{}')) as { model?: string };
      models.push(String(payload.model));
      return providerResponse('{"answers":[]}');
    }));

    await expect(callAiWithParallelAnswerReviewFallback(
      env,
      [{ role: 'user', content: 'review' }],
      ['openai/gpt-oss-120b'],
      { expectedAnswerCount: 1, timeoutMs: 500, response_format: { type: 'json_object' }, allowPartial: true },
    )).rejects.toThrow();

    expect(models).toEqual(['openai/gpt-oss-120b']);
  });

  it('rejects when every provider response is incomplete', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => providerResponse('{"answers":[]}')));

    await expect(callAiWithParallelAnswerReviewFallback(
      env,
      [{ role: 'user', content: 'review' }],
      ['model-a', 'model-b', 'model-c'],
      { expectedAnswerCount: 1, timeoutMs: 500, response_format: { type: 'json_object' }, allowPartial: true },
    )).rejects.toThrow();
  });
});
