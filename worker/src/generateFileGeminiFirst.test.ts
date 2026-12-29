import { afterEach, describe, expect, it, vi } from 'vitest';
import { generateWithProviderChain, GEMINI_VISION_MODEL } from './providerChain';
import { runGatewayFileJob } from './extraction/gatewayNormalize';
import { resetAgentPoolForTests } from './agentPool';

describe('generate-file model selection is ignored, Gemini first', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('forceGeminiFirst beats preferXkiro + preferFree ordering', async () => {
    const urls: string[] = [];
    vi.stubGlobal('fetch', vi.fn(async (url: string) => {
      urls.push(String(url));
      if (String(url).includes('generativelanguage')) {
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"ok":1}' }] } }] }), { status: 200 });
      }
      return new Response(JSON.stringify({ choices: [{ message: { content: '{"ok":2}' } }] }), { status: 200 });
    }));
    const r = await generateWithProviderChain(
      { GEMINI_API_KEY: 'g', XKIRO_API_KEY: 'x', GROQ_API_KEY: 'q' } as any,
      [{ role: 'user', content: 'hi' }],
      { forceGeminiFirst: true, preferXkiro: true, preferFree: true },
    );
    expect(r).toMatchObject({ provider: 'gemini', model: GEMINI_VISION_MODEL });
    expect(urls[0]).toContain('generativelanguage.googleapis.com');
  });

  it('an external claim (bad selected model) never answers generate-questions', async () => {
    resetAgentPoolForTests();
    const fetchFn = vi.fn(async (url: string, init: any = {}) => {
      const path = new URL(url).pathname;
      const body = init.body ? JSON.parse(init.body) : {};
      const json = (obj: any, status = 200) => new Response(JSON.stringify(obj), { status });
      if (path === '/v1/messages' && init.method === 'POST') {
        return json({ id: 'gw-1', gateway_id: 'gw-1', request_id: body.request_id, uid: body.user_ref, read_token: 'r' }, 201);
      }
      if (path === '/v1/assistant/claim') return json({ error: 'already_claimed' }, 409);
      // Polling the external reply must never happen for generate-questions.
      return json({ status: 'done', reply: 'BAD EXTERNAL MODEL REPLY', request_id: 'req-1', uid: 'm-anon' });
    });
    const result = await runGatewayFileJob(
      { COSMO_CLIENT_TOKEN: 'c', COSMO_ASSISTANT_TOKEN: 'a' } as any,
      { kind: 'generate-questions', requestId: 'req-1', uid: 'm-anon', chunkIndex: 0, chunkTotal: 1, prompt: 'material', modelOptions: { forceGeminiFirst: true } },
      { fetchFn: fetchFn as any, callModel: async () => ({ text: '{"questions":[]}', provider: 'gemini/gemini-3.5-flash-lite' }) },
    );
    expect(result.canonicalText).toBe('{"questions":[]}');
    expect(result.provider).toContain('gemini');
    const paths = fetchFn.mock.calls.map((c: any) => new URL(c[0]).pathname);
    expect(paths).not.toContain('/v1/messages/gw-1');
  });
});
