import { afterEach, describe, expect, it, vi } from 'vitest';
import { searchWebWithTavily } from './webSearchService';

const env = { TAVILY_API_KEY: 'test-key' } as never;

afterEach(() => { vi.unstubAllGlobals(); });

describe('searchWebWithTavily', () => {
  it('returns markdown-safe links: parentheses encoded, title one line without brackets', async () => {
    const calls: Array<{ init: RequestInit }> = [];
    vi.stubGlobal('fetch', vi.fn(async (_input: unknown, init: RequestInit = {}) => {
      calls.push({ init });
      return new Response(JSON.stringify({
        results: [
          { title: 'Photosynthesis [overview]\nsecond line', url: 'https://en.wikipedia.org/wiki/Photosynthesis_(plant)', content: '  green   plants ' },
          { title: 'Too long', url: `https://example.com/${'a'.repeat(2_100)}`, content: 'x' },
          { title: 'Not http', url: 'javascript:alert(1)', content: 'x' },
        ],
      }), { status: 200, headers: { 'Content-Type': 'application/json' } });
    }));

    const results = await searchWebWithTavily(env, 'photosynthesis');

    expect(results).toEqual([{
      title: 'Photosynthesis overview second line',
      url: 'https://en.wikipedia.org/wiki/Photosynthesis_%28plant%29',
      snippet: 'green plants',
    }]);
    // Awaited on the Cosmo turn: the call carries a deadline signal.
    expect(calls[0].init.signal).toBeInstanceOf(AbortSignal);
  });

  it('ranks official sources first and drops social media when alternatives exist', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({
      results: [
        { title: 'الدولار توداي', url: 'https://www.facebook.com/DollarTady', content: '53.84' },
        { title: 'أسعار الصرف', url: 'https://www.cbe.org.eg/rates', content: '53.50' },
        { title: 'Reuters', url: 'https://www.reuters.com/markets', content: 'steady' },
      ],
    }), { status: 200 })));
    const results = await searchWebWithTavily(env, 'سعر الدولار');
    expect(results.map(r => r.url)).toEqual([
      'https://www.cbe.org.eg/rates',
      'https://www.reuters.com/markets',
    ]);
  });

  it('treats a non-array results payload as no results, not a crash', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(JSON.stringify({ results: 'nope' }), { status: 200 })));
    await expect(searchWebWithTavily(env, 'x')).resolves.toEqual([]);
  });
});
