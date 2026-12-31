import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  DEFERRED_MAX_AGE_MS,
  deferredInstantText,
  deferredIsTooLate,
  deferredDelayText,
  deferredLateText,
  createDeferredReply,
  pollDeferredReplies,
  readDeferredState,
} from './cosmoDeferred';
import type { Env } from './platform';
import { resetAgentPoolForTests } from './agentPool';

const env = {
  SUPABASE_URL: 'https://project.supabase.co',
  SUPABASE_SERVICE_ROLE_KEY: 'service-key',
  COSMO_GATEWAY_URL: 'https://gateway.test',
  COSMO_USERREF_SECRET: 'secret',
} as unknown as Env;

interface Call {
  url: string;
  method: string;
  body: unknown;
}

function fakeFetch(handlers: {
  pending: unknown[];
  gateway?: (url: string) => unknown;
  gatewayPending?: unknown[];
  onClaim?: (body: unknown) => void;
  onReply?: (body: unknown) => void;
  onInsert?: (body: unknown) => void;
  onPatch?: (body: unknown) => void;
}) {
  const calls: Call[] = [];
  const fetchFn = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    const method = String(init?.method || 'GET').toUpperCase();
    const body = init?.body ? JSON.parse(String(init.body)) : null;
    calls.push({ url, method, body });
    const json = (value: unknown, status = 200) =>
      new Response(JSON.stringify(value), { status, headers: { 'content-type': 'application/json' } });
    if (url.includes('metadata->deferred->>status=eq.pending')) return json(handlers.pending);
    if (url.includes('/v1/assistant/pending')) return json({ messages: handlers.gatewayPending ?? [] });
    if (url.includes('/v1/assistant/claim')) { handlers.onClaim?.(body); return json({ id: (body as any)?.id, status: 'claimed', claim_token: 'c' }); }
    if (url.includes('/v1/assistant/reply')) { handlers.onReply?.(body); return json({ id: (body as any)?.id, status: 'done' }); }
    if (url.includes('/v1/messages/')) return json(handlers.gateway ? handlers.gateway(url) : { status: 'pending' });
    if (url.includes('/rest/v1/cosmo_messages') && method === 'POST') {
      handlers.onInsert?.(body);
      return new Response('', { status: 201 });
    }
    if (url.includes('/rest/v1/cosmo_messages') && method === 'PATCH') {
      handlers.onPatch?.(body);
      return new Response('', { status: 204 });
    }
    return json({});
  }) as unknown as typeof fetch;
  return { fetchFn, calls };
}

function pendingRow(createdAt: string, extra: Record<string, unknown> = {}) {
  return {
    id: 'row-1',
    user_id: 'user-1',
    conversation_id: 'conv-1',
    client_message_id: 'msg-1',
    text: 'استلمت الملف',
    created_at: createdAt,
    metadata: {
      deferred: {
        status: 'pending',
        kind: 'file',
        gatewayId: 'gw-1',
        gatewayConversation: 'anon-1',
        createdAt,
        ...extra,
      },
    },
  };
}

