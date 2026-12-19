import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const sql = readFileSync('supabase/migrations/20261130160000_offers.sql', 'utf8');

describe('offers migration', () => {
  it('is additive only', () => {
    expect(sql).not.toMatch(/DROP\s+TABLE|TRUNCATE|DELETE\s+FROM\s+public\.(?!offers)|ALTER\s+TABLE\s+(?!IF NOT EXISTS public\.offers)(public\.)?(?!offers)\w+\s+(DROP|ALTER)/i);
    expect(sql).not.toMatch(/ALTER TABLE public\.(notifications|coupon_codes|users)/i);
  });
  it('locks writes behind admin-only functions', () => {
    for (const fn of ['admin_list_offers', 'admin_save_offer', 'admin_delete_offer', 'admin_reorder_offers']) {
      expect(sql).toMatch(new RegExp(`FUNCTION public\\.${fn}[\\s\\S]*?current_user_is_admin\\(\\)`));
      expect(sql).toMatch(new RegExp(`REVOKE ALL ON FUNCTION public\\.${fn}[^;]*anon`));
    }
    expect(sql).not.toMatch(/CREATE POLICY offers_\w+ ON public\.offers\s+FOR (INSERT|UPDATE|DELETE)/);
  });
  it('notifies once per offer through the existing notifications table', () => {
    expect(sql).toContain("notified_at IS NULL");
    expect(sql).toContain("'promotion'");
    expect(sql).toContain("'/#/dashboard/offers'");
  });
});
