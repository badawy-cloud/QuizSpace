import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const sql = readFileSync('supabase/migrations/20261201000000_offer_notification_full_body.sql', 'utf8');

describe('offer notification full-body migration', () => {
  it('only replaces our own function (no table changes)', () => {
    expect(sql).toMatch(/CREATE OR REPLACE FUNCTION public\.admin_save_offer/);
    expect(sql).not.toMatch(/ALTER\s+TABLE|DROP\s+TABLE|TRUNCATE|CREATE\s+TABLE/i);
  });
  it('stores the full offer body, not a 160-character cut', () => {
    expect(sql).toContain('NULLIF(v_row.body_ar,');
    expect(sql).not.toMatch(/left\(v_row\.body_(ar|en),\s*160\)/i);
  });
  it('deep-links the notification to its own offer page', () => {
    expect(sql).toContain("'/#/offer/' || v_row.slug");
    expect(sql).not.toContain("'/#/dashboard/offers'");
  });
  it('keeps the once-per-offer promotion notification', () => {
    expect(sql).toContain('notified_at IS NULL');
    expect(sql).toContain("'promotion'");
  });
});
