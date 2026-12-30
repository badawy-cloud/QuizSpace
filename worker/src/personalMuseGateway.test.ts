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
