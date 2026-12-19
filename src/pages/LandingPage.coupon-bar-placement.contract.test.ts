import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const landing = readFileSync(new URL('./LandingPage.tsx', import.meta.url), 'utf8');

/**
 * The discount bar now appears in the home flow as well as above the games page. Its place
 * is between the daily challenge and the interactive tests space, it is the same component
 * fed by the same table, and it obeys the coupon section's switch.
 */
describe('home page coupon bar', () => {
  const challenge = landing.indexOf('<DailyQuizCard');
  const bar = landing.indexOf('<CouponBar');
  const hero = landing.indexOf('Hero Atmosphere');

  it('sits after the daily challenge and before the tests-space hero', () => {
    expect(challenge).toBeGreaterThan(-1);
    expect(bar).toBeGreaterThan(challenge);
    expect(hero).toBeGreaterThan(bar);
  });

  it('reuses the games-page component and the coupon table', () => {
    expect(landing).toContain("from '../components/rewards/CouponBar'");
    expect(landing).toContain('getActiveDisplayCoupon(');
    expect(landing).toContain('useCouponBarVisibility()');
    expect(landing).toContain('visible={couponBarVisible}');
  });

  it('hardcodes no coupon of its own', () => {
    expect(landing).not.toMatch(/QUIZ\d/);
    expect(landing).not.toMatch(/discount_percent\s*=\s*\d/);
  });

  it('shows nothing to a visitor who is not signed in', () => {
    expect(landing).toContain('{currentUserId && (');
  });
});
