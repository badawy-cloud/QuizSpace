import { isPrimaryAppHost } from './siteUrl';
import { hasUnknownCreateSubRoute, isCreateMethodSlug } from './createMethod';

export interface RouteLocation {
  pathname: string;
  hash: string;
}
type SearchParamsLike = { get(name: string): string | null };

// Pure route parsing extracted from App.tsx. Behavior is unchanged.

export const KNOWN_TABS = new Set(['landing', 'explore', 'categories', 'community', 'classrooms', 'bookmarks', 'achievements', 'leaderboard', 'analytics', 'billing', 'notifications', 'create', 'profile', 'customization', 'aichat', 'whiteboard', 'my-quizzes', 'settings', 'support', 'admin', 'store', 'rewards', 'offers']);
// Routes that are not dashboard screens but are still real: the quiz resolver renders from the
// quiz id, the single offer screen from its slug, and not-found has its own screen. The app's own
// offer links carry `tab=offer` in the query, and the query is read before the hash, so leaving
// offer out of this set sent every in-app offer link to the not-found screen.
const INTERNAL_TABS = new Set(['quiz', 'offer', 'not-found', 'auth']);
const AUTH_PATHS = new Set(['auth', 'login', 'signin', 'sign-in', 'register', 'signup']);

// Names that reach the URL from places that are not dashboard screens: the sub-tabs inside the
// profile and analytics pages, and older dashboard aliases. None of them has a screen of its own,
// so passing one through used to render the header over an empty page. Each now resolves to the
// screen that shows the same thing.
const TAB_ALIASES: Record<string, string> = {
  overview: 'landing',
  activity: 'profile',
  quizzes: 'my-quizzes',
  solving: 'my-quizzes',
  creating: 'create',
  membership: 'billing',
};

// Clean public paths (Cloudflare/Apple lesson: the URL is the taxonomy).
// Discovery/play addresses are short nouns; management screens keep /dashboard/<tab>.
// Every old address (hash routes, /dashboard/<tab>, ?tab=) still resolves below.
export const PUBLIC_PATH_TABS: Record<string, string> = {
  quizzes: 'explore',
  categories: 'categories',
  create: 'create',
  pricing: 'billing',
  help: 'support',
  store: 'store',
  leaderboard: 'leaderboard',
  community: 'community',
  classrooms: 'classrooms',
  offers: 'offers',
  rewards: 'rewards',
};

const CANONICAL_TAB_PATHS: Record<string, string> = {
  landing: '',
  explore: 'quizzes',
  categories: 'categories',
  create: 'create',
  billing: 'pricing',
  support: 'help',
  store: 'store',
  leaderboard: 'leaderboard',
  community: 'community',
  classrooms: 'classrooms',
  offers: 'offers',
  rewards: 'rewards',
};

/** Canonical clean path for a tab, relative to the app base ('' = home). */
export function canonicalPathForTab(tab: string): string {
  const normalized = normalizeDashboardTab(tab);
  if (normalized in CANONICAL_TAB_PATHS) return CANONICAL_TAB_PATHS[normalized];
  return `dashboard/${normalized}`;
}

/** Unknown dashboard sub-routes (for example #/dashboard/saved) must show the not-found page, not an empty one. */
export function normalizeDashboardTab(tab: string): string {
  if (tab === 'saved') return 'bookmarks';
  if (KNOWN_TABS.has(tab) || INTERNAL_TABS.has(tab) || tab.startsWith('legal-')) return tab;
  return TAB_ALIASES[tab] || 'not-found';
}

/** The quiz tab is only a screen while a quiz is open; on its own it falls back to the dashboard. */
function resolveDashboardTab(tab: string, hasQuiz = false): string {
  const normalized = normalizeDashboardTab(tab);
  return normalized === 'quiz' && !hasQuiz ? 'landing' : normalized;
}

