/**
 * One source of truth for a player's numbers.
 *
 * Before this module every screen derived its own version of the same figure: the dashboard
 * summed completion scores, the achievements page added badge rewards, the analytics page
 * invented 100 XP per solve, the profile guessed coins from the number of quizzes, and the
 * rewards page printed reward points under an "XP" label. The same person therefore had five
 * different XP totals, two different accuracy figures and two "balances" that were not the same
 * currency.
 *
 * The numbers below are the only ones a screen may display, and each one has exactly one owner:
 *
 *   xp        public.users.xp        (written by every submit path, ranked by get_leaderboard)
 *   level     1-100 progression of xp (lib/levelingSystem, 1,000,000 XP at level 100)
 *   points    user_reward_balances.points  (reward currency: games, gifts, challenges)
 *   coins     user_reward_balances.coins   (reward currency, spent in the store)
 *   solved    number of attempts recorded in public.completions
 *   accuracy  mean of the player's best percentage per quiz, the definition public.get_leaderboard uses
 *
 * Points are not XP and are never labelled XP. The rewards ladder level (user_reward_balances.level)
 * is a separate scale with its own name ("مستوى المكافآت"), so it can never be mistaken for the
 * XP level.
 */
import type { QuizCompletion, UserStats } from '../types';
import { getUserLevelInfo, type UserLevelInfo } from './levelingSystem';

/** Fired whenever a balance or an XP award changed, so every screen re-reads the same numbers. */
export const PLAYER_STATS_UPDATED = 'quizspace:player-stats-updated';

export interface PlayerStats {
  userId: string;
  /** public.users.xp - knowledge XP, the only number called XP. */
  xp: number;
  /** 1-100 level derived from xp. */
  level: number;
  levelInfo: UserLevelInfo;
  /** user_reward_balances.points - reward points, never XP. */
  points: number;
  /** user_reward_balances.coins - reward coins. */
  coins: number;
  /** user_reward_balances.level - the rewards ladder, a different scale from the XP level. */
  rewardLevel: number;
  /** Attempts recorded in public.completions. */
  solved: number;
  /** Mean of the player's best percentage per quiz, or null when nothing was solved yet. */
  accuracy: number | null;
  /** Attempts with every question correct. */
  perfect: number;
  /** Best single attempt, as a percentage. */
  best: number;
  /** Quizzes this player published. */
  created: number;
  /** False when the server had nothing for this player yet. */
  hasData: boolean;
  /**
   * True when the read failed, so every number here is unknown rather than zero. Screens show a
   * dash and a retry instead of printing 0 next to a number that was never measured.
   */
  loadFailed?: boolean;
}

export interface CompletionSummary {
  solved: number;
  accuracy: number | null;
  perfect: number;
  best: number;
}

/**
 * The parts of a completions row this module reads. The quiz identity is part of it because the
 * board's accuracy is per quiz: without the key there is no best-per-quiz to average.
 */
type CompletionLike = Pick<QuizCompletion, 'score' | 'totalQuestions'> & {
  totalQuestions?: number;
  total_questions?: number;
  quizId?: string;
  quiz_id?: string;
  id?: string;
};

function readScore(row: CompletionLike | null | undefined): number {
  const n = Number(row?.score);
  return Number.isFinite(n) ? n : 0;
}

function readTotal(row: CompletionLike | null | undefined): number {
  const n = Number(row?.totalQuestions ?? row?.total_questions);
  return Number.isFinite(n) && n > 0 ? n : 0;
}

/**
 * Solved count and accuracy in the one definition the leaderboard uses.
 *
 * The board is computed by public.get_leaderboard, whose current definition is
 * supabase/migrations/20261210133000_leaderboard_frame_and_cover.sql: one row per quiz a taker
 * has attempted holding their best percentage, then the plain mean of those percentages, and
 * solved = the number of distinct quizzes. This function reproduces that, so a profile and the
 * board cannot print two accuracies for one person.
 *
 * The earlier score/total ratio is deliberately not used: it is a different number for the same
 * attempts, and the board is the surface the owner reads beside the profile.
 *
 * solved below still counts every attempt, not distinct quizzes; the profile label says attempts
 * and the board label says quizzes, so the two counts are named apart rather than silently mixed.
 */
