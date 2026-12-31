import { invalidateProfileStats } from './db';
import { supabase } from './supabaseClient';
import { highestClearedOf, nextStageAfter } from './secretWordRules';
import { enqueueOfflineEvent, isOnline, newOfflineEventId, registerOfflineHandler } from './offlineQueue';

/**
 * A member's place in the ladder, as the database keeps it.
 *
 * Progress belongs to the account, not the browser: it is read on every open
 * and written on every clear, so a member picks up on any device. Nothing about
 * a clear is decided here. The page sends the stage, the score and the stars it
 * counted; the database checks that the stage is the one that was unlocked,
 * records it once, pays the coins and the XP the same rule has always paid, and
 * hands back the member's new place.
 */

export interface ClearedStage {
  stage: number;
  stars: number;
  clearedAt: string | null;
}

export interface SecretWordProgress {
  cleared: ClearedStage[];
  highestCleared: number;
  nextStage: number;
  /** Completed stages since the last ad played. */
  stagesSinceAd: number;
  totalStars: number;
}

export type ClearRefusal = 'locked' | 'unknown_stage' | 'unauthenticated' | 'unavailable';

export interface StageClearOutcome {
  ok: boolean;
  reason: ClearRefusal | null;
  stage: number;
  alreadyCleared: boolean;
  /** A retry of the clear that already paid: the amounts are the original ones. */
  duplicate?: boolean;
  coinsAwarded: number;
  xpAwarded: number;
  starsAwarded: number;
  progress: SecretWordProgress | null;
}

function num(value: unknown): number {
  const n = Number(value);
  return Number.isFinite(n) ? n : 0;
}

/** Reads a progress payload from the database into the shape the game uses. */
export function readProgress(value: unknown): SecretWordProgress | null {
  if (!value || typeof value !== 'object') return null;
  const row = value as Record<string, unknown>;
  const clearedRows = Array.isArray(row.cleared) ? row.cleared : [];
  const cleared: ClearedStage[] = clearedRows
    .map((entry) => {
      if (!entry || typeof entry !== 'object') return null;
      const stage = num((entry as Record<string, unknown>).stage);
      if (!stage) return null;
      return {
        stage,
        stars: num((entry as Record<string, unknown>).stars),
        clearedAt: ((entry as Record<string, unknown>).cleared_at as string | undefined) ?? null,
      };
    })
    .filter((entry): entry is ClearedStage => entry !== null)
    .sort((a, b) => a.stage - b.stage);

  const highest = row.highest_cleared === undefined ? highestClearedOf(cleared.map((s) => s.stage)) : num(row.highest_cleared);
  return {
    cleared,
    highestCleared: highest,
    nextStage: row.next_stage === undefined ? nextStageAfter(highest) : num(row.next_stage) || nextStageAfter(highest),
    stagesSinceAd: num(row.stages_since_ad),
    totalStars: num(row.total_stars),
  };
}

/**
 * The last ladder read this page made.
 *
 * The hub and the game are two mounts of the same read: without this, opening the room
 * starts the request from scratch and the card waits on it. With it the room paints the
 * ladder it already knows and refreshes behind the paint, so a member who is on stage 7
 * never sees a blank or a fallback while the network catches up.
 */
let cachedProgress: SecretWordProgress | null = null;
let progressInFlight: Promise<SecretWordProgress | null> | null = null;

export function cachedSecretWordProgress(): SecretWordProgress | null {
  return cachedProgress;
}

export function rememberSecretWordProgress(progress: SecretWordProgress | null): void {
  if (progress) cachedProgress = progress;
}

/**
 * Starts the ladder read without waiting for the profile, the hub, or anything else.
 * Concurrent callers share one request, so the hub's prefetch and the game's own read
 * cost the backend once.
 */
export function prefetchSecretWordProgress(): Promise<SecretWordProgress | null> {
  if (progressInFlight) return progressInFlight;
  progressInFlight = fetchSecretWordProgress()
    .then((progress) => {
      rememberSecretWordProgress(progress);
      progressInFlight = null;
      return progress;
    })
    .catch(() => {
      progressInFlight = null;
      return null;
    });
  return progressInFlight;
}

/** Where the member left off. Null when the database did not answer. */
export async function fetchSecretWordProgress(): Promise<SecretWordProgress | null> {
  try {
    const { data, error } = await supabase.rpc('secret_word_progress');
    if (error || !data) return null;
    return readProgress(data);
  } catch {
    return null;
  }
}

