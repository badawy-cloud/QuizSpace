import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import {
  SUBQ_VISION_MODEL,
  XKIRO_VISION_MODEL,
  generateWithProviderChain,
  reasoningLevelFor,
  resetProviderHealth,
  streamProviderText,
  temperatureFor,
  xkiroChatBody,
} from './providerChain';
import { resetKeyHealth } from './providerKeys';

const baseEnv = {
  SUPABASE_URL: 'https://test-project.supabase.co',
  SUPABASE_ANON_KEY: 'test-anon-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
  XKIRO_API_KEY: 'xk-live-0123456789abcdef',
};

type FetchCall = { url: string; body: Record<string, any> };

function stubFetch(responder: (body: Record<string, any>, url: string) => Response) {
  const calls: FetchCall[] = [];
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init: RequestInit = {}) => {
    const url = String(input);
    const body = JSON.parse(String(init.body || '{}'));
    calls.push({ url, body });
    return responder(body, url);
  }));
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
  return calls;
}

function jsonResponse(payload: unknown, status = 200) {
  return new Response(JSON.stringify(payload), { status, headers: { 'Content-Type': 'application/json' } });
}

function textResponse(content: string) {
  return jsonResponse({ choices: [{ message: { content } }] });
}

const TEXT_MESSAGES = [{ role: 'user', content: 'اكتب سؤالًا عن نهر النيل.' }];
const IMAGE_MESSAGES = [{
  role: 'user',
  content: [
    { type: 'text', text: 'انسخ النص في الصفحة.' },
    { type: 'image_url', image_url: { url: 'data:image/png;base64,iVBORw0KGgo=' } },
  ],
}];

beforeEach(() => { resetProviderHealth(); resetKeyHealth(); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe('the named model gets a request it accepts', () => {
  it('never sends a reasoning level the model cannot take', () => {
    expect(reasoningLevelFor(SUBQ_VISION_MODEL, 'none')).toBe('low');
    expect(reasoningLevelFor(SUBQ_VISION_MODEL, 'medium')).toBe('low');
    expect(reasoningLevelFor(SUBQ_VISION_MODEL, 'high')).toBe('high');
    expect(reasoningLevelFor(SUBQ_VISION_MODEL, 'max')).toBe('max');
    // The model that served before the switch accepts all of them unchanged.
    expect(reasoningLevelFor(XKIRO_VISION_MODEL, 'none')).toBe('none');
    expect(reasoningLevelFor(XKIRO_VISION_MODEL, 'medium')).toBe('medium');
  });

  it('drops a temperature the model would answer 400 to', () => {
    expect(temperatureFor(SUBQ_VISION_MODEL, 0)).toBeUndefined();
    expect(temperatureFor(SUBQ_VISION_MODEL, 0.4)).toBeUndefined();
    expect(temperatureFor(SUBQ_VISION_MODEL, 1)).toBe(1);
    expect(temperatureFor(SUBQ_VISION_MODEL, undefined)).toBeUndefined();
    expect(temperatureFor(XKIRO_VISION_MODEL, 0)).toBe(0);
  });

  it('builds the body for the model, not for the caller', () => {
    const subq = xkiroChatBody(SUBQ_VISION_MODEL, TEXT_MESSAGES, { temperature: 0, noReasoning: true });
    expect(subq).toMatchObject({ model: SUBQ_VISION_MODEL, reasoning_effort: 'low', include_reasoning: false });
    expect(subq).not.toHaveProperty('temperature');

    const legacy = xkiroChatBody(XKIRO_VISION_MODEL, TEXT_MESSAGES, { temperature: 0, noReasoning: true });
    expect(legacy).toMatchObject({ model: XKIRO_VISION_MODEL, reasoning_effort: 'none', temperature: 0 });
  });

  it('asks the named model first and sends it no temperature, even when the caller sets one', async () => {
    const calls = stubFetch(() => textResponse('{"questions":[]}'));
    const env = { ...baseEnv } as unknown as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES, { temperature: 0, noReasoning: true });

    expect(result.model).toBe(SUBQ_VISION_MODEL);
    expect(calls[0].body).toMatchObject({ model: SUBQ_VISION_MODEL, reasoning_effort: 'low' });
    expect(calls[0].body).not.toHaveProperty('temperature');
  });

  it('keeps the image in the request the named vision model reads', async () => {
    const calls = stubFetch(() => textResponse('نص الصفحة'));
    const env = { ...baseEnv } as unknown as Env;

    const result = await generateWithProviderChain(env, IMAGE_MESSAGES, { max_tokens: 500 });

    expect(result.model).toBe(SUBQ_VISION_MODEL);
    const content = calls[0].body.messages[0].content;
    expect(Array.isArray(content)).toBe(true);
    expect(content.some((part: any) => part?.type === 'image_url')).toBe(true);
  });
});

describe('the model that served before the switch stays as the fallback', () => {
  it('asks the fallback model when the named one refuses the request', async () => {
    const calls = stubFetch((body) => {
      if (body.model === SUBQ_VISION_MODEL) return jsonResponse({ error: { message: 'unsupported parameter', code: 'invalid_request' } }, 400);
      return textResponse('{"questions":[]}');
    });
    const env = { ...baseEnv } as unknown as Env;

    const result = await generateWithProviderChain(env, TEXT_MESSAGES, { temperature: 0.4 });

    expect(result.provider).toBe('xkiro');
    expect(result.model).toBe(XKIRO_VISION_MODEL);
    expect(calls.map(call => call.body.model)).toEqual([SUBQ_VISION_MODEL, XKIRO_VISION_MODEL]);
    // The fallback keeps the caller's temperature: it is the model that accepts it.
    expect(calls[1].body.temperature).toBe(0.4);
  });

  it('names both models when both refuse, instead of blaming one', async () => {
    stubFetch((body) => jsonResponse({ error: `no thanks from ${body.model}` }, 400));
    const env = { ...baseEnv } as unknown as Env;

    await expect(generateWithProviderChain(env, TEXT_MESSAGES)).rejects.toThrow(
      new RegExp(`${SUBQ_VISION_MODEL}[\\s\\S]*then[\\s\\S]*${XKIRO_VISION_MODEL}`),
    );
  });

  it('does not move to the fallback model when the key itself is spent', async () => {
    const calls = stubFetch(() => jsonResponse({ error: 'rate limited' }, 429));
    const env = { ...baseEnv } as unknown as Env;

    await expect(generateWithProviderChain(env, TEXT_MESSAGES)).rejects.toThrow(/429/);
    expect(calls).toHaveLength(1);
    expect(calls[0].body.model).toBe(SUBQ_VISION_MODEL);
  });

  it('streams from the named model with a reasoning level it accepts', async () => {
    const calls = stubFetch(() => new Response(
      `data: ${JSON.stringify({ choices: [{ delta: { content: 'خطوة' } }] })}\n\ndata: [DONE]\n\n`,
      { status: 200, headers: { 'Content-Type': 'text/event-stream' } },
    ));
    const env = { ...baseEnv } as unknown as Env;
    const deltas: string[] = [];

    const served = await streamProviderText(env, TEXT_MESSAGES, { temperature: 0.4, noReasoning: true }, delta => deltas.push(delta), 'xkiro');

    expect(deltas.join('')).toBe('خطوة');
    expect(served.model).toBe(SUBQ_VISION_MODEL);
    expect(calls[0].body).toMatchObject({ model: SUBQ_VISION_MODEL, stream: true, reasoning_effort: 'low', include_reasoning: false });
    expect(calls[0].body).not.toHaveProperty('temperature');
  });
});
