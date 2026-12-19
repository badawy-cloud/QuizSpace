/**
 * Stars for كلمة السر.
 *
 * A cleared level is worth one to three stars, and stars buy coins in the
 * store at a fixed rate. The server (award_secret_word_stars and
 * exchange_stars_for_coins) enforces the same caps: three stars a level and
 * nine a day, so what the player sees here is what the database will allow.
 */

export const MAX_STARS_PER_LEVEL = 3;

/** One star is worth this many coins when exchanged. */
export const STAR_COIN_RATE = 20;

/**
 * Stars for a finished level: three for a clean run, two with one hint, one
 * after two hints or more, and none for a level that was not finished.
 */
export function starsForLevel(input: {
  score: number;
  hintsUsed: number;
  wordsFound: number;
  totalWords: number;
}): number {
  if (input.totalWords <= 0) return 0;
  if (input.wordsFound < input.totalWords) return 0;
  if (input.hintsUsed <= 0) return MAX_STARS_PER_LEVEL;
  if (input.hintsUsed === 1) return 2;
  return 1;
}

/** Coins a star balance buys. */
export function starsToCoins(stars: number): number {
  const whole = Math.max(0, Math.floor(stars));
  return whole * STAR_COIN_RATE;
}

/** The smallest star amount that buys at least one coin, and the step after it. */
export function exchangeOptions(totalStars: number): number[] {
  const whole = Math.max(0, Math.floor(totalStars));
  if (whole < 1) return [];
  const options = new Set<number>();
  options.add(1);
  for (let stars = 3; stars <= whole; stars += 3) options.add(stars);
  options.add(whole);
  return [...options].filter((stars) => stars <= whole).sort((a, b) => a - b);
}
