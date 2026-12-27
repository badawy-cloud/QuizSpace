import { describe, expect, it, vi } from 'vitest';
import { anonymousConversationRef, composeGatewayMessage, memberRef, tryCosmoGateway } from './cosmoGateway';

const env: any = { COSMO_GATEWAY_ENABLED: '1', COSMO_GATEWAY_URL: 'https://gateway.example', COSMO_GATEWAY_WAIT_MS: '4000', COSMO_USERREF_SECRET: 'test-secret' };

describe('Cosmo gateway', () => {
  it('uses a stable anonymous per-conversation ref without private identifiers', async () => {
    const a = await anonymousConversationRef('user-secret-id', 'conversation-1');
    const b = await anonymousConversationRef('user-secret-id', 'conversation-1');
    const c = await anonymousConversationRef('user-secret-id', 'conversation-2');
    expect(a).toBe(b); expect(a).not.toBe(c); expect(a).not.toContain('user-secret-id');
  });
  it('names a member the same way in every conversation, and differently from another member', async () => {
    const first = await memberRef('test-secret', 'user-a');
    const again = await memberRef('test-secret', 'user-a');
    const other = await memberRef('test-secret', 'user-b');
    const rotated = await memberRef('another-secret', 'user-a');
    expect(first).toBe(again);
    expect(first).not.toBe(other);
    expect(first).not.toBe(rotated);
    expect(first).toMatch(/^m-[0-9a-f]{32}$/);
    // The account id never appears in what the gateway receives.
    expect(first).not.toContain('user-a');
  });

  it('keeps the turn anonymous when no key is configured, never sending the account id', async () => {
    const fetchFn = vi.fn(async (url: string, init?: any) => {
      if (init?.method === 'POST') {
        const body = JSON.parse(init.body);
        expect(body.user_ref).toMatch(/^cosmo-/);
        return Response.json({ id: 'x', status: 'pending' }, { status: 201 });
      }
      return Response.json({ status: 'done', reply: 'تمام' });
    });
    const noSecret = { ...env, COSMO_USERREF_SECRET: '' };
    const result = await tryCosmoGateway(noSecret, { prompt: 'x', userId: 'user-a', conversationId: 'c1', explain: true }, { fetchFn: fetchFn as any, sleepFn: async () => undefined });
    expect(result?.text).toBe('تمام');
  });

  it('caps composed context to the gateway limit', () => {
    expect(composeGatewayMessage('س'.repeat(5000), [{ role: 'user', content: 'x'.repeat(5000) }]).length).toBeLessThanOrEqual(3900);
  });
  it('posts, polls and returns the assistant reply', async () => {
    let polls = 0;
    const fetchFn = vi.fn(async (url: string, init?: any) => {
      if (init?.method === 'POST') {
        const body = JSON.parse(init.body);
        expect(body.user_ref).toMatch(/^m-[0-9a-f]{32}$/); expect(body.conversation_id).toMatch(/^cosmo-/);
        expect(body.message).toContain('اشرح الخلية');
        return Response.json({ id: '123e4567-e89b-12d3-a456-426614174000', status: 'pending' }, { status: 201 });
      }
      polls++;
      return Response.json(polls < 2 ? { status: 'pending', reply: null } : { status: 'done', reply: 'الخلية وحدة الحياة.' });
    });
    const result = await tryCosmoGateway(env, { prompt: 'اشرح الخلية', userId: 'u1', conversationId: 'c1', explain: true }, { fetchFn: fetchFn as any, sleepFn: async () => undefined });
    expect(result?.text).toContain('الخلية'); expect(polls).toBe(2);
  });
  it('returns null for fallback when the flag is off or gateway fails', async () => {
    expect(await tryCosmoGateway({ ...env, COSMO_GATEWAY_ENABLED: '0' }, { prompt: 'x', userId: 'u', explain: true })).toBeNull();
    const fetchFn = vi.fn(async () => new Response('no', { status: 503 }));
    expect(await tryCosmoGateway(env, { prompt: 'x', userId: 'u', explain: true }, { fetchFn: fetchFn as any })).toBeNull();
  });
});

describe('the gateway is not the default path', () => {
  it('does not take a plain turn that did not ask for it', async () => {
    const fetchFn = vi.fn(async () => Response.json({ id: 'x' }, { status: 201 }));
    // Every ordinary Cosmo message looks like this: no explain flag. It must stay on the server path.
    expect(await tryCosmoGateway(env, { prompt: 'ازيك', userId: 'u1', conversationId: 'c1' }, { fetchFn: fetchFn as any })).toBeNull();
    expect(fetchFn).not.toHaveBeenCalled();
  });
});
