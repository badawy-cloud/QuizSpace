/**
 * Speed scoring, the same in every arcade game. The Flutter app mirrors these
 * bands line for line in mobile_flutter/lib/arcade/speed_score.dart, so a round
 * pays the same stars on the phone and on the site.
 *
 * A game is played against a clock. Finish in the first half of the clock and
 * the points are multiplied up; the middle band pays a little less; the last
 * stretch pays the base; run the clock out and the level pays nothing.
 */
export type SpeedTier = 'fast' | 'middle' | 'slow' | 'timeout';

export const SPEED_MULTIPLIER: Record<SpeedTier, number> = {
  fast: 1.5,
  middle: 1.2,
  slow: 1,
  timeout: 0,
};

export const SPEED_STARS: Record<SpeedTier, number> = {
  fast: 3,
  middle: 2,
  slow: 1,
  timeout: 0,
};

/** Fraction of the clock spent: at or under .5 is fast, at or under .8 middle. */
export function speedTier(elapsedSeconds: number, limitSeconds: number): SpeedTier {
  if (limitSeconds <= 0) return 'slow';
  if (elapsedSeconds >= limitSeconds) return 'timeout';
  const used = Math.max(0, elapsedSeconds) / limitSeconds;
  if (used <= 0.5) return 'fast';
  if (used <= 0.8) return 'middle';
  return 'slow';
}

export function speedScore(basePoints: number, tier: SpeedTier): number {
  return Math.max(0, Math.round(basePoints * SPEED_MULTIPLIER[tier]));
}

export function speedStars(tier: SpeedTier, hintsUsed = 0): number {
  const stars = SPEED_STARS[tier];
  if (stars === 0) return 0;
  return Math.max(1, stars - (hintsUsed > 0 ? 1 : 0));
}

export function speedLabel(tier: SpeedTier, lang: 'ar' | 'en' = 'ar'): string {
  const ar: Record<SpeedTier, string> = {
    fast: 'سريع',
    middle: 'متوسط',
    slow: 'بطيء',
    timeout: 'الوقت خلص',
  };
  const en: Record<SpeedTier, string> = {
    fast: 'Fast',
    middle: 'Steady',
    slow: 'Slow',
    timeout: 'Out of time',
  };
  return lang === 'ar' ? ar[tier] : en[tier];
}

/** The line under the score: what the clock paid this level. */
export function speedSummary(tier: SpeedTier, lang: 'ar' | 'en' = 'ar'): string {
  const multiplier = SPEED_MULTIPLIER[tier];
  if (tier === 'timeout') return lang === 'ar' ? 'الوقت خلص: من غير نقاط' : 'Out of time: no points';
  return lang === 'ar'
    ? `${speedLabel(tier, 'ar')} ×${multiplier}`
    : `${speedLabel(tier, 'en')} ×${multiplier}`;
}
