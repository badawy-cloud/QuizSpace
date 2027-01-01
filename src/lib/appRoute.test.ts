import { describe, expect, it } from 'vitest';
import { resolveActiveQuizId, resolveActiveTab, resolveUrlProfileId, resolveOfferSlug, usesSharedFrameTab, readLocationParams, canonicalPathForTab } from './appRoute';

const sp = (q = '') => new URLSearchParams(q);

describe('resolveActiveTab', () => {
  it('prefers the tab query param', () => {
    expect(resolveActiveTab(sp('tab=community'), { pathname: '/', hash: '' })).toBe('community');
  });
  it('reads dashboard tabs from the hash', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/explore?x=1' })).toBe('explore');
  });
  it('reads dashboard tabs from the pathname, ignoring the /quiz-space base', () => {
    expect(resolveActiveTab(sp(), { pathname: '/quiz-space/dashboard/analytics', hash: '' })).toBe('analytics');
  });
  it('reads a direct /dashboard/billing hit from the pathname', () => {
    expect(resolveActiveTab(sp(), { pathname: '/dashboard/billing', hash: '' })).toBe('billing');
    expect(resolveActiveTab(sp(), { pathname: '/billing', hash: '' })).toBe('billing');
  });
  it('maps quiz, profile, legal and join routes', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/quiz/abc' })).toBe('quiz');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/profile/u1' })).toBe('profile');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/legal/terms' })).toBe('legal-terms');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/join/code' })).toBe('classrooms');
  });
  it('resolves /dashboard/landing and every known dashboard path, never not-found', () => {
    for (const tab of ['landing', 'explore', 'create', 'profile', 'aichat', 'settings', 'offers']) {
      expect(resolveActiveTab(sp(), { pathname: `/dashboard/${tab}`, hash: '' })).toBe(tab);
    }
    expect(resolveActiveTab(sp(), { pathname: '/auth', hash: '' })).toBe('auth');
  });

  it('sends the obvious sign-in URLs to the auth page instead of not-found', () => {
    for (const path of ['/auth', '/login', '/signin', '/register', '/signup']) {
      expect(resolveActiveTab(sp(), { pathname: path, hash: '' })).toBe('auth');
    }
  });
  it('resolves the study hub («مذاكرتي») by tab, dashboard path and alias', () => {
    expect(resolveActiveTab(sp('tab=study-hub'), { pathname: '/', hash: '' })).toBe('study-hub');
    expect(resolveActiveTab(sp(), { pathname: '/dashboard/study-hub', hash: '' })).toBe('study-hub');
    expect(resolveActiveTab(sp(), { pathname: '/study-hub', hash: '' })).toBe('study-hub');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/study' })).toBe('study-hub');
    expect(canonicalPathForTab('study-hub')).toBe('dashboard/study-hub');
  });
  it('falls back to landing and not-found', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '' })).toBe('landing');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/definitely-not-a-tab' })).toBe('not-found');
  });
});

describe('resolveActiveQuizId', () => {
  it('prefers the quizId query param', () => {
    expect(resolveActiveQuizId(sp('quizId=q1'), { pathname: '/', hash: '' })).toBe('q1');
  });
  it('reads from hash and pathname', () => {
    expect(resolveActiveQuizId(sp(), { pathname: '/', hash: '#/quiz/q2?tab=quiz' })).toBe('q2');
    expect(resolveActiveQuizId(sp(), { pathname: '/quiz-space/quiz/q3', hash: '' })).toBe('q3');
    expect(resolveActiveQuizId(sp(), { pathname: '/apps/q4', hash: '' })).toBe('q4');
  });
  it('returns null when there is no quiz', () => {
    expect(resolveActiveQuizId(sp(), { pathname: '/', hash: '' })).toBeNull();
  });
});

describe('resolveUrlProfileId', () => {
  it('reads from query, hash and pathname', () => {
    expect(resolveUrlProfileId(sp('profileId=p1'), { pathname: '/', hash: '' })).toBe('p1');
    expect(resolveUrlProfileId(sp(), { pathname: '/', hash: '#/profile/p2?x=1' })).toBe('p2');
    expect(resolveUrlProfileId(sp(), { pathname: '/profile/p3', hash: '' })).toBe('p3');
    expect(resolveUrlProfileId(sp(), { pathname: '/', hash: '' })).toBeNull();
  });
});

import { resolveAppBasePath } from './appRoute';

describe('resolveAppBasePath', () => {
  it('uses / on the primary pages.dev host', () => {
    expect(resolveAppBasePath('/x', 'quiz-space-app.pages.dev', '/quiz-space/')).toBe('/');
  });
  it('uses /quiz-space/ under that path or on github.io', () => {
    expect(resolveAppBasePath('/quiz-space/a', 'example.com', '/')).toBe('/quiz-space/');
    expect(resolveAppBasePath('/', 'me.github.io', '/')).toBe('/quiz-space/');
  });
  it('falls back to the vite base with a trailing slash', () => {
    expect(resolveAppBasePath('/', 'example.com', '/app')).toBe('/app/');
    expect(resolveAppBasePath('/', 'example.com', '')).toBe('/');
  });
});

