import { describe, expect, it, vi } from 'vitest';
import { runGatewayFileJob } from './extraction/gatewayNormalize';
import { resetAgentPoolForTests } from './agentPool';

describe('personal Muse gateway mode (owner design, 2026-12-30)', () => {
  it('queues and polls only: never claims, never calls a provider model', async () => {
    resetAgentPoolForTests();
    const paths: string[] = [];
    let polls = 0;
    const fetchFn = vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      paths.push(`${init.method || 'GET'} ${path}`);
      const body = init.body ? JSON.parse(init.body) : {};
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') {
        return json({ id: 'gw-pm', gateway_id: 'gw-pm', request_id: body.request_id, uid: body.user_ref, read_token: 'r' }, 201);
      }
      if (path === '/v1/messages/gw-pm') {
        polls += 1;
        return polls < 2
          ? json({ status: 'claimed', request_id: 'req-pm', uid: 'm-anon' })
          : json({ status: 'done', reply: '{"questions":[]}', request_id: 'req-pm', uid: 'm-anon' });
      }
      return json({ error: 'unexpected' }, 500);
    });
    const callModel = vi.fn(async () => ({ text: 'GEMINI MUST NOT RUN', provider: 'gemini' }));
    const result = await runGatewayFileJob(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a', PERSONAL_MUSE_GATEWAY_MODE: '1' } as any,
      { kind: 'generate-questions', requestId: 'req-pm', uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, prompt: 'material + prompt' },
      { fetchFn: fetchFn as any, callModel, sleepFn: async () => undefined },
    );
    expect(result.provider).toBe('personal-muse');
    expect(result.canonicalText).toBe('{"questions":[]}');
    expect(callModel).not.toHaveBeenCalled();
    expect(paths).not.toContain('POST /v1/assistant/claim');
    expect(paths).not.toContain('POST /v1/assistant/reply');
  });
});

describe('personal Muse manual-5 exact count', () => {
  it('one gateway job, exact 5, no split on reply', async () => {
    resetAgentPoolForTests();
    const { generateChunkViaGateway } = await import('./extraction/gatewayGenerate');
    let creates = 0;
    const questions = Array.from({length:5},(_,i)=>({number:i+1,text:`What is concept ${i+1} in the material?`,type:'mcq',options:[`Alpha ${i+1}`,`Beta ${i+1}`,`Gamma ${i+1}`,`Delta ${i+1}`],correctIndex:0,correctAnswer:`Alpha ${i+1}`,explanation:`Alpha ${i+1} is correct because the material states it directly.`}));
    const fetchFn = vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      const body = init.body ? JSON.parse(init.body) : {};
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') { creates += 1; return json({ gateway_id: 'gw5', request_id: body.request_id, uid: body.user_ref, read_token: 'r' }, 201); }
      if (path === '/v1/messages/gw5') return json({ status: 'done', reply: JSON.stringify({title:'T',description:'D',questions}), request_id: 'x', uid: 'm-anon' });
      return json({ error: 'unexpected' }, 500);
    });
    // request_id is random per job; echo check needs matching id, so patch fetch to capture it
    let reqId = '';
    const fetch2 = vi.fn(async (url: string, init: any = {}) => {
      const body = init.body ? JSON.parse(init.body) : {};
      if (body.request_id) reqId = body.request_id;
      const res: any = await (fetchFn as any)(url, init);
      if (new URL(url).pathname === '/v1/messages/gw5') {
        return new Response(JSON.stringify({ status: 'done', reply: JSON.stringify({title:'T',description:'D',questions}), request_id: reqId, uid: 'm-anon' }), { status: 200 });
      }
      return res;
    });
    const result = await generateChunkViaGateway(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a', PERSONAL_MUSE_GATEWAY_MODE: '1' } as any,
      { material: 'concept material '.repeat(500), count: 5, uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, allowedTypes: ['mcq'], deadlineAt: Date.now() + 570_000 },
      { fetchFn: fetch2 as any },
    );
    expect(result.questions).toHaveLength(5);
    expect(creates).toBe(1);
  });
});
