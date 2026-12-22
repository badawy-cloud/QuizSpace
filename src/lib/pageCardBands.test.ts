import { describe, expect, it } from 'vitest';
import { cardBandsFromRules } from './pageCardBands';

// The rule rows measured on page 1 of his paper, rendered at the width the reader uses: a header
// banner (0-56, 105-202) and then the top and bottom border of each of seven cards.
const PAGE_ONE_RULES = [0, 56, 105, 202, 337, 564, 585, 812, 834, 1061, 1082, 1309, 1331, 1558, 1579, 1806, 1827, 2054];
const PAGE_ONE_HEIGHT = 2405;

describe('the cards on a page', () => {
  it('finds the seven cards on page 1 of his paper', () => {
    const bands = cardBandsFromRules(PAGE_ONE_RULES, PAGE_ONE_HEIGHT);
    expect(bands).toHaveLength(7);
  });

  it('puts each band on its own card, in page order', () => {
    const bands = cardBandsFromRules(PAGE_ONE_RULES, PAGE_ONE_HEIGHT);
    const rows = bands.map(band => [Math.round(band.from * PAGE_ONE_HEIGHT), Math.round(band.to * PAGE_ONE_HEIGHT)]);
    expect(rows[0][0]).toBeLessThanOrEqual(337);
    expect(rows[0][1]).toBeGreaterThanOrEqual(564);
    expect(rows[1][0]).toBeGreaterThanOrEqual(560);
    expect(rows[1][0]).toBeLessThanOrEqual(585);
    expect(rows[6][1]).toBeGreaterThanOrEqual(2054);
    for (let index = 1; index < rows.length; index += 1) {
      expect(rows[index][0]).toBeGreaterThanOrEqual(rows[index - 1][1] - 1);
    }
  });

  it('refuses a page with no rules at all', () => {
    expect(cardBandsFromRules([], PAGE_ONE_HEIGHT)).toEqual([]);
    expect(cardBandsFromRules([10, 20], 0)).toEqual([]);
  });

  it('refuses a page that is one card rather than several', () => {
    expect(cardBandsFromRules([300, 1200], PAGE_ONE_HEIGHT)).toEqual([]);
  });

  it('refuses a page with more cards than it will pay to read', () => {
    // Twenty-four cards on one long page: past the cap, the page is named unread rather than read.
    const many = Array.from({ length: 24 }, (_, index) => 100 + index * 200);
    const tall = { minCardShare: 0.02, headerShare: 0.01 };
    expect(cardBandsFromRules(many, 5000, tall)).toEqual([]);
    expect(cardBandsFromRules(many.slice(0, 20), 5000, tall)).toHaveLength(10);
  });

  it('does not turn a header banner into a card', () => {
    const bands = cardBandsFromRules([0, 56, 105, 202], PAGE_ONE_HEIGHT);
    expect(bands).toEqual([]);
  });

  it('ignores a stray rule too close to another', () => {
    const withStray = [...PAGE_ONE_RULES, 338, 339];
    expect(cardBandsFromRules(withStray, PAGE_ONE_HEIGHT)).toHaveLength(7);
  });
});
