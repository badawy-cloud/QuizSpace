import { describe, expect, it } from 'vitest';
import {
  WORD_HUNTER_CATEGORIES,
  WORD_HUNTER_WORDS,
  wordHunterLengthRange,
  wordHunterLevel,
  wordHunterSeconds,
} from './wordHunterWords';

// بنك «صيّاد الكلمات» عقد: خمس فئات بأسمائها، كلمات كافية للصيد الطويل،
// لا تكرار داخل الفئة، وكل كلمة بين 3 و7 حروف من غير تشكيل حتى تصلح
// بلاطات حروف.
describe('word hunter word bank', () => {
  it('has the five categories, exactly', () => {
    expect(WORD_HUNTER_CATEGORIES).toEqual(['حيوانات', 'فواكه', 'مهن', 'أماكن', 'أدوات']);
    const present = new Set(WORD_HUNTER_WORDS.map((entry) => entry.category));
    expect(present).toEqual(new Set(WORD_HUNTER_CATEGORIES));
  });

  it('holds at least 166 words, spread across every category', () => {
    expect(WORD_HUNTER_WORDS.length).toBeGreaterThanOrEqual(166);
    for (const category of WORD_HUNTER_CATEGORIES) {
      const count = WORD_HUNTER_WORDS.filter((entry) => entry.category === category).length;
      expect(count, category).toBeGreaterThanOrEqual(30);
    }
  });

  it('never repeats a word inside its category', () => {
    for (const category of WORD_HUNTER_CATEGORIES) {
      const words = WORD_HUNTER_WORDS.filter((entry) => entry.category === category).map(
        (entry) => entry.word,
      );
      expect(new Set(words).size, category).toBe(words.length);
    }
  });

  it('keeps every word 3-7 letters with no tashkeel', () => {
    for (const { word } of WORD_HUNTER_WORDS) {
      const letters = Array.from(word);
      expect(letters.length, word).toBeGreaterThanOrEqual(3);
      expect(letters.length, word).toBeLessThanOrEqual(7);
      expect(word, word).not.toMatch(/[ً-ٰٟ]/);
    }
  });

  it('can deal every level of the ladder', () => {
    for (let level = 1; level <= 8; level += 1) {
      const range = wordHunterLengthRange(level);
      const pool = WORD_HUNTER_WORDS.filter((entry) => {
        const length = Array.from(entry.word).length;
        return length >= range.min && length <= range.max;
      });
      expect(pool.length, `level ${level}`).toBeGreaterThanOrEqual(10);
    }
    expect(wordHunterLevel(0)).toBe(1);
    expect(wordHunterLevel(5)).toBe(2);
    expect(wordHunterSeconds(1)).toBeGreaterThan(wordHunterSeconds(6));
    expect(wordHunterSeconds(50)).toBe(15);
  });
});
