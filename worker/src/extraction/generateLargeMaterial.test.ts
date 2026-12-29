import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// 2026-12-29 retest failures, reproduced server-side:
//  B 5 TF on a ~33k-char lecture: tracking timeout at 95%, resume empty.
//  C 20 on a large Sections file: "provider refusal" in <1m.
//  B auto: tracking timeout at 55%.
// Root: one agent job received the whole 33-40k material (prompt-size
// refusal/timeout), deadlines disagreed across client/server/sweep, and
// GET/resume never revived a dead job. This fake provider refuses any
// prompt over 16k chars, like the real chain did; the pipeline must chunk
// material so every agent job stays under it and still return exact counts.

const modelCall = vi.hoisted(() => vi.fn());
vi.mock('../providerChain', () => ({
  generateWithProviderChain: async (_env: unknown, messages: any, options?: { validateResponse?: (t: string) => void }) => {
    const prompt = String(messages?.[0]?.content || '');
    if (prompt.length > 16_000) throw new Error('content policy refusal: prompt too large for this model');
    const reply = await modelCall(prompt);
    options?.validateResponse?.(reply.text);
    return reply;
  },
}));

const { generateQuestionsFromText, sampleMaterial } = await import('./aiPipeline');

let seq = 0;
function agentReply(prompt: string): string {
  const dist = prompt.match(/Exact type distribution \(must match, no more no less\): ([^.]+)\./)?.[1]
    || prompt.match(/exact type distribution: ([^.]+)\./)?.[1] || 'mcq=5';
  const questions: any[] = [];
  for (const part of dist.split(',').map(s => s.trim())) {
    const [type, countRaw] = part.split('=');
    for (let i = 0; i < Number(countRaw); i += 1) {
      seq += 1;
      const explanation = 'The material explains this point directly and in detail.';
      if (type === 'mcq') questions.push({ number: questions.length + 1, type,
        text: `Which statement about lecture concept ${seq} is correct according to the material?`,
        options: ['It converts inputs to outputs', 'It removes all inputs', 'It ignores housing', 'It needs no feed'],
        correctIndex: 0, correctAnswer: 'It converts inputs to outputs', explanation });
      else if (type === 'tf') questions.push({ number: questions.length + 1, type,
        text: `Lecture concept ${seq} states that average product is total output divided by input quantity.`,
        options: ['True', 'False'], correctIndex: 0, correctAnswer: 'True', explanation });
      else questions.push({ number: questions.length + 1, type,
        text: `Explain lecture concept ${seq} using the material in your own words.`,
        options: [], correctIndex: -1,
        correctAnswer: 'Production converts inputs such as feed and labour into outputs.', explanation });
    }
  }
  return JSON.stringify({ title: 'Lecture', description: 'Generated from the lecture material.', questions });
}

const materialOf = (chars: number) => {
  const para = 'Production converts inputs such as feed, labour and capital into outputs. '
    + 'Average product is total output divided by input quantity, and marginal product is the extra output from one more unit. '
    + 'Livestock systems are extensive, semi-intensive or intensive depending on land, feed and housing. ';
  return para.repeat(Math.ceil(chars / para.length)).slice(0, chars);
};

const job = (overrides: Record<string, unknown> = {}) => ({
  id: 'job-large', user_id: 'user-1', file_mime_type: 'application/pdf',
  file_storage_path: 'user-1/jobs/lecture.pdf', source_file_name: 'Sections.pdf',
  extraction_mode: 'generate', custom_instruction: null, requested_question_count: 5,
  status: 'processing', idempotency_key: 'k', ...overrides,
}) as any;

const env = { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' } as any;

beforeEach(() => {
  seq = 0;
  modelCall.mockReset();
  modelCall.mockImplementation(async (prompt: string) => ({ text: agentReply(prompt), provider: 'fake', model: 'agent' }));
  const store = new Map<string, any>();
  let n = 0;
  vi.stubGlobal('fetch', vi.fn(async (url: string, init: any = {}) => {
    const path = new URL(url).pathname;
    const body = init.body ? JSON.parse(init.body) : {};
    const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
    if (path === '/v1/messages' && init.method === 'POST') {
      n += 1;
      const id = `55555555-5555-4555-8555-${String(n).padStart(12, '0')}`;
      store.set(id, { ...body, status: 'pending', reply: null });
      return json({ id, gateway_id: id, request_id: body.request_id, uid: body.user_ref, read_token: 'r', status: 'pending' }, 201);
    }
    if (path === '/v1/assistant/claim') return json({ id: body.id, status: 'claimed', claim_token: 'c' });
    if (path === '/v1/assistant/reply') { const m = store.get(body.id); m.status = 'done'; m.reply = body.reply; return json({ id: body.id, status: 'done' }); }
    const m = store.get(path.split('/').pop() ?? '');
    return json({ request_id: m.request_id, uid: m.user_ref, status: m.status, reply: m.reply });
  }));
});
afterEach(() => vi.unstubAllGlobals());

describe('large-material generation (B5TF / C20 / B auto retest)', () => {
  it('B: 5 true/false from 33k material, exact count, no oversized prompt', async () => {
    const started = Date.now();
    const result = await generateQuestionsFromText(materialOf(33_000),
      job({ custom_instruction: '[QUESTION_TYPES_ALLOWED: tf]', requested_question_count: 5 }),
      env, async () => undefined);
    console.info(`[retest] B5TF ${Date.now() - started}ms prompts=${modelCall.mock.calls.length}`);
    expect(result.questions).toHaveLength(5);
    expect(result.questions.every(q => q.type === 'tf' && q.options.length === 2 && q.correctAnswer)).toBe(true);
    for (const call of modelCall.mock.calls) expect(String(call[0]).length).toBeLessThanOrEqual(16_000);
  });

  it('C: 20 mixed from 84k material, exact count and quota', async () => {
    const started = Date.now();
    const result = await generateQuestionsFromText(materialOf(84_000),
      job({ custom_instruction: '[QUESTION_TYPES_ALLOWED: mcq, tf, essay]', requested_question_count: 20 }),
      env, async () => undefined);
    console.info(`[retest] C20 ${Date.now() - started}ms prompts=${modelCall.mock.calls.length}`);
    expect(result.questions).toHaveLength(20);
    for (const call of modelCall.mock.calls) expect(String(call[0]).length).toBeLessThanOrEqual(16_000);
  });

  it('B auto: automatic count from 33k material completes', async () => {
    const started = Date.now();
    const result = await generateQuestionsFromText(materialOf(33_000),
      job({ requested_question_count: null }), env, async () => undefined);
    console.info(`[retest] B-auto ${Date.now() - started}ms count=${result.questions.length} prompts=${modelCall.mock.calls.length}`);
    expect(result.questions.length).toBeGreaterThanOrEqual(20);
    for (const call of modelCall.mock.calls) expect(String(call[0]).length).toBeLessThanOrEqual(16_000);
  });

  it('sampleMaterial caps a long file with head/middle/tail', () => {
    const sampled = sampleMaterial(materialOf(84_000), 12_000);
    expect(sampled.length).toBeLessThanOrEqual(12_010);
  });
});
