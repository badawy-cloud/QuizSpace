/** Mirrors the Worker rule: AI whiteboard lessons are for Gold and Diamond plans only. The Worker re-checks server-side. */
export function canGenerateWhiteboardLesson(isPremium: boolean | undefined, planName: string | undefined | null): boolean {
  if (!isPremium) return false;
  const p = (planName || '').toLowerCase();
  return p.includes('gold') || p.includes('diamond') || p.includes('ذهب') || p.includes('ماس');
}

/**
 * The membership facts the whiteboard gate reads: the signed-in user's own row in public.users,
 * exactly the columns the Worker reads (worker/src/auth.ts).
 */
export interface WhiteboardMembershipFacts {
  isPremium?: boolean | null;
  planId?: string | null;
  planName?: string | null;
  renewalDate?: string | null;
  isLifetime?: boolean | null;
  isFounder?: boolean | null;
  isSuspended?: boolean | null;
}

/**
 * Same rule the Worker applies to every whiteboard request: premium, not suspended, and either a
 * lifetime/founder plan or a renewal date that has not passed. A lapsed row is not a paid user even
 * when is_premium is still true.
 */
export function isEffectivePaidMembership(facts: WhiteboardMembershipFacts | null | undefined, now = Date.now()): boolean {
  if (!facts || facts.isPremium !== true || facts.isSuspended === true) return false;
  if (facts.isLifetime === true || facts.isFounder === true) return true;
  const renewal = facts.renewalDate;
  if (renewal === null || renewal === undefined || renewal === '') return true;
  const expiry = Date.parse(String(renewal));
  return Number.isFinite(expiry) && expiry > now;
}

/** Gold or Diamond only. Silver and unrecognised plans are excluded, exactly like the Worker. */
export function isGoldOrDiamondPlan(facts: WhiteboardMembershipFacts | null | undefined): boolean {
  if (!facts) return false;
  const planId = String(facts.planId || '').trim().toLowerCase();
  const planName = String(facts.planName || '').trim().toLowerCase();
  if (planId === 'gold' || planId === 'diamond') return true;
  return /gold|diamond|الذهبي|الذهبية|الماسي|الماسية/.test(planName);
}

/**
 * Whether the whiteboard page and its sidebar entry open for this user. It reads the server-verified
 * users row (plan, renewal date, suspension) instead of a cached client flag, and the Worker re-checks
 * the same row before it generates or stores a lesson, so editing the app code cannot grant access.
 */
export function hasWhiteboardAccess(facts: WhiteboardMembershipFacts | null | undefined, now = Date.now()): boolean {
  return isEffectivePaidMembership(facts, now) && isGoldOrDiamondPlan(facts);
}