describe('deferred turns', () => {
  it('answers at once with one honest sentence per kind, and no emoji', () => {
    const file = deferredInstantText('file');
    const voice = deferredInstantText('voice');
    expect(file).toContain('استلمت الملف');
    expect(voice).toContain('الصوتية');
    expect(file).not.toBe(voice);
    for (const text of [file, voice, deferredLateText()]) {
      expect(text).not.toMatch(/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u);
    }
  });

  it('keeps the 30 minute window and closes what is past it', () => {
    const created = new Date(1_700_000_000_000).toISOString();
    expect(deferredIsTooLate(created, 1_700_000_000_000 + DEFERRED_MAX_AGE_MS - 1000)).toBe(false);
    expect(deferredIsTooLate(created, 1_700_000_000_000 + DEFERRED_MAX_AGE_MS + 1000)).toBe(true);
    expect(deferredIsTooLate('not a date', Date.now())).toBe(true);
  });

  it('reads no state from a row that has none', () => {
    expect(readDeferredState({ metadata: null })).toBeNull();
    expect(readDeferredState({ metadata: { createdQuiz: {} } })).toBeNull();
  });

  it('writes the explanation as its own message and closes the turn', async () => {
    const created = new Date(Date.now() - 60_000).toISOString();
    let inserted: any = null;
    let patched: any = null;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created)],
      gateway: () => ({ status: 'done', reply: 'الشرح الكامل' }),
      onInsert: body => { inserted = body; },
      onPatch: body => { patched = body; },
    });
    const result = await pollDeferredReplies(env, { fetchFn, now: () => Date.now() });
    expect(result).toEqual({ checked: 1, delivered: 1, closed: 0 });
    // The reply is a normal Cosmo message in the same conversation, with an id derived from the row,
    // so a repeated poll cannot make a second one.
    expect(inserted).toMatchObject({
      user_id: 'user-1',
      conversation_id: 'conv-1',
      role: 'cosmo',
      text: 'الشرح الكامل',
      client_message_id: 'deferred-row-1',
    });
    expect(patched.metadata.deferred.status).toBe('done');
  });

  it('sends one delay update while the explanation is still running', async () => {
    const created = new Date(Date.now() - 90_000).toISOString();
    let inserted: any = null;
    let patched: any = null;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created)],
      gateway: () => ({ status: 'pending', delay_message: deferredDelayText() }),
      onInsert: body => { inserted = body; },
      onPatch: body => { patched = body; },
    });
    const result = await pollDeferredReplies(env, { fetchFn, now: () => Date.now() });
    expect(result).toEqual({ checked: 1, delivered: 0, closed: 0 });
    expect(inserted).toMatchObject({ text: deferredDelayText(), client_message_id: 'deferred-delay-row-1' });
    expect(patched.metadata.deferred.delayNoticeAt).toBeTruthy();
    expect(patched.metadata.deferred.status).toBe('pending');
  });

  it('tells the member instead of staying silent past the window', async () => {
    const created = new Date(Date.now() - DEFERRED_MAX_AGE_MS - 60_000).toISOString();
    let inserted: any = null;
    let gatewayAsked = false;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created)],
      gateway: () => { gatewayAsked = true; return { status: 'pending' }; },
      onInsert: body => { inserted = body; },
    });
    const result = await pollDeferredReplies(env, { fetchFn, now: () => Date.now() });
    expect(result.closed).toBe(1);
    expect(inserted.text).toBe(deferredLateText());
    expect(gatewayAsked).toBe(false);
  });
});

describe('deferred turns answered by the pool agent', () => {
  it('claims the pending file turn, explains it with its own context, and delivers in the same conversation', async () => {
    resetAgentPoolForTests();
    const poolEnv = { ...env, COSMO_ASSISTANT_TOKEN: 'assistant-test' } as unknown as Env;
    const created = new Date(Date.now() - 30_000).toISOString();
    let inserted: any = null;
    let claimed: any = null;
    let replied: any = null;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created, { requestId: 'req-1' })],
      gateway: () => ({ status: 'pending' }),
      gatewayPending: [{
        id: 'gw-1', message: 'سياق المحادثة: موضوعنا الخلية\nاشرح الملف المرفق',
        conversation_id: 'anon-1', request_id: 'req-1',
      }],
      onClaim: body => { claimed = body; },
      onReply: body => { replied = body; },
      onInsert: body => { inserted = body; },
    });
    const result = await pollDeferredReplies(poolEnv, {
      fetchFn,
      now: () => Date.now(),
      callModel: async prompt => {
        expect(prompt).toContain('موضوعنا الخلية');
        expect(prompt).not.toContain('الجاذبية');
        return { text: 'شرح الملف: الخلية وحدة البناء.' };
      },
    });
    expect(result).toEqual({ checked: 1, delivered: 1, closed: 0 });
    expect(claimed).toEqual({ id: 'gw-1' });
    expect(replied).toMatchObject({ id: 'gw-1', reply: 'شرح الملف: الخلية وحدة البناء.' });
    expect(inserted).toMatchObject({
      conversation_id: 'conv-1',
      text: 'شرح الملف: الخلية وحدة البناء.',
      client_message_id: 'deferred-row-1',
    });
  });

  it('appends a spoken player link when the member asked for a voice explanation', async () => {
    resetAgentPoolForTests();
    const poolEnv = { ...env, COSMO_ASSISTANT_TOKEN: 'assistant-test' } as unknown as Env;
    const created = new Date(Date.now() - 30_000).toISOString();
    let inserted: any = null;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created, { requestId: 'req-1', wantsAudio: true })],
      gateway: () => ({ status: 'pending' }),
      gatewayPending: [{
        id: 'gw-1', message: 'اشرح الملف ورد صوتي',
        conversation_id: 'anon-1', request_id: 'req-1',
      }],
      onInsert: body => { inserted = body; },
    });
    const result = await pollDeferredReplies(poolEnv, {
      fetchFn,
      now: () => Date.now(),
      callModel: async () => ({ text: 'شرح الملف كامل هنا.' }),
      media: {
        synthesize: async () => ({ bytes: new ArrayBuffer(8), contentType: 'audio/wav' }),
        storeFile: async () => 'deferred/user-1/voice.b64.wav',
      },
    });
    expect(result.delivered).toBe(1);
    expect(inserted.text).toContain('[اسمع الشرح](');
    expect(inserted.text).toContain('/api/ai/file/deferred/user-1/voice.b64.wav?t=');
    expect(inserted.text).not.toMatch(/(^|\s)https?:\/\/[^\s]*voice\.b64\.wav/);
  });

  it('does not claim a job whose ids do not match this row', async () => {
    resetAgentPoolForTests();
    const poolEnv = { ...env, COSMO_ASSISTANT_TOKEN: 'assistant-test' } as unknown as Env;
    const created = new Date(Date.now() - 30_000).toISOString();
    let claimAttempted = false;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created, { requestId: 'req-1' })],
      gateway: () => ({ status: 'pending' }),
      gatewayPending: [{
        id: 'gw-1', message: 'محادثة تانية خالص',
        conversation_id: 'anon-OTHER', request_id: 'req-OTHER',
      }],
      onClaim: () => { claimAttempted = true; },
    });
    const result = await pollDeferredReplies(poolEnv, {
      fetchFn,
      now: () => Date.now(),
      callModel: async () => ({ text: 'should not run' }),
    });
    expect(result).toEqual({ checked: 1, delivered: 0, closed: 0 });
    expect(claimAttempted).toBe(false);
  });

  it('never claims with a model in personal-Muse mode; the cron only delivers', async () => {
    resetAgentPoolForTests();
    const personalEnv = { ...env, COSMO_ASSISTANT_TOKEN: 'assistant-token', PERSONAL_MUSE_GATEWAY_MODE: '1' } as unknown as Env;
    const created = new Date(Date.now() - 30_000).toISOString();
    let claimAttempted = false;
    let modelRan = false;
    const { fetchFn } = fakeFetch({
      pending: [pendingRow(created, { requestId: 'req-1' })],
      gateway: () => ({ status: 'pending' }),
      gatewayPending: [{
        id: 'gw-1', message: 'اشرح الملف المرفق',
        conversation_id: 'anon-1', request_id: 'req-1',
      }],
      onClaim: () => { claimAttempted = true; },
    });
    const result = await pollDeferredReplies(personalEnv, {
      fetchFn,
      now: () => Date.now(),
      callModel: async () => { modelRan = true; return { text: 'should not run' }; },
    });
    expect(result).toEqual({ checked: 1, delivered: 0, closed: 0 });
    expect(claimAttempted).toBe(false);
    expect(modelRan).toBe(false);
  });
});


