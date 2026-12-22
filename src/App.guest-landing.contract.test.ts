import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const appSource = readFileSync(new URL('./App.tsx', import.meta.url), 'utf8');
const routesSource = readFileSync(new URL('./app/AppRoutes.tsx', import.meta.url), 'utf8');
const appAndRoutesSource = `${appSource}\n${routesSource}`;
const guestLandingSource = readFileSync(new URL('./pages/GuestLandingPage.tsx', import.meta.url), 'utf8');
const headerSource = readFileSync(new URL('./components/Header.tsx', import.meta.url), 'utf8');

describe('guest landing and authenticated home contract', () => {
  it('renders the standalone guest landing only for unauthenticated visitors', () => {
    expect(appAndRoutesSource).toContain("const LazyGuestLandingPage = lazyWithRetry(() => import('../pages/GuestLandingPage'), 'guest-landing')");
    // The gate moved to AppRoutes when the routes were split out of App.tsx, and its shape changed
    // with it: a session OR a real (non-guest) user id now counts as signed in, where it used to
    // require both. The assertion follows the code rather than a string that used to be in App.tsx -
    // which is why this test was red on main without anyone noticing.
    expect(appAndRoutesSource).toContain("(authIsAuthenticated || (userId && !userId.startsWith('user-guest'))) ? (");
    expect(appAndRoutesSource).toContain('<LazyGuestLandingPage');
  });

  it('uses the official brand, the three real app screenshots, and one brand composition on the feature cards', () => {
    expect(guestLandingSource).toContain("import { MainLogo } from '../components/MainLogo'");
    expect(guestLandingSource).toContain("/showcase/landing-card-home-c7cdfe.webp");
    expect(guestLandingSource).toContain("/showcase/landing-card-studio-0c364f.webp");
    expect(guestLandingSource).toContain("/showcase/landing-card-daily-14b57a.webp");
    expect(guestLandingSource).toContain("/showcase/landing-card-rewards-24a55e.webp");
  });

  it('shows an authenticated account control in the header instead of a login-only experience', () => {
    expect(headerSource).toContain("onClick={() => setTab('profile')}");
    expect(headerSource).toContain("userName || (lang === 'ar' ? 'حسابي' : 'My account')");
  });
});
