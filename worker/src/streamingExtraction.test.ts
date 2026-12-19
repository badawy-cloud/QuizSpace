import { PDFDocument } from 'pdf-lib';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const generate = vi.hoisted(() => vi.fn());

vi.mock('./providerChain', () => ({ generateWithProviderChain: generate }));
vi.mock('./documentExtraction', () => ({
  extractPdfTextContent: async () => '',
  extractQuestionsFromText: async () => { throw new Error('no text route in this test'); },
}));
vi.mock('./extractionJobs', () => ({
  selectVisionChunkPlan: () => ({ pageCountPerChunk: 5, concurrency: 1 }),
}));

import { handleStreamingExtraction } from './streaming';

const env = {
  SUPABASE_URL: 'https://placeholder.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
  ALLOWED_ORIGIN: 'https://quiz-space.live',
} as never;

async function onePagePdfBase64(): Promise<string> {
  const doc = await PDFDocument.create();
  doc.addPage([200, 200]);
  const bytes = await doc.save();
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(binary);
}

async function runStream(): Promise<Array<Record<string, unknown>>> {
  const response = await handleStreamingExtraction(
    await onePagePdfBase64(), 'application/pdf', undefined, env, 'user-1', 'Bearer x', Date.now(), 'https://quiz-space.live',
  );
  const reader = response.body!.getReader();
  const decoder = new TextDecoder();
  let text = '';
  for (;;) {
    const read = await Promise.race([reader.read(), new Promise<never>((_, reject) => setTimeout(() => reject(new Error(`stream stalled after: ${text}`)), 3000))]);
    if (read.done) break;
    text += decoder.decode(read.value, { stream: true });
  }
  return text.split('\n').filter(line => line.startsWith('data:'))
    .map(line => JSON.parse(line.slice(5)) as Record<string, unknown>);
}

beforeEach(() => { generate.mockReset(); vi.spyOn(console, 'warn').mockImplementation(() => undefined); vi.spyOn(console, 'error').mockImplementation(() => undefined); });

describe('handleStreamingExtraction vision fallback', () => {
  it('reports an error, not an empty complete quiz, when every chunk fails', async () => {
    generate.mockRejectedValue(new Error('xkiro failed (503)'));
    const events = await runStream();
    expect(events.some(event => event.type === 'complete')).toBe(false);
    expect(events.at(-1)).toMatchObject({ type: 'error' });
  });

  it('reads quiz JSON wrapped in provider prose', async () => {
    generate.mockResolvedValue({
      text: 'Here is the extraction:\n{"title":"T","description":"","questions":[{"number":1,"text":"Q?","type":"mcq","options":["a","b"],"correctIndex":0,"correctAnswer":"a","explanation":""}]}\nDone.',
      provider: 'xkiro',
      model: 'm',
    });
    const events = await runStream();
    const complete = events.find(event => event.type === 'complete') as { quiz: { questions: unknown[] } };
    expect(complete.quiz.questions).toHaveLength(1);
  });
});
