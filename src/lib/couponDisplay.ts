import { supabase, isSupabaseConfigured } from './supabaseClient';
import { createSingleFlight } from './singleFlight';

export type CouponLang = 'ar' | 'en';

/**
 * The coupon the games page advertises. Every field comes from a row in
 * coupon_codes (plus the plan names it points at); nothing here is fixed in code.
 */
export interface DisplayCoupon {
  id: string;
  code: string;
  percent: number;
  /** Plan names read from subscription_plans; empty when the coupon names no plan we can read. */
  planLabel: string;
  /** True when the coupon's plan is the lifetime / VIP one, so the card can carry the VIP badge. */
  vip: boolean;
  /** expiry_date exactly as the row stores it, or null when the coupon has no end date. */
  validTo: string | null;
}

export const COUPON_BAR_VISIBILITY_KEY = 'quizspace_coupon_bar_visible';
export const COUPON_BAR_VISIBILITY_EVENT = 'quizspace:coupon-bar-visibility';

// Exactly the columns the bar draws. This list is also the anon grant: a signed-out visitor may read
// these columns and no others, so asking for '*' is refused for them. Naming is_public here was what
// broke the bar before the column existed - the read answered 400 on every page load - so the column
// now exists in the database and this list is the contract between the two.
const COUPON_COLUMNS = 'id,code,discount_percent,expiry_date,is_active,used_count,max_uses,applicable_plans,is_public';

/** One coupon read at a time: the home bar and the store both ask on the same page load. */
const activeCouponFlights = createSingleFlight<DisplayCoupon | null>({ ttlMs: 0, failureBackoffMs: 3_000 });

/**
 * The same three rules the database applies when a coupon is redeemed
 * (record_coupon_usage): switched off, past expiry_date, or used up means it can
 * no longer be redeemed, so the bar must not advertise it.
 */
export function isCouponRedeemable(
  row: {
    is_active?: boolean | null;
    expiry_date?: string | null;
    used_count?: number | null;
    max_uses?: number | null;
  },
  now: Date = new Date(),
): boolean {
  if (!row.is_active) return false;
  if (row.expiry_date) {
    const expiry = new Date(row.expiry_date).getTime();
    if (Number.isFinite(expiry) && expiry <= now.getTime()) return false;
  }
  const maxUses = Number(row.max_uses ?? 0);
  const usedCount = Number(row.used_count ?? 0);
  return usedCount < maxUses;
}

/** "صالح حتى 31 ديسمبر 2026", built from the row's expiry_date. Null when the row has none. */
export function formatCouponValidity(
  coupon: Pick<DisplayCoupon, 'validTo'>,
  lang: CouponLang = 'ar',
): string | null {
  if (!coupon.validTo) return null;
  const date = new Date(coupon.validTo);
  if (Number.isNaN(date.getTime())) return null;
  const formatted = date.toLocaleDateString(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
    numberingSystem: 'latn',
  });
  return lang === 'ar' ? `صالح حتى ${formatted}` : `Valid until ${formatted}`;
}

async function readPlanLabels(ids: string[], lang: CouponLang): Promise<{ label: string; vip: boolean }> {
  if (ids.length === 0) return { label: '', vip: false };
  const { data, error } = await supabase
    .from('subscription_plans')
    .select('id,name,name_ar,is_lifetime')
    .in('id', ids);
  if (error) {
    console.error('Error loading the coupon plan names:', error.message);
    return { label: '', vip: false };
  }
  const byId = new Map((data || []).map((plan: any) => [String(plan.id), plan]));
  const plans = ids.map((id) => byId.get(id)).filter(Boolean) as any[];
  const names = plans
    .map((plan) => (lang === 'ar' ? plan.name_ar || plan.name : plan.name || plan.name_ar))
    .filter(Boolean) as string[];
  return {
    label: names.join(' · '),
    vip: plans.some((plan) => Boolean(plan.is_lifetime) || /vip/i.test(String(plan.name || ''))),
  };
}

/**
 * The one coupon the games page advertises: the public (is_public), active,
 * unexpired, not-yet-used-up row with the biggest discount. Private coupons
 * are never advertised — RLS hides them too, this filter keeps the intent
 * explicit. Null means "no bar", which is a real answer here, not an error —
 * a failed read is logged and treated the same way.
 */
export async function getActiveDisplayCoupon(lang: CouponLang = 'ar'): Promise<DisplayCoupon | null> {
  if (!isSupabaseConfigured) return null;
  return activeCouponFlights.get('active', () => readActiveDisplayCoupon(lang));
}

async function readActiveDisplayCoupon(lang: CouponLang): Promise<DisplayCoupon | null> {
  const { data, error } = await supabase
    .from('coupon_codes')
    .select(COUPON_COLUMNS)
    .eq('is_active', true)
    .order('discount_percent', { ascending: false });
  if (error) {
    console.error('Error loading the coupon to advertise:', error.message);
    return null;
  }
  const now = new Date();
  // Only a coupon the owner has published for the bar is advertised; a private code is never shown
  // here even if the row reaches the client.
  const row = (data || []).find(
    (candidate: any) => candidate?.is_public !== false && isCouponRedeemable(candidate, now),
  );
  if (!row) return null;
  const planIds = String(row.applicable_plans || '')
    .split(',')
    .map((id) => id.trim())
    .filter(Boolean);
  const { label, vip } = await readPlanLabels(planIds, lang);
  return {
    id: String(row.id || row.code || ''),
    code: String(row.code || ''),
    percent: Number(row.discount_percent || 0),
    planLabel: label,
    vip,
    validTo: row.expiry_date || null,
  };
}

/** Whether the coupon bar is shown. Defaults to shown, and survives a reload. */
export function readCouponBarVisible(): boolean {
  if (typeof window === 'undefined') return true;
  try {
    return window.localStorage.getItem(COUPON_BAR_VISIBILITY_KEY) !== '0';
  } catch {
    return true;
  }
}

export function writeCouponBarVisible(visible: boolean): void {
  if (typeof window === 'undefined') return;
  try {
    window.localStorage.setItem(COUPON_BAR_VISIBILITY_KEY, visible ? '1' : '0');
  } catch {
    // A browser that blocks storage still toggles for this screen; the event below carries it.
  }
  window.dispatchEvent(new CustomEvent(COUPON_BAR_VISIBILITY_EVENT, { detail: visible }));
}
