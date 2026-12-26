/**
 * A per-member daily ceiling on feedback messages.
 *
 * The route's per-minute limit lives in one isolate's memory, so it is a local ceiling: a distributed
 * flood can pass it, and every accepted message sends a real email to the owner's inbox. This counts
 * the member's own rows for the current UTC day, a number every isolate agrees on.
 *
 * Counted from feedback_reports, the archive the route already writes, so no new table and no new
 * column. When the counter cannot be read - no service key, no table yet, a 5xx - the message is
 * allowed: this route's cost is an email, not a model call, and an unreadable counter must not
 * silence a member. That is the same trade aiDailyCaps makes for its cheap kinds, with the same loud
 * log line so an unreadable counter is visible rather than silent.
 */
import type { Env } from './platform';
import { rest } from './notificationEmails';
import { apiFailureFrom } from './apiFailure';

export const FEEDBACK_DAILY_CAP = 20;

export interface FeedbackCapVerdict {
  /** False only when the member is known to be at the cap. */
  ok: boolean;
  /** Rows counted today, or null when the count could not be read. */
  used: number | null;
}

/** Midnight UTC of the day the given moment falls in, as the filter PostgREST needs. */
export function utcDayStart(now: Date): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())).toISOString();
}

export async function checkFeedbackDailyCap(
  env: Env,
  userId: string,
  now: Date = new Date(),
): Promise<FeedbackCapVerdict> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY) return { ok: true, used: null };
  // The column is a uuid; a non-uuid id can only be a guest, and guests never reach this route.
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(userId)) return { ok: true, used: null };
  try {
    // Range 0..cap-1 is enough to answer the question: a member at the cap returns cap rows, and the
    // read never walks a long history.
    const path = `feedback_reports?select=id&user_id=eq.${encodeURIComponent(userId)}&created_at=gte.${encodeURIComponent(utcDayStart(now))}`;
    const response = await rest(env, path, { headers: { Range: `0-${FEEDBACK_DAILY_CAP - 1}` } });
    if (!response.ok) throw new Error(await apiFailureFrom('feedback cap read answered', response));
    const rows = await response.json() as unknown;
    const used = Array.isArray(rows) ? rows.length : 0;
    return { ok: used < FEEDBACK_DAILY_CAP, used };
  } catch (error) {
    console.error('feedback daily cap unavailable, allowing the message (fail-open)', {
      user_id: userId,
      error: error instanceof Error ? error.message : String(error),
    });
    return { ok: true, used: null };
  }
}
