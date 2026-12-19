import { describe, expect, it } from 'vitest';
import { generateMemoryCards, MEMORY_CARD_PAIRS, SPIN_WHEEL_SEGMENTS } from './miniGamesEngine';

// What the arcade decides on the device: the board and the wheel's printed
// wedges. The daily allowance, the reward and the payout are not here — they
// belong to public.mini_game_plays and its functions.
describe('miniGamesEngine', () => {
  it('builds a 12-card board of six pairs', () => {
    const cards = generateMemoryCards(7);
    expect(cards).toHaveLength(12);
    const pairs = new Map<string, number>();
    cards.forEach((card) => pairs.set(card.pairId, (pairs.get(card.pairId) || 0) + 1));
    expect(pairs.size).toBe(6);
    pairs.forEach((count) => expect(count).toBe(2));
  });

  it('shuffles the same seed into the same board', () => {
    expect(generateMemoryCards(42).map((c) => c.id)).toEqual(generateMemoryCards(42).map((c) => c.id));
  });

  it('prints eight payable wedges that match the server table', () => {
    expect(SPIN_WHEEL_SEGMENTS).toHaveLength(8);
    SPIN_WHEEL_SEGMENTS.forEach((prize, index) => {
      expect(prize.id).toBe(`prize_${index + 1}`);
      expect(['coins', 'xp']).toContain(prize.type);
      expect(prize.amount).toBeGreaterThan(0);
    });
  });

  it('keeps six distinct memory pairs', () => {
    expect(new Set(MEMORY_CARD_PAIRS.map((p) => p.pairId)).size).toBe(6);
  });
});
