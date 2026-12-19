export type DailyQuizRecoverySlot = {
  refreshing?: boolean;
  quizPayload?: { id?: string | null } | null;
  refreshedAt?: string | null;
};

/**
 * A refresh with no payload and no generation timestamp cannot be actively
 * producing a quiz. It is safe to reclaim through the identity-bound RPC.
 */
export function shouldRecoverStalledDailyQuizRefresh(slot: DailyQuizRecoverySlot | null | undefined): boolean {
  return Boolean(slot?.refreshing && !slot?.quizPayload?.id && !slot?.refreshedAt);
}

export const DAILY_SLOT_BOOTSTRAP_ATTEMPTS = 2;

export type DailySlotBootstrapAction = 'use-slot' | 'claim' | 'error';

/**
 * `get_user_daily_quiz_slot_v2` only reads the slot row; the claim RPC is what
 * creates it. An account with no row for its resolved tier (a first visit, or a
 * plan change onto a tier it never used) therefore reads back empty, which is a
 * first-visit state rather than a service failure. Claim before reporting that
 * the daily quiz is unavailable, and stop after a couple of attempts so a broken
 * backend cannot be hammered from the card's poll.
 */
export function dailySlotBootstrapAction(input: {
  hasSlot: boolean;
  emptyResult: boolean;
  attempts: number;
}): DailySlotBootstrapAction {
  if (input.hasSlot) return 'use-slot';
  if (!input.emptyResult) return 'error';
  return input.attempts < DAILY_SLOT_BOOTSTRAP_ATTEMPTS ? 'claim' : 'error';
}
