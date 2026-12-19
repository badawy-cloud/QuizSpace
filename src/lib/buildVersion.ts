// Which build this page is running, and which build the server is serving.
//
// Every deploy replaces the whole hashed asset set, so a tab left open across a deploy asks for a
// chunk that no longer exists. The app could only react after that failure, and the recovery was a
// single time-guarded reload that gave up quietly. Knowing the deployed build id lets the tab move
// to the new build on its own, before any route is opened on a dead chunk.

declare const __APP_BUILD_ID__: string | undefined;

export const APP_BUILD_ID: string =
  typeof __APP_BUILD_ID__ === 'string' && __APP_BUILD_ID__ ? __APP_BUILD_ID__ : 'dev';

/** How often a visible tab checks whether a newer build was deployed. */
export const BUILD_WATCH_INTERVAL_MS = 5 * 60_000;

const HARD_RELOAD_KEY = 'quizspace-hard-reload-at';

// sessionStorage is not always writable (blocked cookies, some in-app browsers). The guards still
// have to work there, so every marker also lives in memory for the life of the page.
const memoryMarkers = new Map<string, string>();

function readMarker(key: string): string {
  try {
    const stored = window.sessionStorage.getItem(key);
    if (stored) return stored;
  } catch {
    /* fall through to memory */
  }
  return memoryMarkers.get(key) || '';
}

function writeMarker(key: string, value: string): void {
  memoryMarkers.set(key, value);
  try {
    window.sessionStorage.setItem(key, value);
  } catch {
    /* memory marker is enough for this page */
  }
}

export function appBaseUrl(): string {
  const base = (import.meta as { env?: { BASE_URL?: string } }).env?.BASE_URL || '/';
  return base.endsWith('/') ? base : `${base}/`;
}

/** The build id the server serves right now, or null when it cannot be read. */
export async function fetchDeployedBuildId(): Promise<string | null> {
  try {
    const response = await fetch(`${appBaseUrl()}version.json?ts=${Date.now()}`, {
      cache: 'no-store',
      credentials: 'same-origin',
    });
    if (!response.ok) return null;
    const payload = (await response.json()) as { buildId?: unknown };
    const buildId = typeof payload?.buildId === 'string' ? payload.buildId.trim() : '';
    return buildId && buildId !== 'dev' ? buildId : null;
  } catch {
    return null;
  }
}

/** True when the server serves a build other than the one this page runs. */
export async function aNewerBuildIsDeployed(): Promise<boolean> {
  if (APP_BUILD_ID === 'dev') return false;
  const deployed = await fetchDeployedBuildId();
  return Boolean(deployed && deployed !== APP_BUILD_ID);
}

/** True while a quiz attempt is open. An automatic reload must never eat an answer sheet. */
export function isQuizAttemptOpen(hash: string = typeof window === 'undefined' ? '' : window.location.hash): boolean {
  return /^#\/?quiz\//i.test((hash || '').trim());
}

/** True while the user has text in a field. An automatic reload must never eat a draft. */
export function isUserTyping(): boolean {
  if (typeof document === 'undefined') return false;
  const element = document.activeElement as (HTMLElement & { type?: string; value?: string }) | null;
  if (!element) return false;
  const tag = element.tagName;
  if (tag !== 'INPUT' && tag !== 'TEXTAREA' && !element.isContentEditable) return false;
  if (tag === 'INPUT' && ['button', 'submit', 'checkbox', 'radio', 'file', 'range', 'color', 'reset'].includes(String(element.type || ''))) {
    return false;
  }
  const value = typeof element.value === 'string' ? element.value : element.textContent || '';
  return value.trim().length > 0;
}

/**
 * Which build this tab has already reloaded itself into.
 *
 * The guard used to allow two reloads per tab and no more. Two was right about the loop it stops:
 * reloading twice for the same build is the page refreshing over itself. It was wrong about the
 * night. This app deploys several times an evening, so a member who keeps a tab open spends both
 * reloads on the first two deploys, and from the third deploy on every lazy page they open answers
 * "this page could not be opened" until they hard reload, which is the failure the reload exists to
 * remove.
 *
 * The loop that has to be stopped is one reload per build, not two per tab. Reloading into build B
 * makes B what the tab runs, so a chunk that still will not load on B is B's own fault and the error
 * screen is the honest answer for it. A build the tab has not reloaded into yet is a new incident,
 * however many there have been, and it gets its one reload. Every reload is still only ever started
 * by a chunk that actually failed to load, never by a deploy on its own.
 */
