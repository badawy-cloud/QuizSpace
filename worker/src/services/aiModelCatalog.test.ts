import { describe, expect, it } from 'vitest';
import type { Env } from '../platform';
import { buildModelCatalog } from './aiModelCatalog';
import { GROQ_TEXT_MODEL, INCEPTION_MODEL, NIM_VISION_MODEL, SUBQ_VISION_MODEL, XKIRO_VISION_MODEL, ZAI_VISION_MODEL } from '../providerChain';

describe('buildModelCatalog', () => {
  it('lists the chain in order with the model ids the chain actually sends', () => {
    const catalog = buildModelCatalog({} as Env);
    expect(catalog.map(model => model.model)).toEqual(expect.arrayContaining([
      SUBQ_VISION_MODEL,
      XKIRO_VISION_MODEL,
      INCEPTION_MODEL,
      GROQ_TEXT_MODEL,
      ZAI_VISION_MODEL,
    ]));
    // Gemini is the first reader for anything with an image, NVIDIA NIM the second, then xKiro's free model and
    // its paid fallback: the card lists them in the order the chain asks them.
    expect(catalog[0]).toMatchObject({ provider: 'gemini', tier: 'free' });
    expect(catalog[1]).toMatchObject({ provider: 'nim', model: NIM_VISION_MODEL, tier: 'free' });
    expect(catalog[2]).toMatchObject({ provider: 'xkiro', model: SUBQ_VISION_MODEL, tier: 'free' });
    expect(catalog[3]).toMatchObject({ provider: 'xkiro', model: XKIRO_VISION_MODEL, tier: 'paid' });
  });

  it('marks a provider without a key as not configured, so the card can say why it never answers', () => {
    const catalog = buildModelCatalog({ XKIRO_API_KEY: 'k' } as unknown as Env);
    const xkiro = catalog.find(model => model.provider === 'xkiro');
    const zai = catalog.find(model => model.provider === 'zai');
    const workers = catalog.find(model => model.provider === 'workers-ai');
    expect(xkiro?.configured).toBe(true);
    expect(zai?.configured).toBe(false);
    expect(workers?.configured).toBe(false);
  });

  it('treats the Workers AI binding as the credential it is', () => {
    const catalog = buildModelCatalog({ AI: { run: async () => ({}) } } as unknown as Env);
    expect(catalog.filter(model => model.provider.startsWith('workers-ai')).every(model => model.configured)).toBe(true);
  });
});
