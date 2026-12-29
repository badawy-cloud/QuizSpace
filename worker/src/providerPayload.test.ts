import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from './platform';
import { generateWithProviderChain, normalizeMessagesFor, payloadKind, providerAcceptsPayload, resetProviderHealth } from './providerChain';
import { resetProviderHealthCache } from './services/providerHealthClient';

// 2026-12-29 matrix root: file parts sent to text/vision providers that
// reject the tag (cerebras/groq 400, nim vision 422) and gemini-3.x
// rejecting thinkingBudget:0 (400 INVALID_ARGUMENT, measured direct).
const doc = [{ role: 'user', content: [{ type: 'text', text: 'read' }, { type: 'file', file: { filename: 'p.pdf', file_data: 'data:application/pdf;base64,JVBERi0xLjQK' } }] }];

beforeEach(() => { resetProviderHealth(); resetProviderHealthCache(); vi.spyOn(console, 'warn').mockImplementation(() => undefined); });
afterEach(() => { vi.unstubAllGlobals(); vi.restoreAllMocks(); });

describe('payload shaping', () => {
  it('classifies and gates document payloads', () => {
    expect(payloadKind(doc as any)).toBe('document');
    expect(payloadKind([{ role: 'user', content: [{ type: 'text', text: 'x' }] }])).toBe('text');
    for (const p of ['cerebras', 'groq', 'zai', 'nim', 'inception', 'workers-ai']) expect(providerAcceptsPayload(p, 'document')).toBe(false);
    for (const p of ['gemini', 'xkiro']) expect(providerAcceptsPayload(p, 'document')).toBe(true);
  });
  it('flattens text parts to a string', () => {
    expect(normalizeMessagesFor('groq', [{ role: 'user', content: [{ type: 'text', text: 'hello' }] }]))
      .toEqual([{ role: 'user', content: 'hello' }]);
  });
  it('document request never calls cerebras/groq/nim, gemini gets thinkingLevel not thinkingBudget', async () => {
    const urls: string[] = []; const bodies: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (input: any, init?: any) => {
      const url = String(input); urls.push(url);
      if (url.includes('generativelanguage')) {
        bodies.push(JSON.parse(String(init?.body || '{}')));
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'page text' }] } }] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    }));
    const env = { GEMINI_API_KEY: 'g', CEREBRAS_API_KEY: 'c', GROQ_API_KEY: 'q', NVIDIA_NIM_API_KEY: 'n', ZAI_API_KEY: 'z' } as unknown as Env;
    const out = await generateWithProviderChain(env, doc as any, { noReasoning: true });
    expect(out.provider).toBe('gemini');
    expect(urls.some(u => /cerebras|groq|nvidia|z\.ai/.test(u))).toBe(false);
    expect(bodies[0].generationConfig.thinkingConfig).toEqual({ thinkingLevel: 'minimal' });
    expect(bodies[0].contents[0].parts).toContainEqual({ inlineData: { mimeType: 'application/pdf', data: 'JVBERi0xLjQK' } });
  });
  it('text request to groq is a plain string, no file tag anywhere', async () => {
    const bodies: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (input: any, init?: any) => {
      const url = String(input);
      if (url.includes('groq')) {
        bodies.push(JSON.parse(String(init?.body || '{}')));
        return new Response(JSON.stringify({ choices: [{ message: { content: 'OK' } }] }), { status: 200 });
      }
      return new Response(JSON.stringify({ error: 'x' }), { status: 500 });
    }));
    const env = { GROQ_API_KEY: 'q' } as unknown as Env;
    const out = await generateWithProviderChain(env, [{ role: 'user', content: [{ type: 'text', text: 'hi' }] }], {});
    expect(out.provider).toBe('groq');
    expect(typeof bodies[0].messages[0].content).toBe('string');
  });
});
