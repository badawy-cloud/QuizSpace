import { afterEach, describe, expect, it, vi } from 'vitest';
import { generateSectionText, isProviderBusy, providerRetryAfterMs, streamProviderText } from './providerChain';

describe('isProviderBusy', () => {
  it('treats a 429 as busy, not as a broken reply', () => {
    const error = Object.assign(new Error('cerebras gpt-oss-120b failed (429)'), { status: 429, retryAfterMs: 12_000 });
    expect(isProviderBusy(error)).toBe(true);
    expect(providerRetryAfterMs(error)).toBe(12_000);
  });

  it('treats a schema failure as not busy', () => {
    expect(isProviderBusy(new Error('the reply had 3 problems: option 2 has no answer mark'))).toBe(false);
  });

  it('reads a 503 from the message when the status is not attached', () => {
    expect(isProviderBusy(new Error('groq openai/gpt-oss-120b failed (503)'))).toBe(true);
  });

  it('treats our own deadline abort as busy, so the section falls through instead of dying', () => {
    const abort = new Error('This operation was aborted');
    abort.name = 'AbortError';
    expect(isProviderBusy(abort)).toBe(true);
  });

  it('has no retry-after when the provider sent none', () => {
    expect(providerRetryAfterMs(new Error('x'))).toBeUndefined();
  });
});

describe('generateSectionText', () => {
  it('takes the same chain as every other text call: Inception first', async () => {
    // The composer used to call Cerebras ahead of the chain. It now starts where every text call
    // starts, so the first request goes to Inception.
    const calls: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      calls.push(String(url));
      return new Response(JSON.stringify({ choices: [{ message: { content: '{"a":1}' } }] }), { status: 200 });
    }));
    const env: any = { INCEPTION_API_KEY: 'i', XKIRO_API_KEY: 'x' };
    const answer = await generateSectionText(env, [{ role: 'user', content: 'hi' }]);
    expect(answer.provider).toBe('inception');
    expect(calls[0]).toContain('inceptionlabs');
    vi.unstubAllGlobals();
  });

  it('says plainly when no provider is configured at all', async () => {
    await expect(generateSectionText({} as any, [{ role: 'user', content: 'hi' }])).rejects.toThrow(/No AI provider is configured/);
  });
});

describe('streamProviderText end of stream', () => {
  afterEach(() => { vi.unstubAllGlobals(); });

  it('keeps the final delta when the provider closes without a trailing newline', async () => {
    const encoder = new TextEncoder();
    const first = encoder.encode('data: {"choices":[{"delta":{"content":"خطوة "}}]}\n\n');
    // Second event has no trailing newline and its last Arabic character is
    // split across two reads, so both the line and the decoder need flushing.
    const second = encoder.encode('data: {"choices":[{"delta":{"content":"أخيرة"}}]}');
    const body = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(first);
        controller.enqueue(second.subarray(0, second.length - 1));
        controller.enqueue(second.subarray(second.length - 1));
        controller.close();
      },
    });
    vi.stubGlobal('fetch', vi.fn(async () => new Response(body, { status: 200 })));
    const deltas: string[] = [];
    const env = { GROQ_API_KEY: 'test-key', SUPABASE_URL: 'https://placeholder.supabase.co', SUPABASE_ANON_KEY: 'anon', ALLOWED_ORIGIN: 'https://quiz-space.live' } as never;
    await streamProviderText(env, [{ role: 'user', content: 'hi' }], {}, delta => deltas.push(delta), 'groq');
    expect(deltas.join('')).toBe('خطوة أخيرة');
  });
});
