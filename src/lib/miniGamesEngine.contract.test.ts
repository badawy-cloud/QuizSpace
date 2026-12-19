import { describe, expect, it } from 'vitest';
import { generateMemoryCards, MEMORY_CARD_PAIRS, SPIN_WHEEL_SEGMENTS } from './miniGamesEngine';

// The arcade contract: the board and the printed wedges are the device's; the
// allowance, the reward and the payout are the database's. Nothing here counts
// plays on the device any more, because a play that the server did not record
// was never a play.
describe('miniGamesEngine Contract Test', () => {
  describe('generateMemoryCards()', () => {
    it('generates exactly 12 cards forming 6 pairs', () => {
      const cards = generateMemoryCards();
      expect(cards).toHaveLength(12);

      const pairCounts = new Map<string, number>();
      cards.forEach((card) => {
        pairCounts.set(card.pairId, (pairCounts.get(card.pairId) || 0) + 1);
      });

      expect(pairCounts.size).toBe(6);
      for (const count of pairCounts.values()) {
        expect(count).toBe(2);
      }
    });

    it('contains the 6 educational icons: Star, Trophy, Star, BookOpen, Crown, Flame', () => {
      const cards = generateMemoryCards();
      const icons = new Set(cards.map((c) => c.icon));
      expect(icons).toContain('Star');
      expect(icons).toContain('Trophy');
      expect(icons).toContain('BookOpen');
      expect(icons).toContain('Crown');
      expect(icons).toContain('Flame');
    });

    it('initializes all cards with matched = false and unique ids', () => {
      const cards = generateMemoryCards();
      const idSet = new Set(cards.map((c) => c.id));
      expect(idSet.size).toBe(12);
      cards.forEach((card) => {
        expect(card.matched).toBe(false);
        expect(card.label).toBeTruthy();
      });
    });

    it('supports deterministic seeding', () => {
      const cards1 = generateMemoryCards(42);
      const cards2 = generateMemoryCards(42);
      expect(cards1.map((c) => c.id)).toEqual(cards2.map((c) => c.id));
    });

    it('draws the board from the six named pairs', () => {
      expect(MEMORY_CARD_PAIRS).toHaveLength(6);
      const labels = new Set(generateMemoryCards(1).map((c) => c.label));
      MEMORY_CARD_PAIRS.forEach((pair) => expect(labels.has(pair.label)).toBe(true));
    });
  });

  describe('SPIN_WHEEL_SEGMENTS', () => {
    it('has all 8 required Arabic slice prizes defined', () => {
      expect(SPIN_WHEEL_SEGMENTS).toHaveLength(8);
      const labels = SPIN_WHEEL_SEGMENTS.map((s) => s.label);
      expect(labels).toContain('+10 عملات');
      expect(labels).toContain('+25 XP');
      expect(labels).toContain('+50 عملة');
      expect(labels).toContain('+40 XP');
      expect(labels).toContain('+100 XP');
      expect(labels).toContain('+75 عملة');
      expect(labels).toContain('+15 عملة');
      expect(labels).toContain('+60 XP');
    });

    it('numbers the wedges in the order the server rolls them', () => {
      SPIN_WHEEL_SEGMENTS.forEach((prize, index) => {
        expect(prize.id).toBe(`prize_${index + 1}`);
      });
    });
  });
});
