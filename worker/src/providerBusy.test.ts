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
  it('rethrows a failure that is not about pace, without asking another provider', async () => {
    const env: any = {};
    await expect(generateSectionText(env, [{ role: 'user', content: 'hi' }])).rejects.toThrow(/Cerebras is unavailable/);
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
