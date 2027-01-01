import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const sql = readFileSync(
  'supabase/migrations/20270101040000_games_coupons_store_holes.sql',
  'utf8',
);

describe('games/coupons/store holes migration (2027-01-01)', () => {
  it('coupon lookup is signed-in only and throttled in-function', () => {
    expect(sql).toContain('coupon_lookup_rate_limited');
    expect(sql).toMatch(
      /REVOKE ALL ON FUNCTION public\.get_coupon_by_code\(TEXT\) FROM PUBLIC, anon/,
    );
    expect(sql).not.toMatch(
      /GRANT EXECUTE ON FUNCTION public\.get_coupon_by_code\(TEXT\) TO anon/,
    );
  });

  it('offers never disclose expired or used-up coupon codes/ids', () => {
    expect(sql).toContain('c.used_count < c.max_uses');
    expect(sql).toContain('c.expiry_date > now()');
    expect(sql).toMatch(/REVOKE ALL ON TABLE public\.offers FROM PUBLIC, anon, authenticated/);
    const grant = sql.match(/GRANT SELECT \(([^)]*)\)\s+ON public\.offers/);
    expect(grant).not.toBeNull();
    expect(grant![1]).not.toContain('coupon_id');
  });

  it('store plan gate reads live entitlement, not the stale label', () => {
    expect(sql).toContain(
      'public.membership_rank(v_user_id) < public.reward_plan_rank(v_item.min_plan)',
    );
    expect(sql).not.toContain(
      'reward_plan_rank(v_user.plan_name) < public.reward_plan_rank(v_item.min_plan)',
    );
  });

  it('premium approval uses catalog duration and preserves lifetime/founder', () => {
    expect(sql).toContain('make_interval(months => v_duration_months)');
    expect(sql).toContain('is_lifetime = is_lifetime OR v_plan_is_lifetime');
    expect(sql).toContain('is_founder = is_founder');
    expect(sql).not.toContain("interval '30 days'");
  });

  it('reward-order approval credits the order snapshot only on ledger insert', () => {
    expect(sql).toContain('v_points := coalesce(v_order.amount_points, 0)');
    expect(sql).toContain('GET DIAGNOSTICS v_rows = ROW_COUNT');
    expect(sql).not.toContain('v_item.reward_points, \'points_purchase\'');
  });

  it('pending caps are enforced server-side', () => {
    expect(sql).toContain('too_many_pending_requests');
    expect(sql).toContain('too_many_pending_orders');
  });
});