export function summarizeCompletions(rows: CompletionLike[] | null | undefined): CompletionSummary {
  const list = Array.isArray(rows) ? rows : [];
  const bestByQuiz = new Map<string, number>();
  let perfect = 0;
  let best = 0;
  list.forEach((row, index) => {
    const s = readScore(row);
    const t = readTotal(row);
    if (t <= 0) return;
    if (s >= t) perfect += 1;
    // The percentage stays unrounded until the mean, exactly as the SQL does it: rounding each
    // attempt first would let a 1/3 attempt read 33 where the board used 33.33, and the two
    // surfaces could disagree by a point. Only the displayed best is rounded.
    const pct = Math.min(100, Math.max(0, (s / t) * 100));
    if (Math.round(pct) > best) best = Math.round(pct);
    // Same key the SQL uses: the quiz, falling back to the attempt id when a row has no quiz.
    const key = String(row.quizId ?? row.quiz_id ?? row.id ?? `#${index}`);
    const prev = bestByQuiz.get(key);
    if (prev === undefined || pct > prev) bestByQuiz.set(key, pct);
  });
  const percentages = Array.from(bestByQuiz.values());
  return {
    solved: list.length,
    accuracy: percentages.length
      ? Math.round(percentages.reduce((sum, pct) => sum + pct, 0) / percentages.length)
      : null,
    perfect,
    best,
  };
}

function toCount(value: unknown): number {
  const n = Number(value);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
}

export function buildPlayerStats(input: {
  userId: string;
  xp?: number | null;
  points?: number | null;
  coins?: number | null;
  rewardLevel?: number | null;
  completions?: CompletionLike[] | null;
  created?: number | null;
  loadFailed?: boolean;
}): PlayerStats {
  const xp = toCount(input.xp);
  const levelInfo = getUserLevelInfo(xp);
  const summary = summarizeCompletions(input.completions);
  return {
    userId: input.userId || '',
    xp,
    level: levelInfo.level,
    levelInfo,
    points: toCount(input.points),
    coins: toCount(input.coins),
    rewardLevel: toCount(input.rewardLevel) || 1,
    solved: summary.solved,
    accuracy: summary.accuracy,
    perfect: summary.perfect,
    best: summary.best,
    created: toCount(input.created),
    hasData: xp > 0 || summary.solved > 0 || toCount(input.points) > 0 || toCount(input.coins) > 0,
    loadFailed: input.loadFailed === true,
  };
}

/** The canonical numbers for a profile row that already carries them. */
export function playerStatsFromUserStats(stats: UserStats | null | undefined): PlayerStats | null {
  if (!stats) return null;
  const built = buildPlayerStats({
    userId: stats.userId,
    xp: stats.xp,
    points: stats.points,
    coins: stats.coins,
    rewardLevel: stats.rewardLevel,
    completions: stats.completions,
    created: Array.isArray(stats.createdQuizzes) ? stats.createdQuizzes.length : 0,
    loadFailed: stats.loadFailed === true,
  });
  // Whole-history counters from public.get_player_stats, when the database answered. Without
  // them the numbers above are computed from whatever attempt rows this client managed to load,
  // which is a different population from the one the board counts (a visitor profile gets one
  // page of attempts). The server's answer wins whenever it is there.
  const counters = stats.counters;
  if (!counters) return built;
  return {
    ...built,
    // Attempts, not distinct quizzes solved: this field is what the profile tiles and the board
    // print, so anything labelling it has to say attempts ("الاختبارات المنجزة"), never "solved".
    solved: counters.attempts,
    accuracy: counters.accuracy,
    perfect: counters.perfect,
    best: counters.best,
    created: counters.quizzesCreated,
  };
}
