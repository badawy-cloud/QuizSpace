import { describe, expect, it, vi } from 'vitest';
import { distributeQuota, generateChunkViaGateway, typeQuota, type GeneratedType } from './gatewayGenerate';
import { generatedQuestionTarget } from './generatedTarget';

// Full settings matrix for generate-from-file (owner order 2026-12-29):
// auto/manual counts x every type combination, through the gateway agent
// job shape with a fake agent that obeys the prompt's exact distribution.
// Live provider behaviour is measured separately in the browser; this pins
// that our side asks for, validates and enforces every combination.

const MATERIAL = Array.from({ length: 40 }, (_, i) =>
  `Section ${i + 1}: production converts inputs such as feed, labour and capital into outputs. ` +
  `Average product is total output divided by input quantity, and marginal product is the extra output from one more unit of input. ` +
  `Livestock systems are extensive, semi-intensive or intensive depending on land, feed and housing.`,
).join('\n');

const fakeGateway = () => {
  const store = new Map<string, any>();
  let n = 0;
  return vi.fn(async (url: string, init: any = {}) => {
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
  });
};

let seq = 0;
function agentReply(prompt: string): string {
  const dist = prompt.match(/Exact type distribution \(must match, no more no less\): ([^.]+)\./)?.[1]
    || prompt.match(/exact type distribution: ([^.]+)\./)?.[1] || 'mcq=5';
  const questions: any[] = [];
  for (const part of dist.split(',').map(s => s.trim())) {
    const [type, countRaw] = part.split('=');
    for (let i = 0; i < Number(countRaw); i += 1) {
      seq += 1;
      const base = { number: questions.length + 1, type,
        text: `What does the material state about production concept number ${seq} in this lecture?`,
        explanation: 'The material explains production converts inputs into outputs.' };
      if (type === 'mcq') questions.push({ ...base,
        options: ['Inputs become outputs', 'Outputs become inputs', 'Nothing changes', 'Only money is produced'],
        correctIndex: 0, correctAnswer: 'Inputs become outputs' });
      else if (type === 'tf') questions.push({ ...base,
        text: `True or false: statement ${seq} says average product is total output divided by input quantity?`,
        options: ['True', 'False'], correctIndex: 0, correctAnswer: 'True' });
      else questions.push({ ...base,
        text: `Explain production concept number ${seq} using the material in your own words.`,
        options: [], correctIndex: -1,
        correctAnswer: 'Production converts inputs such as feed and labour into outputs.' });
    }
  }
  return JSON.stringify({ title: 'Production', description: 'Generated quiz about production.', questions });
}

const COMBOS: GeneratedType[][] = [
  ['mcq'], ['tf'], ['essay'], ['mcq', 'tf'], ['mcq', 'essay'], ['tf', 'essay'], ['mcq', 'tf', 'essay'],
];