const SESSION_RELOAD_KEY = 'quizspace-session-reload';

/** The build this tab last reloaded itself into, or null when it has not spent a reload. */
interface SessionReloadRecord { count: number; build: string | null; }

function readSessionReload(): SessionReloadRecord {
  const raw = readMarker(SESSION_RELOAD_KEY);
  if (!raw) return { count: 0, build: null };
  try {
    const parsed = JSON.parse(raw) as { count?: unknown; build?: unknown };
    return {
      count: Number(parsed?.count) || 0,
      build: typeof parsed?.build === 'string' ? parsed.build : null,
    };
  } catch {
    return { count: 0, build: null };
  }
}

/** How many automatic reloads this tab has already spent, for diagnostics. */
export function sessionReloadCount(): number {
  return readSessionReload().count;
}

/**
 * Whether a marker written now will still be there after the reload it is meant to cap.
 *
 * The memory markers above keep the guards honest inside one page, and that is exactly the problem
 * for a reload: a fresh page starts with empty memory. On a browser where sessionStorage throws
 * (blocked cookies, some in-app browsers) every page load would read "no reload spent yet" and
 * reload again, and again - a reload loop with no way out of it. When the marker cannot outlive the
 * reload, the automatic reload is refused, and the error screen the person can act on is the honest
 * answer instead.
 */
function storageCanRememberReloads(): boolean {
  try {
    const probe = '__quizspace_reload_probe__';
    window.sessionStorage.setItem(probe, '1');
    window.sessionStorage.removeItem(probe);
    return true;
  } catch {
    return false;
  }
}

/**
 * Whether this tab may still reload itself to reach the build the server serves. One reload per
 * build it has not reached yet, and never a second one for a build it has already reloaded into.
 */
export function canSpendSessionReload(deployedBuildId?: string | null): boolean {
  // A reload this page cannot remember spending is a reload that can repeat forever.
  if (typeof window !== 'undefined' && !storageCanRememberReloads()) return false;
  const { build } = readSessionReload();
  if (build === null) return true;
  return (deployedBuildId || '') !== build;
}

export function markSessionReloadSpent(deployedBuildId?: string | null): void {
  const { count } = readSessionReload();
  writeMarker(SESSION_RELOAD_KEY, JSON.stringify({ count: count + 1, build: deployedBuildId || '' }));
}

export function hasHardReloaded(): boolean {
  return readMarker(HARD_RELOAD_KEY) === APP_BUILD_ID;
}

export function markHardReloaded(): void {
  writeMarker(HARD_RELOAD_KEY, APP_BUILD_ID);
}

/**
 * Reloads the tab into the deployed build. Returns false when this tab already moved to that build,
 * so a broken build can never turn into a reload loop.
 */
export function reloadToDeployedBuild(buildId: string | null): boolean {
  if (typeof window === 'undefined') return false;
  if (!canSpendSessionReload(buildId)) return false;
  markSessionReloadSpent(buildId);
  const url = new URL(window.location.href);
  url.searchParams.set('build', buildId || 'unknown');
  window.location.replace(url.toString());
  return true;
}

/**
 * Records the running build id on <html>. It no longer moves the tab to a newer build by itself:
 * a deploy must not pull the page out from under someone. The update prompt asks first, and the
 * route-load recovery still reloads into the deployed build when a chunk this tab needs has
 * actually gone missing.
 */
export function startBuildWatcher(): () => void {
  if (typeof window === 'undefined' || typeof document === 'undefined') return () => undefined;
  // Support can read which build a phone is actually running instead of guessing from a screenshot.
  try {
    document.documentElement.dataset.build = APP_BUILD_ID;
  } catch {
    /* diagnostics only */
  }
  return () => undefined;
}
