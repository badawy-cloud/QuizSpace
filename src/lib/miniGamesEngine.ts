import { MiniGameId, MiniGameSession } from '../types';
export type { MiniGameId, MiniGameSession };

/**
 * Deterministic integer hash from a date string (e.g. YYYY-MM-DD).
 */
export function hashDateString(dateStr: string): number {
  let hash = 0;
  for (let i = 0; i < dateStr.length; i++) {
    hash = (hash << 5) - hash + dateStr.charCodeAt(i);
    hash |= 0;
  }
  return Math.abs(hash);
}

/**
 * Deterministically shuffles an array using a numeric seed.
 */
export function seededShuffle<T>(array: T[], seed: number): T[] {
  const result = [...array];
  let currentSeed = seed;
  for (let i = result.length - 1; i > 0; i--) {
    currentSeed = (currentSeed * 9301 + 49297) % 233280;
    const rnd = currentSeed / 233280;
    const j = Math.floor(rnd * (i + 1));
    [result[i], result[j]] = [result[j], result[i]];
  }
  return result;
}

// ---------------------------------------------------------------------------
// Memory match scoring
// ---------------------------------------------------------------------------

/**
 * What one matched pair adds to the round's score.
 *
 * The server pays 25% of the capped score in coins and 40% in XP, with the score capped at 1600
 * (public.mini_game_plays_prepare). The old weights here were 100 per combo step and 5 per
 * remaining second, which put a perfect round at about 2,955 and a slow full clear at about 2,715:
 * both hit the ceiling, so every round that cleared five pairs or more paid the same 400 coins and
 * 640 XP whatever the player did. These weights keep the best round at the ceiling and let the
 * rest fall below it: a perfect round lands at about 1,698 and still pays 400 / 640, a slow full
 * clear pays about 352 / 564, a five-pair round about 322 / 516.
 */
export function cosmicMatchPairScore(combo: number, timeLeft: number): number {
  return 32 * Math.max(1, combo) + 6 * Math.max(0, timeLeft);
}

// ---------------------------------------------------------------------------
// Memory match board
// ---------------------------------------------------------------------------

export type MemoryCardIcon = 'Star' | 'Trophy' | 'Star' | 'BookOpen' | 'Crown' | 'Flame';

export interface MemoryCard {
  id: string;
  pairId: string;
  label: string;
  icon: MemoryCardIcon;
  matched: boolean;
}

export const MEMORY_CARD_PAIRS: {
  pairId: string;
  label: string;
  icon: MemoryCardIcon;
}[] = [
  { pairId: 'star', label: 'نجم التميز', icon: 'Star' },
  { pairId: 'trophy', label: 'كأس البطولة', icon: 'Trophy' },
  { pairId: 'sparkles', label: 'بريق المعرفة', icon: 'Star' },
  { pairId: 'book', label: 'كتاب الحكمة', icon: 'BookOpen' },
  { pairId: 'crown', label: 'تاج الصدارة', icon: 'Crown' },
  { pairId: 'flame', label: 'شعلة النشاط', icon: 'Flame' },
];

/**
 * Twelve memory cards: six matching pairs with QuizSpace educational icons.
 */
export function generateMemoryCards(seed?: number): MemoryCard[] {
  const cards: MemoryCard[] = [];
  MEMORY_CARD_PAIRS.forEach((item, index) => {
    cards.push({
      id: `card_${item.pairId}_a_${index}`,
      pairId: item.pairId,
      label: item.label,
      icon: item.icon,
      matched: false,
    });
    cards.push({
      id: `card_${item.pairId}_b_${index}`,
      pairId: item.pairId,
      label: item.label,
      icon: item.icon,
      matched: false,
    });
  });

  const shuffleSeed = seed !== undefined ? seed : Date.now();
  return seededShuffle(cards, shuffleSeed);
}

export type SpinPrizeType = 'coins' | 'xp' | 'streak_freeze' | 'mystery' | 'multiplier' | 'badge';

export interface SpinPrize {
  id?: string;
  label: string;
  type: SpinPrizeType;
  amount: number;
  description?: string;
}

// Display order of the daily wheel's wedges. Every wedge is payable: coins or XP
// only, so no wedge shows a prize that does nothing. The server holds the same
// table in the same order with weights in public.lucky_wheel_table() and rolls
// the prize there; the wheel only animates to the index the server returns, so
// keep this list and that function in step.
export const SPIN_WHEEL_SEGMENTS: SpinPrize[] = [
  { id: 'prize_1', label: '+10 عملات', type: 'coins', amount: 10, description: '10 عملات كويز سبيس' },
  { id: 'prize_2', label: '+25 XP', type: 'xp', amount: 25, description: '25 نقطة خبرة' },
  { id: 'prize_3', label: '+50 عملة', type: 'coins', amount: 50, description: '50 عملة كويز سبيس' },
  { id: 'prize_4', label: '+40 XP', type: 'xp', amount: 40, description: '40 نقطة خبرة' },
  { id: 'prize_5', label: '+100 XP', type: 'xp', amount: 100, description: '100 نقطة خبرة ممتازة' },
  { id: 'prize_6', label: '+75 عملة', type: 'coins', amount: 75, description: '75 عملة كويز سبيس' },
  { id: 'prize_7', label: '+15 عملة', type: 'coins', amount: 15, description: '15 عملة كويز سبيس' },
  { id: 'prize_8', label: '+60 XP', type: 'xp', amount: 60, description: '60 نقطة خبرة' },
];
