import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const sql = readFileSync('supabase/migrations/20261201010000_coupon_redemption_on_approval.sql', 'utf8');

describe('coupon redemption on approval migration', () => {
  it('adds only one nullable column to premium_requests (additive)', () => {
    expect(sql).toMatch(/ALTER TABLE public\.premium_requests\s+ADD COLUMN IF NOT EXISTS coupon_id/i);
    expect(sql).not.toMatch(/DROP\s+(TABLE|COLUMN)|TRUNCATE/i);
  });
  it('stores the coupon on the request so approval can settle it', () => {
    expect(sql).toContain('v_request_coupon_id');
    expect(sql).toMatch(/status, coupon_id/);
  });
  it('provides an admin-scoped recorder with the same server-side checks', () => {
    expect(sql).toMatch(/CREATE OR REPLACE FUNCTION public\.record_coupon_usage_admin/);
    const fnStart = sql.indexOf('CREATE OR REPLACE FUNCTION public.record_coupon_usage_admin');
    const fn = sql.slice(fnStart, sql.indexOf('$$;', fnStart));
    expect(fn).toContain('FOR UPDATE');
    expect(fn).toContain('Coupon usage limit reached');
    expect(fn).toContain('User has already used this coupon');
    expect(fn).toContain('Coupon is inactive');
    expect(fn).toContain('Coupon has expired');
    expect(fn).toContain('is_admin = true');
  });
  it('never trusts a caller-supplied discount percent', () => {
    const recorderStart = sql.indexOf('CREATE OR REPLACE FUNCTION public.record_coupon_usage_admin');
    const recorderEnd = sql.indexOf('$$;', recorderStart);
    const recorder = sql.slice(recorderStart, recorderEnd);
    expect(recorder).not.toMatch(/p_discount_percent/);
    expect(recorder).toContain('v_coupon.discount_percent');
  });
  it('records redemption inside approve_premium_request, after the subscription update', () => {
    const fnStart = sql.indexOf('CREATE OR REPLACE FUNCTION public.approve_premium_request');
    const fn = sql.slice(fnStart);
    expect(fn).toContain('PERFORM public.record_coupon_usage_admin(');
    expect(fn.indexOf('UPDATE public.users')).toBeLessThan(fn.indexOf('record_coupon_usage_admin('));
    expect(fn).toContain('IF v_request_coupon_id IS NOT NULL THEN');
  });
  it('keeps approval admin-only and preserves the trial guard', () => {
    const fnStart = sql.indexOf('CREATE OR REPLACE FUNCTION public.approve_premium_request');
    const fn = sql.slice(fnStart);
    expect(fn).toContain('Administrator permission is required to approve subscriptions.');
    expect(fn).toContain('A trial cannot replace an active paid subscription.');
    expect(fn).toContain("v_request_status IS DISTINCT FROM 'pending'");
  });
  it('revokes public access and grants to authenticated only', () => {
    expect(sql).toMatch(/REVOKE ALL ON FUNCTION public\.record_coupon_usage_admin[\s\S]*FROM PUBLIC, anon;/);
    expect(sql).toMatch(/REVOKE ALL ON FUNCTION public\.approve_premium_request[\s\S]*FROM PUBLIC, anon;/);
    expect(sql).toMatch(/GRANT EXECUTE ON FUNCTION public\.approve_premium_request[\s\S]*TO authenticated;/);
  });
});
