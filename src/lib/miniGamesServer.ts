import { supabase } from './supabaseClient';
import { enqueueOfflineEvent, isOnline, newOfflineEventId, registerOfflineHandler } from './offlineQueue';
import { invalidateProfileStats } from './db';
import type { MiniGameId } from '../types';

/**
 * Server-side game plays.
 *
 * A play is a row in public.mini_game_plays. The database sets the day and the
 * reward from the score, pays the coins and the XP into the balance, and hands
 * back what it left behind. Nothing about a play is decided here: the page
 * sends the score and reads what the server did. A refusal is a refusal, never
 * a number the page invented.
 *
 * Policy (Youssef, 2026-12-13): level games are playable and pay rewards all
 * the time — no daily cap, no lockout, no «محاولات اليوم» anywhere in the UI.
 * Only the one-shot stations (عجلة الحظ, صندوق الغموض) stay once ever, and
 * they ride their own claim paths, not this one. The allowance shape below
 * survives only as internal plumbing: the server still returns it with a
 * claim outcome, and CosmicMatch reads the play count out of it to key its
 * star award. It must never gate or label a level game again.
 */
export const UNLIMITED_LEVEL_GAMES: ReadonlySet<string> = new Set([
  'secret_word',
  'cosmic_match',
  'word_hunter',
  'missing_letters',
  'sequence_challenge',
]);

export function isUnlimitedLevelGame(gameId: string): boolean {
  return UNLIMITED_LEVEL_GAMES.has(gameId);
}
/** Internal only — see the policy note above. Never render this for a level game. */
export interface GameAllowance {
  remainingPlays: number;
  maxDailyPlays: number;
  canPlay: boolean;
  /** Level games: true, with remaining/max at -1 and playsToday the real count. */
  unlimited?: boolean;
  playsToday?: number;
}

export type PlayRefusal = 'daily_limit' | 'unauthenticated' | 'unknown_game' | 'unavailable' | 'queued_offline' | 'no_session' | 'already_claimed_ever';

export interface PlayOutcome {
  ok: boolean;
  reason: PlayRefusal | null;
  coinsAwarded: number;
  xpAwarded: number;
  coins: number;
  points: number;
  level: number;
  xp: number;
  /** Internal plumbing (star-award keying); not a UI number for level games. */
  allowance: GameAllowance | null;
}

const REFUSED: PlayOutcome = {
  ok: false,
  reason: 'unavailable',
  coinsAwarded: 0,
  xpAwarded: 0,
  coins: 0,
  points: 0,
  level: 1,
  xp: 0,
  allowance: null,
};

function readAllowance(value: unknown): GameAllowance | null {
  if (!value || typeof value !== 'object') return null;
  const row = value as Record<string, unknown>;
  const remaining = Number(row.remainingPlays);
  const max = Number(row.maxDailyPlays);
  if (!Number.isFinite(remaining) || !Number.isFinite(max)) return null;
  const playsToday = Number(row.playsToday);
  return {
    remainingPlays: remaining,
    maxDailyPlays: max,
    canPlay: row.canPlay === undefined ? remaining > 0 : Boolean(row.canPlay),
    ...(row.unlimited === undefined ? {} : { unlimited: Boolean(row.unlimited) }),
    ...(Number.isFinite(playsToday) ? { playsToday } : {}),
  };
}

function num(value: unknown): number {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
}

/**
 * Plays left today for a one-shot game, as the database counts them.
 * Level games are unlimited, so they answer null without asking the server:
 * there is no number to show and nothing to lock.
 */
export async function fetchGameAllowance(gameId: MiniGameId): Promise<GameAllowance | null> {
  if (isUnlimitedLevelGame(gameId)) return null;
  try {
    const { data, error } = await supabase.rpc('get_mini_game_allowances');
    if (error || !data) return null;
    return readAllowance((data as Record<string, unknown>)[gameId]);
  } catch {
    return null;
  }
}

/**
 * Server play sessions (2027-01-01): the server issues a session when a
 * run starts and a claim pays only against that live session, with the
 * score capped by server-measured duration. Screens call this at run
 * start; claimGamePlay consumes the stored id. A run started offline has
 * no session and its claim is refused honestly — play stays open, the
 * reward needs a run the server saw begin.
 */
const liveSessions = new Map<string, Promise<string | null>>();

export function startGameSession(gameId: MiniGameId): Promise<string | null> {
  const pending = (async (): Promise<string | null> => {
    if (!isOnline()) return null;
    try {
      const { data, error } = await supabase.rpc('start_mini_game_session', {
        p_game: gameId,
      });
      if (error || !data || typeof data !== 'object') return null;
      const row = data as Record<string, unknown>;
      return row.ok === true && typeof row.session_id === 'string'
        ? row.session_id
        : null;
    } catch {
      return null;
    }
  })();
  liveSessions.set(gameId, pending);
  return pending;
}

async function takeGameSession(gameId: MiniGameId): Promise<string | null> {
  const pending = liveSessions.get(gameId);
  liveSessions.delete(gameId);
  return pending ? pending : null;
}

/**
 * Records a finished run and returns what the server paid for it. Called on
 * every finished level-game run — rewards stay open all the time.
 *
 * Only the score is sent. The day and the reward belong to the row the
 * database writes, and the coins and XP are already on the balance by the
 * time this resolves.
 */
