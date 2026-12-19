import { describe, expect, it } from 'vitest';
import { SEEN_OFFERS_KEY, getSeenOfferIds, markOfferSeen, pickUnseenOffer } from './offers';

function memoryStorage(initial: Record<string, string> = {}) {
  const map = new Map(Object.entries(initial));
  return {
    getItem: (key: string) => (map.has(key) ? map.get(key)! : null),
    setItem: (key: string, value: string) => { map.set(key, value); },
    map,
  };
}

describe('offer popup seen-state (per device)', () => {
  it('starts empty and remembers marked offers', () => {
    const storage = memoryStorage();
    expect(getSeenOfferIds(storage)).toEqual([]);
    markOfferSeen('offer-1', storage);
    markOfferSeen('offer-2', storage);
    markOfferSeen('offer-1', storage); // no duplicates
    expect(getSeenOfferIds(storage)).toEqual(['offer-1', 'offer-2']);
    expect(JSON.parse(storage.map.get(SEEN_OFFERS_KEY)!)).toEqual(['offer-1', 'offer-2']);
  });

  it('survives corrupt storage instead of throwing', () => {
    const storage = memoryStorage({ [SEEN_OFFERS_KEY]: '{not json' });
    expect(getSeenOfferIds(storage)).toEqual([]);
  });

  it('handles missing storage (SSR / privacy modes)', () => {
    expect(getSeenOfferIds(null)).toEqual([]);
    expect(markOfferSeen('offer-1', null)).toEqual([]);
  });
});

describe('pickUnseenOffer', () => {
  const offers = [{ id: 'a' }, { id: 'b' }, { id: 'c' }];
  it('returns the first unseen offer in list order', () => {
    expect(pickUnseenOffer(offers, [])?.id).toBe('a');
    expect(pickUnseenOffer(offers, ['a'])?.id).toBe('b');
  });
  it('returns null when every offer was seen', () => {
    expect(pickUnseenOffer(offers, ['a', 'b', 'c'])).toBeNull();
  });
});
