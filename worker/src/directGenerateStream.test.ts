import { describe, expect, it, vi } from 'vitest';
import { handleDirectGenerateStream } from './directGenerateStream';
import { generationFailedError } from './extraction/fileJobErrors';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_ANON_KEY: 'anon' } as any;
const b64 = Buffer.from('%PDF-fake').toString('base64');

function fakeResult(count: number, types: string[]) {
  return {
    title: 'T', description: 'D', provider: 'cosmo-gateway/agent-pool', chunks: 2,
    timings: { readMs: 1, ocrMs: 0, agentMs: 1, totalMs: 2, pages: 3, materialChars: 9000 },
    questions: Array.from({ length: count }, (_, i) => ({
      number: i + 1, text: `Q${i + 1}`, type: types[i % types.length],
      options: types[i % types.length] === 'tf' ? ['True', 'False'] : [],
      correctIndex: 0, correctAnswer: 'True', explanation: 'because',
    })),
  } as any;
}

async function readEvents(response: Response) {
  const text = await response.text();
  return text.split('\n').filter(l => l.startsWith('data:')).map(l => JSON.parse(l.slice(5)));
}

describe('direct generate stream (no extraction_jobs)', () => {
  it('B5TF: returns exactly 5 TF in the same response and logs success', async () => {
    const log = vi.fn(async () => undefined);
    const generate = vi.fn(async (_bytes: any, job: any, _env: any, onProgress: any) => {
      expect(job.requested_question_count).toBe(5);
      expect(job.extraction_mode).toBe('generate');
      await onProgress(0, 1, 0, 'agent');
      return fakeResult(5, ['tf']);
    });
    const response = handleDirectGenerateStream(
      { fileBase64: b64, mimeType: 'application/pdf', amount: 5, sourceFileName: 'Sections.pdf' },
      env, 'user-1', 'Bearer x', 'https://www.quiz-space.live',
      { generate: generate as any, log: log as any },
    );
    const events = await readEvents(response);
    const complete = events.find(e => e.type === 'complete');
    expect(complete.quiz.questions).toHaveLength(5);
    expect(complete.quiz.questions.every((q: any) => q.type === 'tf')).toBe(true);
    expect(log).toHaveBeenCalledWith(env, 'Bearer x', expect.objectContaining({
      operation: 'generate_questions', provider: 'cosmo-gateway', model: 'agent-pool', status: 'success', kept: 5,
    }));
  });

  it('C20: returns 20 TF+essay and logs success', async () => {
    const log = vi.fn(async () => undefined);
    const generate = vi.fn(async () => fakeResult(20, ['tf', 'essay']));
    const response = handleDirectGenerateStream(
      { fileBase64: b64, mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', amount: 20 },
      env, 'user-1', 'Bearer x', '', { generate: generate as any, log: log as any },
    );
    const events = await readEvents(response);
    const questions = events.find(e => e.type === 'complete').quiz.questions;
    expect(questions).toHaveLength(20);
    expect(questions.filter((q: any) => q.type === 'tf')).toHaveLength(10);
    expect(questions.filter((q: any) => q.type === 'essay')).toHaveLength(10);
    expect(log).toHaveBeenCalledWith(env, 'Bearer x', expect.objectContaining({ status: 'success', kept: 20 }));
  });

  it('temp storage: downloads the uploaded file, sends it to the agent, deletes it after', async () => {
    const log = vi.fn(async () => undefined);
    const download = vi.fn(async () => new Uint8Array([37, 80, 68, 70]));
    const remove = vi.fn(async () => undefined);
    const generate = vi.fn(async (bytes: any) => { expect(bytes).toEqual(new Uint8Array([37, 80, 68, 70])); return fakeResult(5, ['tf']); });
    const response = handleDirectGenerateStream(
      { fileStoragePath: 'user-1/abc/Sections.pdf', mimeType: 'application/pdf', amount: 5 },
      env, 'user-1', 'Bearer x', '', { generate: generate as any, log: log as any, download: download as any, remove: remove as any },
    );
    const events = await readEvents(response);
    expect(events.find(e => e.type === 'complete').quiz.questions).toHaveLength(5);
    expect(download).toHaveBeenCalledWith(env, 'Bearer x', 'user-1/abc/Sections.pdf', 'user-1');
    expect(remove).toHaveBeenCalledWith(env, 'Bearer x', 'user-1/abc/Sections.pdf');
  });

  it('temp download failure falls back to the backup base64 copy in the same request', async () => {
    const log = vi.fn(async () => undefined);
    const download = vi.fn(async () => { throw new Error('Source download failed: 400'); });
    const remove = vi.fn(async () => undefined);
    const generate = vi.fn(async (bytes: any) => {
      expect(String.fromCharCode(...bytes.subarray(0, 5))).toBe('%PDF-');
      return fakeResult(5, ['mcq']);
    });
    const response = handleDirectGenerateStream(
      { fileStoragePath: 'user-1/abc/Economics.pdf', fileBase64: b64, mimeType: 'application/pdf', amount: 5 },
      env, 'user-1', 'Bearer <redacted>', '', { generate: generate as any, log: log as any, download: download as any, remove: remove as any },
    );
    const events = await readEvents(response);
    expect(events.find(e => e.type === 'complete').quiz.questions).toHaveLength(5);
    expect(log).toHaveBeenCalledWith(env, 'Bearer <redacted>', expect.objectContaining({
      status: 'success', error_message: expect.stringContaining('base64-fallback'),
    }));
  });

  it('cross-user temp path is never deleted (cleanup runs with the service credential)', async () => {
    const log = vi.fn(async () => undefined);
    const download = vi.fn(async () => { throw new Error('Invalid file storage path.'); });
    const remove = vi.fn(async () => undefined);
    const generate = vi.fn(async () => fakeResult(5, ['mcq']));
    const response = handleDirectGenerateStream(
      { fileStoragePath: 'victim-9/abc/Sections.pdf', fileBase64: b64, mimeType: 'application/pdf', amount: 5 },
      env, 'user-1', 'Bearer x', '', { generate: generate as any, log: log as any, download: download as any, remove: remove as any },
    );
    const events = await readEvents(response);
    expect(events.find(e => e.type === 'complete').quiz.questions).toHaveLength(5);
    expect(remove).not.toHaveBeenCalled();
  });

  it('incomplete count fails honestly in ONE attempt (whole-file retry killed the isolate on subrequests)', async () => {
    const log = vi.fn(async () => undefined);
    let calls = 0;
    const generate = vi.fn(async () => {
      calls += 1;
      throw generationFailedError('generation returned 3 valid questions of 5 requested after top-up');
    });
    const response = handleDirectGenerateStream(
      { fileBase64: b64, mimeType: 'application/pdf', amount: 5 },
      env, 'user-1', 'Bearer test-token', '', { generate: generate as any, log: log as any },
    );
    const events = await readEvents(response);
    expect(events.find(e => e.type === 'error')).toBeTruthy();
    expect(calls).toBe(1);
    expect(log).toHaveBeenCalledWith(env, 'Bearer test-token', expect.objectContaining({ status: 'error', error_message: expect.stringContaining('3 valid questions of 5') }));
  });

  it('failure: Arabic error event and an admin log row, never silent', async () => {
    const log = vi.fn(async () => undefined);
    const generate = vi.fn(async () => { throw generationFailedError('agent returned 0 of 5'); });
    const response = handleDirectGenerateStream(
      { fileBase64: b64, mimeType: 'application/pdf', amount: 5 },
      env, 'user-1', 'Bearer x', '', { generate: generate as any, log: log as any },
    );
    const events = await readEvents(response);
    const error = events.find(e => e.type === 'error');
    expect(error.message).toContain('مفيش حاجة اتخصمت');
    expect(log).toHaveBeenCalledWith(env, 'Bearer x', expect.objectContaining({
      operation: 'generate_questions', status: 'error',
      error_message: expect.stringContaining('agent returned 0 of 5'),
    }));
  });

  it('client disconnect: grace expiry writes exactly one terminal row', async () => {
    vi.useFakeTimers();
    try {
      const log = vi.fn(async (..._args: any[]) => ({ ok: true }));
      const generate = vi.fn(() => new Promise(() => undefined));
      const waits: Promise<unknown>[] = [];
      const response = handleDirectGenerateStream(
        { fileBase64: b64, mimeType: 'application/pdf', amount: 5, requestId: 'req-disc' },
        env, 'user-1', 'Bearer x', '',
        { generate: generate as any, log: log as any, executionCtx: { waitUntil: (p: Promise<unknown>) => { waits.push(p); } } },
      );
      await response.body!.cancel();
      await vi.advanceTimersByTimeAsync(20_000);
      await Promise.allSettled(waits.slice(1)); // waits[0] is the never-resolving work
      const terminal = log.mock.calls.filter((c: any[]) => c[2].operation === 'generate_stream_terminal');
      expect(terminal).toHaveLength(1);
      expect(terminal[0]![2].error_message).toContain('request_id=req-disc');
      expect(terminal[0]![2].error_message).toContain('client_disconnected_grace_expired');
    } finally {
      vi.useRealTimers();
    }
  });
});

describe('direct generate stream first bytes', () => {
  it('sends comment + init before generation resolves', async () => {
    const generate = vi.fn(() => new Promise(() => undefined));
    const response = handleDirectGenerateStream(
      { fileBase64: b64, mimeType: 'application/pdf', amount: 5, requestId: 'req-first' },
      env, 'user-1', 'Bearer x', 'https://www.quiz-space.live',
      { generate: generate as any, log: vi.fn(async () => undefined) as any },
    );
    expect(response.headers.get('content-type')).toContain('text/event-stream');
    expect(response.headers.get('x-accel-buffering')).toBe('no');
    const reader = response.body!.getReader();
    const first = await reader.read();
    const second = await reader.read();
    const text = new TextDecoder().decode(first.value) + new TextDecoder().decode(second.value);
    expect(text).toContain(': generate-file req-first');
    expect(text).toContain('"type":"init"');
    await reader.cancel();
  });
});