export function resolveActiveTab(searchParams: SearchParamsLike, loc: RouteLocation): string {
  // Check search params first. The value comes from the address bar, so it is validated the same
  // way a dashboard sub-route is: an unknown tab must not leave the app on an empty screen.
  const tabParam = searchParams.get('tab');
  if (tabParam) {
    const methodParam = searchParams.get('method');
    if (tabParam === 'create' && methodParam && !isCreateMethodSlug(methodParam)) return 'not-found';
    return resolveDashboardTab(tabParam, Boolean(searchParams.get('quizId')));
  }
  if (hasUnknownCreateSubRoute(loc)) return 'not-found';

  // Check pathname
  const path = loc.pathname;
  const cleanPath = path.replace(/^\//, '').split('?')[0];
  let pathParts = cleanPath.split('/');
  if (pathParts[0] === 'quiz-space') {
    pathParts = pathParts.slice(1);
  }
  if (pathParts[0] === 'dashboard' && pathParts[1]) {
    // /dashboard/create/<method> is a creation-method page; an unknown method
    // is not-found, never the chooser pretending the address was fine.
    if (pathParts[1] === 'create' && pathParts[2]) {
      return isCreateMethodSlug(pathParts[2]) ? 'create' : 'not-found';
    }
    return resolveDashboardTab(pathParts[1]);
  }
  if (pathParts[0] === 'create' && pathParts[1]) {
    return isCreateMethodSlug(pathParts[1]) ? 'create' : 'not-found';
  }
  if (pathParts[0] === 'quiz' && pathParts[1]) {
    return 'quiz';
  }
  if (pathParts[0] === 'offer' && pathParts[1]) {
    return 'offer';
  }
  if (pathParts[0] === 'profile' && pathParts[1]) {
    return 'profile';
  }
  if (pathParts[0] === 'legal' && pathParts[1]) {
    return `legal-${pathParts[1]}`;
  }
  if (pathParts[0] === 'quizzes' && pathParts[1]) return 'quiz';
  if (pathParts[0] === 'creators' && pathParts[1]) return 'profile';
  if (pathParts[0] === 'play' && pathParts[1]) return 'classrooms';
  if (pathParts[0] in PUBLIC_PATH_TABS) return PUBLIC_PATH_TABS[pathParts[0]];
  if (pathParts[0] === 'quiz' || pathParts[0] === 'dashboard') {
    return 'landing';
  }
  // The sign-in URLs are their own page (/auth), not a dialog over the landing screen.
  if (AUTH_PATHS.has(pathParts[0])) {
    return 'auth';
  }
  if (pathParts[0]) {
    const knownTabs = new Set(['landing', 'explore', 'categories', 'community', 'classrooms', 'bookmarks', 'achievements', 'leaderboard', 'analytics', 'billing', 'notifications', 'create', 'profile', 'customization', 'aichat', 'whiteboard', 'my-quizzes', 'settings', 'support', 'admin', 'store', 'rewards', 'offers']);
    return knownTabs.has(pathParts[0]) ? pathParts[0] : 'not-found';
  }

  // Check hash
  const hash = loc.hash;
  if (hash) {
    const hashClean = hash.replace(/^#\/?/, '').split('?')[0];
    const parts = hashClean.split('/');
    if (parts[0] === 'dashboard' && parts[1]) {
      if (parts[1] === 'create' && parts[2]) {
        return isCreateMethodSlug(parts[2]) ? 'create' : 'not-found';
      }
      return resolveDashboardTab(parts[1]);
    }
    if (parts[0] === 'create' && parts[1]) {
      return isCreateMethodSlug(parts[1]) ? 'create' : 'not-found';
    }
    if (parts[0] === 'quiz' && parts[1]) {
      return 'quiz';
    }
    if (parts[0] === 'offer' && parts[1]) {
      return 'offer';
    }
    if (parts[0] === 'profile' && parts[1]) {
      return 'profile';
    }
    if (parts[0] === 'legal' && parts[1]) {
      return `legal-${parts[1]}`;
    }
    if (parts[0] === 'join' && parts[1]) {
      return 'classrooms';
    }
    if (parts[0] === 'quizzes' && parts[1]) return 'quiz';
    if (parts[0] === 'creators' && parts[1]) return 'profile';
    if (parts[0] === 'play' && parts[1]) return 'classrooms';
    if (parts[0] in PUBLIC_PATH_TABS) return PUBLIC_PATH_TABS[parts[0]];
    if (parts[0] === 'quiz' || parts[0] === 'dashboard' || parts[0] === 'main-content') {
      return 'landing';
    }
    if (parts[0]) {
      const knownTabs = new Set(['landing', 'explore', 'categories', 'community', 'classrooms', 'bookmarks', 'achievements', 'leaderboard', 'analytics', 'billing', 'notifications', 'create', 'profile', 'customization', 'aichat', 'whiteboard', 'my-quizzes', 'settings', 'support', 'admin', 'store', 'rewards', 'offers']);
      return knownTabs.has(parts[0]) ? parts[0] : 'not-found';
    }
  }

  return 'landing';
}

export function resolveActiveQuizId(searchParams: SearchParamsLike, loc: RouteLocation): string | null {
  const tabParam = searchParams.get('tab');
  if (tabParam === 'quiz' && searchParams.get('quizId')) {
    return searchParams.get('quizId');
  }
  if (searchParams.get('quizId')) {
    return searchParams.get('quizId');
  }

  let path = loc.pathname;
  if (path.startsWith('/quiz-space')) {
    path = path.slice(11);
  }
  const hash = loc.hash;

  if (hash) {
    const hashClean = hash.replace(/^#\/?/, '').split('?')[0];
    const match = hashClean.match(/^(?:quiz|quizzes)\/([^\/]+)/);
    if (match) return match[1];
  }

  const match = path.match(/^\/(?:quiz|quizzes)\/([^\/]+)/) || path.match(/^\/apps\/([^\/]+)/);
  if (match) return match[1];

  return null;
}

/** Slug from #/offer/<slug> (or /offer/<slug>), lower-cased; null when the route is not an offer link. */
export function resolveOfferSlug(loc: RouteLocation): string | null {
  const clean = (value: string) => value.replace(/^#?\/?/, '').split('?')[0].split('/');
  const fromHash = loc.hash ? clean(loc.hash) : [];
  const fromPath = clean(loc.pathname.replace(/^\/quiz-space/, ''));
  for (const parts of [fromHash, fromPath]) {
    if (parts[0] === 'offer' && parts[1]) {
      try {
        const slug = decodeURIComponent(parts[1]).trim().toLowerCase();
        return /^[a-z0-9][a-z0-9-]{2,59}$/.test(slug) ? slug : null;
      } catch {
        return null;
      }
    }
  }
  return null;
}

export function resolveUrlProfileId(searchParams: SearchParamsLike, loc: RouteLocation): string | null {
  if (searchParams.get('profileId')) {
    return searchParams.get('profileId');
  }

  let path = loc.pathname;
  if (path.startsWith('/quiz-space')) {
    path = path.slice(11);
  }
  const hash = loc.hash;

  if (hash) {
    const hashClean = hash.replace(/^#\/?/, '').split('?')[0];
    const match = hashClean.match(/^(?:profile|creators)\/([^\/]+)/);
    if (match) return match[1];
  }

  const match = path.match(/^\/(?:profile|creators)\/([^\/]+)/);
  if (match) return match[1];

  return null;
}

export function resolveAppBasePath(pathname: string, hostname: string, viteBase: string): string {
  const host = hostname.toLowerCase();
  if (isPrimaryAppHost(host)) {
    return '/';
  }
  if (pathname.includes('/quiz-space') || host.includes('github.io')) {
    return '/quiz-space/';
  }
  const base = viteBase || '/';
  return base.endsWith('/') ? base : base + '/';
}

const SHARED_FRAME_TABS = new Set(['landing', 'profile', 'create', 'community', 'settings', 'my-quizzes', 'billing']);

/** Tabs that render inside the shared content frame (other screens use their own surface). */
export function usesSharedFrameTab(tab: string, hasActiveQuiz: boolean): boolean {
  return SHARED_FRAME_TABS.has(tab) && !hasActiveQuiz;
}

/** Query params from the real search string, or from the part of the hash after '?'. */
export function readLocationParams(loc: { search?: string; hash?: string }): URLSearchParams {
  const hash = loc.hash || '';
  return new URLSearchParams(loc.search || (hash.includes('?') ? hash.split('?')[1] : ''));
}