describe('unknown dashboard routes', () => {
  it('maps unknown dashboard sub-routes to not-found (hash and path)', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/nope' })).toBe('not-found');
    expect(resolveActiveTab(sp(), { pathname: '/dashboard/nope', hash: '' })).toBe('not-found');
  });
  it('keeps valid and internal dashboard sub-routes', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/bookmarks' })).toBe('bookmarks');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/legal-privacy' })).toBe('legal-privacy');
    // "solving" is a sub-tab inside analytics, not a dashboard screen: it used to render nothing.
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/solving' })).toBe('my-quizzes');
  });
  it('never returns a tab that has no screen', () => {
    expect(resolveActiveTab(sp('tab=activity'), { pathname: '/', hash: '' })).toBe('profile');
    expect(resolveActiveTab(sp('tab=overview'), { pathname: '/', hash: '' })).toBe('landing');
    expect(resolveActiveTab(sp('tab=membership'), { pathname: '/', hash: '' })).toBe('billing');
    expect(resolveActiveTab(sp('tab=definitely-not-a-tab'), { pathname: '/', hash: '' })).toBe('not-found');
    // "quiz" is only a screen while a quiz is open.
    expect(resolveActiveTab(sp('tab=quiz'), { pathname: '/', hash: '' })).toBe('landing');
    expect(resolveActiveTab(sp('tab=quiz&quizId=q1'), { pathname: '/', hash: '' })).toBe('quiz');
  });
});

describe('shared frame and location params', () => {
  it('flags shared-frame tabs only without an active quiz', () => {
    expect(usesSharedFrameTab('billing', false)).toBe(true);
    expect(usesSharedFrameTab('billing', true)).toBe(false);
    expect(usesSharedFrameTab('explore', false)).toBe(false);
  });
  it('reads params from search first, then from the hash', () => {
    expect(readLocationParams({ search: '?tab=x', hash: '#/a?tab=y' }).get('tab')).toBe('x');
    expect(readLocationParams({ search: '', hash: '#/dashboard/a?tab=y' }).get('tab')).toBe('y');
    expect(readLocationParams({ search: '', hash: '#/dashboard/a' }).get('tab')).toBeNull();
  });
});

describe('saved alias', () => {
  it('maps saved to bookmarks', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/saved' })).toBe('bookmarks');
  });
});

describe('offers routes', () => {
  it('maps the offers page and offer links', () => {
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/dashboard/offers' })).toBe('offers');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/offer/ramadan-sale' })).toBe('offer');
    expect(resolveActiveTab(sp(), { pathname: '/offer/ramadan-sale', hash: '' })).toBe('offer');
  });

  it('keeps the single offer screen when the app itself linked to it', () => {
    // handleOpenOffer pushes #/offer/<slug> and sets tab=offer in the query, which is read first.
    const appLink = new URLSearchParams('tab=offer');
    expect(resolveActiveTab(appLink, { pathname: '/', hash: '#/offer/offer-s1ruhd' })).toBe('offer');
    expect(resolveOfferSlug({ pathname: '/', hash: '#/offer/offer-s1ruhd' })).toBe('offer-s1ruhd');
    // A bare tab=offer with no slug is the offers list, not the not-found screen.
    expect(resolveActiveTab(appLink, { pathname: '/', hash: '' })).toBe('offer');
  });
  it('reads and validates the offer slug', () => {
    expect(resolveOfferSlug({ pathname: '/', hash: '#/offer/Ramadan-Sale?x=1' })).toBe('ramadan-sale');
    expect(resolveOfferSlug({ pathname: '/quiz-space/offer/abc-1', hash: '' })).toBe('abc-1');
    expect(resolveOfferSlug({ pathname: '/', hash: '#/offer/' })).toBeNull();
    expect(resolveOfferSlug({ pathname: '/', hash: '#/offer/bad slug!' })).toBeNull();
    expect(resolveOfferSlug({ pathname: '/', hash: '#/dashboard/offers' })).toBeNull();
  });
});

describe('clean public paths', () => {
  it('resolves short noun paths and keeps old addresses working', () => {
    expect(resolveActiveTab(sp(), { pathname: '/quizzes', hash: '' })).toBe('explore');
    expect(resolveActiveTab(sp(), { pathname: '/quizzes/q9', hash: '' })).toBe('quiz');
    expect(resolveActiveTab(sp(), { pathname: '/pricing', hash: '' })).toBe('billing');
    expect(resolveActiveTab(sp(), { pathname: '/help', hash: '' })).toBe('support');
    expect(resolveActiveTab(sp(), { pathname: '/play/ABC123', hash: '' })).toBe('classrooms');
    expect(resolveActiveTab(sp(), { pathname: '/creators/u7', hash: '' })).toBe('profile');
    expect(resolveActiveTab(sp(), { pathname: '/dashboard/explore', hash: '' })).toBe('explore');
    expect(resolveActiveTab(sp(), { pathname: '/', hash: '#/quizzes' })).toBe('explore');
    expect(resolveActiveQuizId(sp(), { pathname: '/quizzes/q9', hash: '' })).toBe('q9');
    expect(resolveUrlProfileId(sp(), { pathname: '/creators/u7', hash: '' })).toBe('u7');
  });
  it('builds canonical paths, management stays under dashboard', () => {
    expect(canonicalPathForTab('landing')).toBe('');
    expect(canonicalPathForTab('explore')).toBe('quizzes');
    expect(canonicalPathForTab('billing')).toBe('pricing');
    expect(canonicalPathForTab('settings')).toBe('dashboard/settings');
    expect(canonicalPathForTab('my-quizzes')).toBe('dashboard/my-quizzes');
  });
});
