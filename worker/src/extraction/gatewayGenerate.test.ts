import { describe, expect, it, vi } from 'vitest';
import { buildGenerationPrompt, generateChunkViaGateway, validateGeneratedRows } from './gatewayGenerate';
import { runGatewayFileJob } from './gatewayNormalize';
import { resetAgentPoolForTests } from '../agentPool';
import { extractionPrompt, generatePrompt } from './prompts';
import { mergeEvidenceAnswers } from './canonicalNormalize';

const MATERIAL = 'Rabbits are herbivores. An adult female rabbit is called a doe. A group of rabbits is a colony.';

const GENERATED = JSON.stringify({
  title: 'Rabbits',
  description: 'Generated from the material',
  questions: [
    { number: 1, text: 'What is an adult female rabbit called?', type: 'mcq', options: ['Buck', 'Doe', 'Kit', 'Colony'], correctIndex: 1, correctAnswer: 'Doe', explanation: 'A doe is an adult female rabbit.' },
    { number: 2, text: 'What do rabbits eat?', type: 'mcq', options: ['Meat', 'Plants', 'Fish', 'Insects'], correctIndex: 1, correctAnswer: 'Plants', explanation: 'A doe is an adult female rabbit.' },
    { number: 2, text: 'What do rabbits eat?', type: 'mcq', options: ['Meat', 'Plants', 'Fish', 'Insects'], correctIndex: 1, correctAnswer: 'Plants', explanation: 'Rabbits are herbivores that eat plants.' },
    { number: 3, text: 'Broken row?', type: 'mcq', options: ['Only', 'Two'], correctIndex: 0, correctAnswer: 'Only', explanation: '' },
  ],
});

const fakeGateway = () => {
  const store = new Map<string, any>();
  return vi.fn(async (url: string, init: any = {}) => {
    const path = new URL(url).pathname;
    const body = init.body ? JSON.parse(init.body) : {};
    const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
    if (path === '/v1/messages' && init.method === 'POST') {
      const id = '33333333-3333-4333-8333-333333333333';
      store.set(id, { ...body, status: 'pending', reply: null });
      return json({ id, gateway_id: id, request_id: body.request_id, uid: body.user_ref, read_token: 'r', status: 'pending' }, 201);
    }
    if (path === '/v1/assistant/claim') return json({ id: body.id, status: 'claimed', claim_token: 'c' });
    if (path === '/v1/assistant/reply') { const m = store.get(body.id); m.status = 'done'; m.reply = body.reply; return json({ id: body.id, status: 'done' }); }
    const m = store.get(path.split('/').pop() ?? '');
    return json({ id: path.split('/').pop(), gateway_id: path.split('/').pop(), request_id: m.request_id, uid: m.user_ref, status: m.status, reply: m.reply });
  });
};

describe('generation through the gateway', () => {
  it('carries kind + request_id + uid, validates count/options/answers, drops duplicates and broken rows', async () => {
    const fetchFn = fakeGateway();
    const result = await generateChunkViaGateway(
      { COSMO_CLIENT_TOKEN: 'client', COSMO_ASSISTANT_TOKEN: 'assistant' },
      { material: MATERIAL, count: 2, uid: 'm-anonymous-uid', chunkIndex: 0, chunkTotal: 1, allowedTypes: ['mcq'] },
      { fetchFn: fetchFn as any, callModel: async () => ({ text: GENERATED, provider: 'mock/model' }) },
    );
    expect(result.questions).toHaveLength(2);
    expect(result.questions.every(q => q.options.length === 4 && q.correctAnswer)).toBe(true);
    expect(result.questions[0].answerSource).toBe('generated');
    const create = JSON.parse(fetchFn.mock.calls[0][1].body);
    expect(create.kind).toBe('generate-questions');
    expect(create.user_ref).toBe('m-anonymous-uid');
    expect(create.request_id).toBeTruthy();
    expect(create.message).not.toContain('@');
  });

  it('validation refuses an explanation that names a different option as correct', () => {
    const validation = validateGeneratedRows({ questions: [
      { text: 'What do rabbits eat?', type: 'mcq', options: ['Meat', 'Plants', 'Fish', 'Insects'], correctIndex: 1, correctAnswer: 'Plants', explanation: 'The correct answer is Meat because rabbits hunt.' },
    ] }, { count: 1, material: MATERIAL });
    expect(validation.questions).toHaveLength(0);
  });

  it('validation refuses rows without one marked correct answer', () => {
    const validation = validateGeneratedRows({ questions: [
      { text: 'Q?', type: 'mcq', options: ['a', 'b', 'c', 'd'], correctIndex: -1, correctAnswer: '' },
    ] }, { count: 5, material: MATERIAL });
    expect(validation.questions).toHaveLength(0);
    expect(validation.dropped).toBe(1);
  });
});

