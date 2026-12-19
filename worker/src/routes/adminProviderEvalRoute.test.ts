import { afterEach, describe, expect, it, vi } from 'vitest';
import type { RouteContext } from '../routes';
import { ADMIN_PROVIDER_EVAL_PATH, handleAdminProviderEvalRoute } from './adminProviderEvalRoute';

const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'service-key', CEREBRAS_API_KEY: 'cerebras-key', ENABLE_PROVIDER_EVAL: '1' } as any;
function context(body: unknown): RouteContext {
  return {
    request: new Request(`https://worker.dev${ADMIN_PROVIDER_EVAL_PATH}`, { method: 'POST', body: JSON.stringify(body) }),
    env, headers: {}, userId: 'admin-1', authHeader: 'Bearer token', startTime: Date.now(),
  };
}
async function asAdmin() {
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.includes('/rest/v1/users')) return new Response(JSON.stringify([{ is_admin: true }]), { status: 200 });
    const body = JSON.parse(String(init?.body));
    return new Response(JSON.stringify({ model: body.model, choices: [{ message: { content: 'ok' } }], usage: {} }), { status: 200 });
  }));
}
afterEach(() => vi.unstubAllGlobals());

describe('admin provider eval bounds', () => {
  it('keeps Cerebras defaults and accepts bounded output/reasoning controls', async () => {
    await asAdmin();
    const defaultBody = { action: 'completion', provider: 'cerebras', model: 'qwen-3.8-27b', prompt: 'read' };
    const defaultResponse = await handleAdminProviderEvalRoute(context(defaultBody), defaultBody);
    expect(defaultResponse?.status).toBe(200);
    const calls = (fetch as any).mock.calls;
    expect(JSON.parse(calls[1][1].body)).toMatchObject({ max_completion_tokens: 256 });
    const customBody = { action: 'completion', provider: 'cerebras', model: 'qwen-3.8-27b', prompt: 'read', maxCompletionTokens: 8192, reasoningEffort: 'none' };
    const customResponse = await handleAdminProviderEvalRoute(context(customBody), customBody);
    expect(customResponse?.status).toBe(200);
    expect(JSON.parse(calls[3][1].body)).toMatchObject({ max_completion_tokens: 8192, reasoning_effort: 'none' });
  });
  it('keeps the 1000-character prompt default and supports the 6000-character cap', async () => {
    await asAdmin();
    const defaultBody = { action: 'completion', provider: 'cerebras', model: 'qwen-3.8-27b', prompt: 'x'.repeat(1001) };
    const defaultResponse = await handleAdminProviderEvalRoute(context(defaultBody), defaultBody);
    expect(defaultResponse?.status).toBe(400);
    const acceptedBody = { action: 'completion', provider: 'cerebras', model: 'qwen-3.8-27b', prompt: 'x'.repeat(6000), maxPromptChars: 6000 };
    const acceptedResponse = await handleAdminProviderEvalRoute(context(acceptedBody), acceptedBody);
    expect(acceptedResponse?.status).toBe(200);
    const rejectedBody = { ...acceptedBody, prompt: 'x'.repeat(6001) };
    const rejectedResponse = await handleAdminProviderEvalRoute(context(rejectedBody), rejectedBody);
    expect(rejectedResponse?.status).toBe(400);
  });
  it('rejects output limits over 8192 and unsupported reasoning values', async () => {
    await asAdmin();
    const overBody = { action: 'completion', provider: 'cerebras', model: 'qwen-3.8-27b', prompt: 'read', maxCompletionTokens: 8193 };
    const over = await handleAdminProviderEvalRoute(context(overBody), overBody);
    expect(over?.status).toBe(400);
    const effortBody = { action: 'completion', provider: 'cerebras', model: 'qwen-3.8-27b', prompt: 'read', reasoningEffort: 'xhigh' };
    const effort = await handleAdminProviderEvalRoute(context(effortBody), effortBody);
    expect(effort?.status).toBe(400);
  });
});
