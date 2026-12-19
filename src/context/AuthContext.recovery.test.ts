import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const source = readFileSync(new URL('./AuthContext.tsx', import.meta.url), 'utf8');

describe('Quiz Space password recovery auth contract', () => {
  it('uses Supabase recovery APIs with the shared safe redirect', () => {
    expect(source).toContain('resetPasswordForEmail(cleanEmail, { redirectTo })');
    expect(source).toContain("getAuthRedirectUrl(SITE_URL, '/')");
    expect(source).toContain('updateUser({ password })');
    expect(source).toContain("setPasswordRecovery(true)");
    expect(source).toContain("event === 'PASSWORD_RECOVERY'");
  });

  it('does not reveal whether a submitted email belongs to an account', () => {
    expect(source).toContain('تعذر إرسال رابط الاستعادة حالياً. حاول مرة أخرى بعد قليل.');
  });

  it('bounds profile bootstrap and preserves a cached plan without inventing Free after a timeout', () => {
    expect(source).toContain('PROFILE_BOOTSTRAP_TIMEOUT_MS = 4_000');
    expect(source).toContain('withTimeout(fetchAppUser(nextUser), PROFILE_BOOTSTRAP_TIMEOUT_MS)');
    expect(source).toContain('Profile bootstrap failed after authentication');
    expect(source).toContain('const cachedProfile = readCachedProfileStats(nextUser.id)');
    expect(source).toContain("...(cachedProfile?.planName ? { planName: cachedProfile.planName } : {})");
    expect(source).not.toMatch(/setUser\(\{[\s\S]*?planName: 'Free',\s*isPremium: false/s);
    expect(source).toContain('fetchAppUser(nextUser).then((lateUser)');
  });

  it('marks the plan unknown when there was nothing cached to keep', () => {
    // The fallback above keeps a cached plan; with no cache on the device it used
    // to fall through to Free, which is what a first visit saw for a paying
    // member. The third state is what the UI reads.
    expect(source).toContain('planKnown: cachedProfile?.isPremium !== undefined');
    expect(source).toContain('planKnown?: boolean;');
  });

  it('uses the users row for plan state and does not add membership or avatar writes to sign-in bootstrap', () => {
    expect(source).toContain("const APP_USER_COLUMNS = 'uid, email, name, photo_url, custom_id, is_premium, plan_name, renewal_date, is_lifetime, is_founder'");
    expect(source).not.toContain('await readMembershipOnce(authUser.id)');
    expect(source).toContain('isPremium: membershipActive');
    expect(source).toContain('const finalPhotoURL = avatar.photoURL;');
    expect(source).not.toContain('.update({ photo_url: avatar.write })');
  });
});