describe('generation settings matrix', () => {
  for (const count of [5, 20]) {
    for (const types of COMBOS) {
      it(`manual ${count} x ${types.join('+')}: exact count and type quota, answers marked`, async () => {
        const started = Date.now();
        const result = await generateChunkViaGateway(
          { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' },
          { material: MATERIAL, count, uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, allowedTypes: types },
          { fetchFn: fakeGateway() as any, callModel: async prompt => ({ text: agentReply(prompt), provider: 'fake/agent' }) },
        );
        expect(result.questions).toHaveLength(count);
        const quota = typeQuota(count, types);
        for (const t of ['mcq', 'tf', 'essay'] as GeneratedType[]) {
          expect(result.questions.filter(q => q.type === t)).toHaveLength(quota[t]);
        }
        for (const q of result.questions) {
          expect(q.correctAnswer).toBeTruthy();
          expect(q.explanation.length).toBeGreaterThanOrEqual(10);
          expect(q.reviewRequired).toBe(false);
          if (q.type === 'mcq') expect(q.options).toHaveLength(4);
          if (q.type === 'tf') expect(q.options).toHaveLength(2);
          if (q.type === 'essay') expect(q.options).toHaveLength(0);
        }
        console.info(`[matrix] manual ${count} ${types.join('+')} ${Date.now() - started}ms`);
      });
    }
  }

  it('auto count follows material size and stays finishable', () => {
    expect(generatedQuestionTarget(2_000)).toBe(5);
    expect(generatedQuestionTarget(12_000)).toBe(20);
    expect(generatedQuestionTarget(33_000)).toBe(30);
    expect(generatedQuestionTarget(500_000)).toBe(30);
  });

  it('mixed types: agent returning all MCQ first is corrected to the quota', async () => {
    let calls = 0;
    const result = await generateChunkViaGateway(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' },
      { material: MATERIAL, count: 6, uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, allowedTypes: ['mcq', 'tf', 'essay'] },
      { fetchFn: fakeGateway() as any, callModel: async prompt => {
        calls += 1;
        if (calls === 1) {
          const questions = Array.from({ length: 6 }, (_, i) => ({
            number: i + 1, type: 'mcq',
            text: `What is production point ${1000 + i} according to the material here?`,
            options: ['Inputs become outputs', 'No change', 'Only imports', 'Only exports'],
            correctIndex: 0, correctAnswer: 'Inputs become outputs',
            explanation: 'The material explains production converts inputs into outputs.',
          }));
          return { text: JSON.stringify({ title: 'P', description: 'D', questions }), provider: 'fake/agent' };
        }
        return { text: agentReply(prompt), provider: 'fake/agent' };
      } },
    );
    expect(result.questions).toHaveLength(6);
    expect(result.questions.filter(q => q.type === 'mcq')).toHaveLength(2);
    expect(result.questions.filter(q => q.type === 'tf')).toHaveLength(2);
    expect(result.questions.filter(q => q.type === 'essay')).toHaveLength(2);
  });

  it('difficulty/language instruction reaches the agent prompt', async () => {
    let seenPrompt = '';
    await generateChunkViaGateway(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' },
      { material: MATERIAL, count: 5, uid: 'm-anon', chunkIndex: 0, chunkTotal: 1,
        allowedTypes: ['mcq'], customInstruction: 'Difficulty: hard. Language: Arabic.' },
      { fetchFn: fakeGateway() as any, callModel: async prompt => {
        seenPrompt = prompt;
        return { text: agentReply(prompt), provider: 'fake/agent' };
      } },
    );
    expect(seenPrompt).toContain('Difficulty: hard');
    expect(seenPrompt).toContain('Language: Arabic');
    expect(seenPrompt).toContain('mcq=5');
  });

  it('distributeQuota: 20 TF+essay in 5-question parts sums to exactly 10/10', () => {
    const parts = distributeQuota({ mcq: 0, tf: 10, essay: 10 }, [5, 5, 5, 5]);
    expect(parts.reduce((a, q) => a + q.tf, 0)).toBe(10);
    expect(parts.reduce((a, q) => a + q.essay, 0)).toBe(10);
    parts.forEach(q => expect(q.tf + q.essay).toBe(5));
  });
});

import { parseGeneratedJson } from './gatewayGenerate';
describe('essay JSON corruption repair (measured 2026-12-29)', () => {
  it('repairs dropped key quote and stray letter after number', () => {
    const bad = '{"title":"t","description":"d","questions":[{"number":1,"text":"Explain x?","type":"essay","options":[],"correctIndex":-1,"correctAnswer":"a long model answer here","explanation":"because."},{"number":2,text":"Explain y?","type":"essay","options":[],"correctIndex":-1,"correctAnswer":"another model answer","explanation":"because."},{"number":3s,"text":"Explain z?","type":"essay","options":[],"correctIndex":-1,"correctAnswer":"third model answer","explanation":"because."}]}';
    expect(parseGeneratedJson(bad).questions).toHaveLength(3);
  });
});