describe('extraction / generation separation', () => {
  it('generation prompt writes new questions and never copies existing ones, even from a bank', () => {
    const bank = Array.from({ length: 30 }, (_, i) => `${i + 1}. Question ${i + 1}?\na) x\nb) y\nc) z\nd) w`).join('\n');
    const prompt = generatePrompt(10, null, bank);
    expect(prompt).toContain('ولّد 10 سؤالًا جديدًا');
    expect(prompt).toContain('لا تنسخ أسئلة موجودة');
    expect(prompt).not.toContain('استخرج كل سؤال مرقّم');
    expect(buildGenerationPrompt({ material: MATERIAL, count: 3 })).toContain('never claim a generated question came from the file');
  });

  it('extraction prompt never generates and never guesses answers', () => {
    const prompt = extractionPrompt(null, MATERIAL);
    expect(prompt).toContain('do not guess');
    expect(prompt).toContain('never fabricate an answer');
  });

  it('an extraction file with no answer marks stays unanswered, not generated', () => {
    const rows = [{ number: 1, paperSection: 'mcq', type: 'mcq', text: 'What is an adult female rabbit called?', options: ['Boiler', 'Doe', 'Kindle', 'Queen'], correctIndex: -1, correctAnswer: '' }];
    const lines = [
      { text: '1. What is an adult female rabbit called?' },
      { text: 'a- Boiler' }, { text: 'b- Doe' }, { text: 'c- Kindle' }, { text: 'd- Queen' },
    ];
    const merged = mergeEvidenceAnswers(rows, lines);
    expect(merged.fromEvidence).toBe(0);
    expect(merged.rows[0].correctAnswer).toBe('');
  });
});

describe('five simultaneous file jobs through the pool', () => {
  it('runs extraction and generation chunks in parallel, bounded at 4, results isolated per request', async () => {
    resetAgentPoolForTests();
    const store = new Map<string, any>();
    let counter = 0;
    const fetchFn = vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      const body = init.body ? JSON.parse(init.body) : {};
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') {
        counter += 1;
        const id = `44444444-4444-4444-8444-44444444444${counter}`;
        store.set(id, { ...body, status: 'pending', reply: null });
        return json({ id, gateway_id: id, request_id: body.request_id, uid: body.user_ref, read_token: 'r', status: 'pending' }, 201);
      }
      if (path === '/v1/assistant/claim') return json({ id: body.id, status: 'claimed', claim_token: 'c' });
      if (path === '/v1/assistant/reply') {
        const m = store.get(body.id); m.status = 'done'; m.reply = body.reply;
        return json({ id: body.id, status: 'done' });
      }
      const m = store.get(path.split('/').pop() ?? '');
      return json({ request_id: m.request_id, uid: m.user_ref, status: m.status, reply: m.reply });
    });
    let running = 0;
    let maxRunning = 0;
    const env = { COSMO_CLIENT_TOKEN: 'client-test', COSMO_ASSISTANT_TOKEN: 'assistant-test' } as any;
    const jobs = [1, 2, 3, 4, 5].map(n => runGatewayFileJob(env, {
      kind: n % 2 ? 'extract-normalize' : 'generate-questions',
      requestId: `req-${n}`,
      uid: `m-anon-${n}`,
      chunkIndex: 0,
      chunkTotal: 1,
      prompt: `material-${n}`,
    }, {
      fetchFn: fetchFn as any,
      sleepFn: async () => undefined,
      callModel: async prompt => {
        running += 1; maxRunning = Math.max(maxRunning, running);
        await new Promise(resolve => setTimeout(resolve, 30));
        running -= 1;
        return { text: `result-for-${prompt}`, provider: 'mock/model' };
      },
    }));
    const results = await Promise.all(jobs);
    expect(maxRunning).toBe(4);
    results.forEach((result, index) => {
      const n = index + 1;
      expect(result.requestId).toBe(`req-${n}`);
      expect(result.uid).toBe(`m-anon-${n}`);
      expect(result.canonicalText).toBe(`result-for-material-${n}`);
    });
    expect(new Set(results.map(r => r.gatewayId)).size).toBe(5);
  });
});