/**
 * Records a cleared stage. The database decides whether the stage was open,
 * whether it pays, and how much; the page only says what it played.
 */
export async function clearSecretWordStage(
  stage: number,
  score: number,
  hintsUsed: number,
  wrongAttempts: number,
  options: { fromQueue?: boolean; clientEventKey?: string } = {},
): Promise<StageClearOutcome> {
  const refused = (reason: ClearRefusal): StageClearOutcome => ({
    ok: false,
    reason,
    stage,
    alreadyCleared: false,
    coinsAwarded: 0,
    xpAwarded: 0,
    starsAwarded: 0,
    progress: null,
  });

  // The clear's idempotency key is minted before the first send and rides
  // every retry, so a response lost after the server paid replays as the
  // original result instead of a second payout. The stage gate on the
  // server still refuses paying a cleared stage again under a fresh key.
  const clientEventKey = options.clientEventKey || newOfflineEventId();
  // The stage is cleared on the board; the server records and pays
  // it when the connection returns. Queued offline and when the
  // online send itself fails, which used to lose the clear.
  const queue = () => {
    if (!options.fromQueue) {
      enqueueOfflineEvent('secret_word_clear', {
        stage,
        score,
        hintsUsed,
        wrongAttempts,
        client_event_key: clientEventKey,
        dedupe_key: `secret_word_stage_${stage}`,
      }, { id: clientEventKey });
    }
  };
  if (!isOnline()) {
    queue();
    return refused('unavailable');
  }

  try {
    const args = {
      p_stage: Math.max(1, Math.round(Number(stage) || 0)),
      p_score: Math.max(0, Math.round(Number(score) || 0)),
      // The stars are the database's to work out from these two counts, so a
      // guessed password cannot be worth more than a clean solve.
      p_hints: Math.max(0, Math.round(Number(hintsUsed) || 0)),
      p_wrong: Math.max(0, Math.round(Number(wrongAttempts) || 0)),
    };
    let { data, error } = await supabase.rpc('secret_word_clear_stage', {
      ...args,
      p_client_event_key: clientEventKey,
    });
    if (error && (error.code === 'PGRST202' || /p_client_event_key/.test(error.message || ''))) {
      // The idempotency migration is not applied yet: the old clear still
      // records and pays; only the original-result replay waits.
      ({ data, error } = await supabase.rpc('secret_word_clear_stage', args));
    }
    if (error) {
      if (error.code !== 'PGRST301') queue();
      return refused(error.code === 'PGRST301' ? 'unauthenticated' : 'unavailable');
    }
    if (!data || typeof data !== 'object') return refused('unavailable');
    const row = data as Record<string, unknown>;
    if (row.ok !== true) {
      const reason = String(row.reason || '');
      const known: ClearRefusal[] = ['locked', 'unknown_stage', 'unauthenticated'];
      return refused(known.includes(reason as ClearRefusal) ? (reason as ClearRefusal) : 'unavailable');
    }
    // The clear moved coins, stars and XP on the account, so every cached copy of
    // the profile is older than it now.
    invalidateProfileStats();
    return {
      ok: true,
      reason: null,
      stage: num(row.stage) || stage,
      alreadyCleared: row.already_cleared === true,
      duplicate: row.duplicate === true,
      coinsAwarded: num(row.coins_awarded),
      xpAwarded: num(row.xp_awarded),
      starsAwarded: num(row.stars_awarded),
      progress: readProgress(row.progress),
    };
  } catch {
    queue();
    return refused('unavailable');
  }
}

/** Moves the ad cursor to this point in the ladder, so the count starts again. */
export async function acknowledgeSecretWordAd(stage: number): Promise<SecretWordProgress | null> {
  try {
    const { data, error } = await supabase.rpc('secret_word_ack_ad', {
      p_stage: Math.max(0, Math.round(Number(stage) || 0)),
    });
    if (error || !data) return null;
    return readProgress(data);
  } catch {
    return null;
  }
}


registerOfflineHandler('secret_word_clear', async (event) => {
  const outcome = await clearSecretWordStage(
    Number(event.payload.stage || 0),
    Number(event.payload.score || 0),
    Number(event.payload.hintsUsed || 0),
    Number(event.payload.wrongAttempts || 0),
    { fromQueue: true, clientEventKey: String(event.payload.client_event_key || event.id) },
  );
  if (outcome.ok || outcome.alreadyCleared) return 'done';
  return outcome.reason === 'unavailable' && !isOnline() ? 'retry' : 'retry-counted';
});
