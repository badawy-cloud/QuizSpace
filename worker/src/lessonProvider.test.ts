import { afterEach, describe, expect, it, vi } from 'vitest';
import { generateWithProviderChain, SUBQ_VISION_MODEL } from './providerChain';

const ok = (content: string) => new Response(JSON.stringify({ choices: [{ message: { content } }] }), { status: 200 });

describe('text requests that prefer the xKiro vision model', () => {
  afterEach(() => vi.unstubAllGlobals());
  const env = { XKIRO_API_KEY: 'x', INCEPTION_API_KEY: 'i' } as any;

  it('uses xKiro first for text-only prompts when asked', async () => {
    const fetchMock = vi.fn(async () => ok('{"a":1}'));
    vi.stubGlobal('fetch', fetchMock);
    const r = await generateWithProviderChain(env, [{ role: 'user', content: 'hi' }], { preferXkiro: true });
    expect(r).toMatchObject({ provider: 'xkiro', model: SUBQ_VISION_MODEL });
    expect(String((fetchMock.mock.calls[0] as any)[0])).toContain('xkiro.com');
  });
  it('falls back to Inception when xKiro returns nothing', async () => {
    const fetchMock = vi.fn(async (url: string) => (url.includes('xkiro') ? ok('') : ok('{"b":2}')));
    vi.stubGlobal('fetch', fetchMock);
    const r = await generateWithProviderChain(env, [{ role: 'user', content: 'hi' }], { preferXkiro: true });
    expect(r.provider).toBe('inception');
  });
  it('uses Inception first for plain text requests, with xKiro behind it', async () => {
    // The owner asked for Inception first everywhere text is written, so a plain text call no longer
    // starts at xKiro. Asking for xKiro explicitly (preferXkiro) still starts there.
    const fetchMock = vi.fn(async () => ok('{}'));
    vi.stubGlobal('fetch', fetchMock);
    const r = await generateWithProviderChain(env, [{ role: 'user', content: 'hi' }]);
    expect(r.provider).toBe('inception');
    expect(String((fetchMock.mock.calls[0] as any)[0])).toContain('inceptionlabs');
  });
  it('keeps text-only chat and files on Inception when asked, with xKiro as fallback', async () => {
    const fetchMock = vi.fn(async (url: string) => (url.includes('inceptionlabs') ? ok('') : ok('{"c":3}')));
    vi.stubGlobal('fetch', fetchMock);
    const r = await generateWithProviderChain(env, [{ role: 'user', content: 'hi' }], { preferInception: true });
    expect(r.provider).toBe('xkiro');
    expect(String((fetchMock.mock.calls[0] as any)[0])).toContain('inceptionlabs');
  });
});

describe('noReasoning', () => {
  it('asks each provider for the least reasoning it accepts', async () => {
    const bodies: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (_u: string, init: any) => { bodies.push(JSON.parse(init.body)); return ok('{"a":1}'); }));
    await generateWithProviderChain({ XKIRO_API_KEY: 'x', INCEPTION_API_KEY: 'i' } as any, [{ role: 'user', content: 'hi' }], { preferXkiro: true, noReasoning: true });
    // The named xKiro model cannot switch reasoning off (a `none` is a 400), so it gets its lowest level instead.
    expect(bodies[0]).toMatchObject({ reasoning_effort: 'low', include_reasoning: false });
    vi.unstubAllGlobals();
    vi.stubGlobal('fetch', vi.fn(async (_u: string, init: any) => { bodies.push(JSON.parse(init.body)); return ok('{"a":1}'); }));
    await generateWithProviderChain({ INCEPTION_API_KEY: 'i' } as any, [{ role: 'user', content: 'hi' }], { noReasoning: true });
    expect(bodies[1]).toMatchObject({ reasoning_effort: 'instant' });
    vi.unstubAllGlobals();
  });
});

describe('empty completion retry', () => {
  afterEach(() => vi.unstubAllGlobals());
  it('retries Inception once with lower reasoning after an empty reply', async () => {
    const bodies: any[] = [];
    let n = 0;
    vi.stubGlobal('fetch', vi.fn(async (_u: string, init: any) => { bodies.push(JSON.parse(init.body)); return n++ === 0 ? ok('') : ok('{"a":1}'); }));
    const r = await generateWithProviderChain({ INCEPTION_API_KEY: 'i' } as any, [{ role: 'user', content: 'hi' }]);
    expect(r.provider).toBe('inception');
    expect(bodies).toHaveLength(2);
    expect(bodies[0].reasoning_effort).toBe('high');
    expect(bodies[1].reasoning_effort).toBe('medium');
  });
  it('does not retry the same xKiro model when it ran out of tokens', async () => {
    const bodies: any[] = [];
    vi.stubGlobal('fetch', vi.fn(async (u: string, init: any) => {
      if (!u.includes('xkiro')) return ok('{"b":1}');
      bodies.push(JSON.parse(init.body));
      return new Response(JSON.stringify({ choices: [{ finish_reason: 'length', message: { content: '' } }] }), { status: 200 });
    }));
    await generateWithProviderChain({ XKIRO_API_KEY: 'x', INCEPTION_API_KEY: 'i' } as any, [{ role: 'user', content: 'hi' }], { preferXkiro: true });
    // A spent token budget is not worth repeating on the same model, but the fallback model is a different question.
    const models = bodies.map(body => body.model);
    expect(new Set(models).size).toBe(models.length);
  });
});
