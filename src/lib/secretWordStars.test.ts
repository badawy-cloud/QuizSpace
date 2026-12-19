import { describe, expect, it } from 'vitest';
import { exchangeOptions, STAR_COIN_RATE, starsForLevel, starsToCoins } from './secretWordStars';

describe('secretWordStars', () => {
  it('gives three stars for a clean level, fewer with hints, none for an unfinished one', () => {
    expect(starsForLevel({ score: 500, hintsUsed: 0, wordsFound: 7, totalWords: 7 })).toBe(3);
    expect(starsForLevel({ score: 500, hintsUsed: 1, wordsFound: 7, totalWords: 7 })).toBe(2);
    expect(starsForLevel({ score: 500, hintsUsed: 2, wordsFound: 7, totalWords: 7 })).toBe(1);
    expect(starsForLevel({ score: 500, hintsUsed: 9, wordsFound: 7, totalWords: 7 })).toBe(1);
    expect(starsForLevel({ score: 500, hintsUsed: 0, wordsFound: 6, totalWords: 7 })).toBe(0);
    expect(starsForLevel({ score: 0, hintsUsed: 0, wordsFound: 0, totalWords: 0 })).toBe(0);
  });

  it('prices a star at twenty coins', () => {
    expect(STAR_COIN_RATE).toBe(20);
    expect(starsToCoins(3)).toBe(60);
    expect(starsToCoins(-2)).toBe(0);
    expect(starsToCoins(2.7)).toBe(40);
  });

  it('offers the whole bank and a step of three', () => {
    expect(exchangeOptions(0)).toEqual([]);
    expect(exchangeOptions(1)).toEqual([1]);
    expect(exchangeOptions(7)).toEqual([1, 3, 6, 7]);
  });
});