describe('generated fragment rejection (Economics lecture regression)', () => {
  it('drops lecture fragments, keeps complete MCQ', () => {
    const out = validateGeneratedRows({ questions: [
      { text: 'Production in economy refers to', type: 'essay', options: [], correctAnswer: 'into outputs' },
      { text: 'into outputs', type: 'tf', options: ['True','False'], correctIndex: 0, correctAnswer: 'True' },
      { text: 'What does production in an economy refer to?', type: 'mcq', options: ['Creating goods and services','Only printing money','Only importing goods','Reducing all resources'], correctIndex: 0, correctAnswer: 'Creating goods and services', explanation: 'Production creates goods and services from resources.' },
    ] }, { count: 5, allowedTypes: ['mcq'] });
    expect(out.questions).toHaveLength(1);
    expect(out.questions[0].type).toBe('mcq');
    expect(out.questions[0].reviewRequired).toBe(false);
  });
});

describe('refusal split-retry reliability', () => {
  it('a refusal on the whole chunk retries smaller chunks and still returns exact count', async () => {
    const fetchFn = fakeGateway();
    let calls = 0;
    const material = 'Rabbits are herbivores and eat plants. '.repeat(20) + 'Adult female rabbits are does. '.repeat(20);
    const result = await generateChunkViaGateway(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' } as any,
      { material, count: 2, uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, allowedTypes: ['mcq'] },
      { fetchFn: fetchFn as any, callModel: async () => {
        calls += 1;
        if (calls === 1) throw new Error('provider content policy refusal');
        const n = calls;
        return { text: JSON.stringify({ title: 'R', description: 'D', questions: [
          { text: `What do rabbits eat in part ${n}?`, type: 'mcq', options: ['Meat', 'Plants', 'Fish', 'Insects'], correctIndex: 1, correctAnswer: 'Plants', explanation: 'Rabbits are herbivores that eat plants.' },
        ] }), provider: 'mock/model' };
      } },
    );
    expect(result.questions).toHaveLength(2);
    expect(calls).toBeGreaterThan(1);
  });
});

describe('true/false declarative stems (stuck-at-70 regression)', () => {
  it('keeps complete TF statements, drops fragments', () => {
    const out = validateGeneratedRows({ questions: [
      { text: 'Rabbits are herbivores that eat plants.', type: 'tf', options: ['True', 'False'], correctIndex: 0, correctAnswer: 'True', explanation: 'The material states rabbits eat plants.' },
      { text: 'Production in economy refers to', type: 'tf', options: ['True', 'False'], correctIndex: 0, correctAnswer: 'True', explanation: 'Fragment explanation here.' },
    ] }, { count: 2, allowedTypes: ['tf'] });
    expect(out.questions).toHaveLength(1);
    expect(out.questions[0].type).toBe('tf');
  });

  it('fails fast instead of split-retrying past the job deadline', async () => {
    const fetchFn = fakeGateway();
    let calls = 0;
    await expect(generateChunkViaGateway(
      { COSMO_CLIENT_TOKEN: 'client', COSMO_ASSISTANT_TOKEN: 'assistant' } as any,
      { material: 'Rabbits eat plants. '.repeat(30), count: 5, uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, allowedTypes: ['tf'], deadlineAt: Date.now() + 20_000 },
      { fetchFn: fetchFn as any, callModel: async () => { calls += 1; throw new Error('provider timeout'); } },
    )).rejects.toThrow();
    expect(calls).toBe(1);
  });
});
