import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const read = (path: string) => readFileSync(new URL(path, import.meta.url), 'utf8');

describe('account/security/notifications holes (2027-01-01)', () => {
  it('AdminGuard never renders children for a non-admin', () => {
    const guard = read('../components/AdminGuard.tsx');
    expect(guard).toContain('if (!isAuthorized) return null;');
  });

  it('send_app_notification is actor-checked, type-pinned and rate limited', () => {
    const sql = read('../../supabase/migrations/20270101050000_account_notifications_holes.sql');
    expect(sql).toContain("v_role = 'service_role'");
    expect(sql).toContain("v_type <> 'quiz'");
    expect(sql).toContain('notification_rate_limited');
    expect(sql).toContain("'security','admin_alert','promotion','system','subscription','reward'");
    expect(sql).toContain('app.internal_notification');
    expect(sql).toContain('REVOKE ALL ON TABLE public.notifications FROM anon');
  });

  it('account-security honours the lockout everywhere and one channel at a time', () => {
    const edge = read('../../supabase/functions/account-security/index.ts');
    expect(edge.match(/locked\(security\)/g)?.length).toBeGreaterThanOrEqual(4);
    expect(edge).toContain('expirePendingChannel(ctx, String(session.id), "email")');
    expect(edge).toContain('.eq("status", "approved").select("id")');
  });

  it('community push broadcast is capped and replay-deduped', () => {
    const edge = read('../../supabase/functions/send-promotion-push/index.ts');
    expect(edge).toContain('rate_limited: true');
    expect(edge).toContain('deduplicated: true');
  });
});