export async function claimGamePlay(
  gameId: MiniGameId,
  score: number,
  options: { clientEventKey?: string; fromQueue?: boolean; sessionId?: string | null } = {},
): Promise<PlayOutcome> {
  // The idempotency key is minted before the first send and rides
  // every retry of this run, so a response lost after the server paid
  // replays as "already judged" instead of paying the run twice.
  const clientEventKey = options.clientEventKey || newOfflineEventId();
  const cleanScore = Math.max(0, Math.round(Number(score) || 0));
  // The session this run started under (explicit from the offline queue,
  // else the one the screen opened at run start). Consumed either way:
  // a session pays once, so it never rides a second run.
  const sessionId = options.sessionId !== undefined
    ? options.sessionId
    : await takeGameSession(gameId);
  const queue = () => {
    if (!options.fromQueue) {
      enqueueOfflineEvent(
        'mini_game_play',
        { game: gameId, score: cleanScore, client_event_key: clientEventKey, session_id: sessionId, dedupe_key: clientEventKey },
        { id: clientEventKey },
      );
    }
  };
  // Offline the run is real but the payout is the server's: queue the
  // intent and let it sync when the connection returns. Level games
  // stay unlimited; only the one-shot stations never queue.
  if (!isOnline()) {
    queue();
    return { ...REFUSED, reason: 'queued_offline' };
  }
  try {
    const { data, error } = await supabase.rpc('claim_mini_game_play', {
      p_game: gameId,
      p_score: cleanScore,
      p_client_event_key: clientEventKey,
      p_session_id: sessionId,
    });
    if (error) {
      if (error.code === 'PGRST301') return { ...REFUSED, reason: 'unauthenticated' };
      // The road failed mid-send; the run may or may not have landed.
      // Queue the retry under the same key and let the server arbitrate.
      queue();
      return { ...REFUSED, reason: options.fromQueue ? 'unavailable' : 'queued_offline' };
    }
    if (!data || typeof data !== 'object') return REFUSED;
    const row = data as Record<string, unknown>;
    if (row.ok !== true) {
      const reason = String(row.reason || 'unavailable');
      const known: PlayRefusal[] = ['daily_limit', 'unauthenticated', 'unknown_game', 'no_session', 'already_claimed_ever'];
      return {
        ...REFUSED,
        reason: known.includes(reason as PlayRefusal) ? (reason as PlayRefusal) : 'unavailable',
        allowance: readAllowance(row.allowance),
      };
    }
    // The server has already paid the coins and the XP into the balance. Every cached copy of the
    // profile is older than that payment, so drop it before anything paints the old chips.
    invalidateProfileStats();
    return {
      ok: true,
      reason: null,
      coinsAwarded: num(row.coins_awarded),
      xpAwarded: num(row.xp_awarded),
      coins: num(row.coins),
      points: num(row.points),
      level: num(row.level) || 1,
      xp: num(row.xp),
      allowance: readAllowance(row.allowance),
    };
  } catch {
    queue();
    return { ...REFUSED, reason: options.fromQueue ? 'unavailable' : 'queued_offline' };
  }
}

/** One short Arabic line for a play the server did not pay, or null when it did. */
export function playRefusalNote(reason: PlayRefusal | null): string | null {
  switch (reason) {
    case 'daily_limit':
      // Level games have no daily cap under the policy above; this refusal can
      // only arrive from a server that has not applied the lifting migration
      // yet. Say the payout could not be made and that play stays open —
      // never present a cap as the game's rule.
      return 'تعذر صرف مكافأة الجولة دي دلوقتي، وتقدر تلعب تاني على طول.';
    case 'no_session':
      return 'المكافأة محتاجة جولة تبدأ والنت شغال عشان السيرفر يسجل بدايتها. العب تاني والنت موجود وهتتحسب.';
    case 'already_claimed_ever':
      return 'دي اتعملت خلاص، مرة واحدة بس لكل حساب.';
    case 'unauthenticated':
      return 'سجل الدخول عشان المكافأة تتحفظ في حسابك.';
    case 'queued_offline':
      return 'نتيجتك محفوظة على الجهاز، وهتتزامن وتتحسب مكافأتها أول ما الإنترنت يرجع.';
    case 'unavailable':
      // The page did not hear back. It cannot claim the play was not recorded or paid: the
      // row and the payout can both have committed before the response was lost.
      return 'تعذر تأكيد الجولة من السيرفر. راجع رصيدك قبل ما تلعب تاني.';
    default:
      return null;
  }
}

// The outbox drains through the same claim the games use, minus the
// queueing branch (the flush only runs while online). A refusal is the
// server judging the run, so the event is finished either way; only a
// dead road keeps it waiting.
registerOfflineHandler('mini_game_play', async (event) => {
  const outcome = await claimGamePlay(
    String(event.payload.game || '') as MiniGameId,
    Number(event.payload.score || 0),
    {
      clientEventKey: String(event.payload.client_event_key || event.id),
      sessionId: typeof event.payload.session_id === 'string' ? event.payload.session_id : null,
      fromQueue: true,
    },
  );
  if (outcome.reason === 'queued_offline') return 'retry';
  if (outcome.reason === 'unavailable') return 'retry-counted';
  return 'done';
});