describe('deferred insert ownership', () => {
  afterEach(() => vi.unstubAllGlobals());
  const start = async (owned: boolean) => {
    // Plan-tier read uses the global fetch; keep it off the network.
    vi.stubGlobal('fetch', vi.fn(async () => new Response('[]', { status: 200, headers: { 'content-type': 'application/json' } })));
    let inserted: any = null;
    const fetchFn = (async (input: string | URL | Request, init?: RequestInit) => {
      const url = String(input);
      const method = String(init?.method || 'GET').toUpperCase();
      if (url.includes('/rest/v1/cosmo_conversations')) {
        // Ownership is verified against the caller's own id, not just the conversation id.
        expect(url).toContain('id=eq.conv-foreign');
        expect(url).toContain('user_id=eq.user-1');
        return new Response(JSON.stringify(owned ? [{ id: 'conv-foreign' }] : []), { status: 200, headers: { 'content-type': 'application/json' } });
      }
      if (url.endsWith('/v1/messages') && method === 'POST') {
        return new Response(JSON.stringify({ id: 'gw-1' }), { status: 201, headers: { 'content-type': 'application/json' } });
      }
      if (url.includes('/rest/v1/cosmo_messages') && method === 'POST') {
        inserted = JSON.parse(String(init?.body));
        return new Response('[]', { status: 201, headers: { 'content-type': 'application/json' } });
      }
      return new Response('{}', { status: 200, headers: { 'content-type': 'application/json' } });
    }) as unknown as typeof fetch;
    const result = await createDeferredReply(env, {
      userId: 'user-1', conversationId: 'conv-foreign', clientMessageId: 'msg-1',
      kind: 'file', prompt: 'اشرح الملف', fetchFn,
    });
    expect(result.ok).toBe(true);
    return inserted;
  };
  it('never writes into another member\'s conversation', async () => {
    expect((await start(false)).conversation_id).toBeNull();
  });
  it('keeps the conversation when the caller owns it', async () => {
    expect((await start(true)).conversation_id).toBe('conv-foreign');
  });
});
