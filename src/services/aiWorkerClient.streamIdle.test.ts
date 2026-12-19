// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({
  fetchWithAuth: vi.fn(),
}));

vi.mock('../lib/origin', () => ({ getApiUrl: (path: string) => `https://worker.test${path}` }));
vi.mock('../lib/authFetch', () => ({ fetchWithAuth: mocks.fetchWithAuth }));
vi.mock('../lib/supabaseClient', () => ({
  supabase: { auth: { getSession: vi.fn() }, storage: { from: vi.fn() } },
}));

import { askAIStream } from './aiWorkerClient';

const encoder = new TextEncoder();
const sse = (payload: unknown) => encoder.encode(`data: ${JSON.stringify(payload)}\n\n`);

describe('askAIStream deadlines', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    mocks.fetchWithAuth.mockReset();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('gives up on a connection that never sends a byte, and does not start the fallback', async () => {
    // Headers never arrive: exactly the shape of a provider that is still thinking when the clock runs out.
    mocks.fetchWithAuth.mockImplementation((_url: string, init: RequestInit) => new Promise((_resolve, reject) => {
      init.signal?.addEventListener('abort', () => reject(new DOMException('signal is aborted without reason', 'AbortError')));
    }));

    const pending = askAIStream('سؤال', {}, () => {});
    const settled = pending.catch((error: unknown) => error);
    await vi.advanceTimersByTimeAsync(61_000);
    const error = await settled;

    expect((error as Error).name).toBe('AbortError');
    // One request, not two: the fallback cannot win against the server's own provider timeout.
    expect(mocks.fetchWithAuth).toHaveBeenCalledTimes(1);
  });

  it('keeps waiting while keepalives arrive, and answers long after the old total budget', async () => {
    let stream: ReadableStreamDefaultController<Uint8Array>;
    const body = new ReadableStream<Uint8Array>({ start(controller) { stream = controller; } });
    mocks.fetchWithAuth.mockResolvedValue(new Response(body, {
      status: 200,
      headers: { 'Content-Type': 'text/event-stream' },
    }));

    const pending = askAIStream('سؤال', {}, () => {});

    // Three keepalives 30s apart, then the answer at 100s: well past the 60s the old timer allowed.
    for (let i = 0; i < 3; i += 1) {
      await vi.advanceTimersByTimeAsync(30_000);
      stream!.enqueue(encoder.encode(': keepalive\n\n'));
      await vi.advanceTimersByTimeAsync(0);
    }
    await vi.advanceTimersByTimeAsync(10_000);
    stream!.enqueue(sse({ choices: [{ delta: { content: 'الإجابة' } }] }));
    stream!.enqueue(encoder.encode('data: [DONE]\n\n'));
    await vi.advanceTimersByTimeAsync(0);
    stream!.close();

    await expect(pending).resolves.toEqual({ text: 'الإجابة' });
  });
});
