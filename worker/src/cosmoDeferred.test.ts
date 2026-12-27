import { describe, expect, it } from 'vitest';
import {
  DEFERRED_MAX_AGE_MS,
  deferredInstantText,
  deferredIsTooLate,
  deferredDelayText,
  deferredLateText,
  pollDeferredReplies,
  readDeferredState,
} from './cosmoDeferred';
import type { Env } from './platform';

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

function pendingRow(createdAt: string) {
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
