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

import { generateQuizFromFileStreaming } from './aiWorkerClient';

describe('generateQuizFromFileStreaming first bytes', () => {
  beforeEach(() => { vi.useRealTimers(); mocks.fetchWithAuth.mockReset(); });

  it('surfaces a misrouted HTML response instead of an instant generic error', async () => {
    mocks.fetchWithAuth.mockResolvedValue(new Response('<!doctype html><html></html>', {
      status: 200, headers: { 'Content-Type': 'text/html; charset=utf-8' },
    }));
    await expect(generateQuizFromFileStreaming('AA==', 'application/pdf', undefined, undefined, 'generate', 5))
      .rejects.toThrow(/مسار الخدمة مش واصل/);
  });

  it('surfaces the JSON gate refusal verbatim', async () => {
    mocks.fetchWithAuth.mockResolvedValue(Response.json(
      { error: 'وصلت للحد اليومي لإنشاء الاختبارات.' }, { status: 429 },
    ));
    await expect(generateQuizFromFileStreaming('AA==', 'application/pdf', undefined, undefined, 'generate', 5))
      .rejects.toThrow(/للحد اليومي/);
  });

  it('parses events split across chunks with CRLF and comment keepalives', async () => {
    const quiz = { title: 'T', description: 'D', questions: [{ text: 'Q' }] };
    const wire = `: generate-file x\r\n\r\ndata: {"type":"init","percentage":5}\r\n\r\ndata: ${JSON.stringify({ type: 'complete', percentage: 100, quiz })}\r\n\r\n`;
    const bytes = encoder.encode(wire);
    const body = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(bytes.subarray(0, 17));
        controller.enqueue(bytes.subarray(17, 61));
        controller.enqueue(bytes.subarray(61));
        controller.close();
      },
    });
    mocks.fetchWithAuth.mockResolvedValue(new Response(body, {
      status: 200, headers: { 'Content-Type': 'text/event-stream; charset=utf-8' },
    }));
    const progress: string[] = [];
    const result = await generateQuizFromFileStreaming('AA==', 'application/pdf', undefined,
      e => progress.push(e.type), 'generate', 5);
    expect(result.questions).toHaveLength(1);
    expect(progress).toEqual(['init', 'init', 'complete']); // client init + server init
  });
});
