/**
 * One full page reload the moment a sign-in completes.
 *
 * On a phone the first paint after signing in can settle at the wrong layout: the dashboard comes up
 * with its content squeezed into a narrow column against one edge, and a manual refresh puts it right.
 * The owner's decision is to reload once, on purpose, rather than live with that first paint.
 *
 * Guard rails:
 *  - at most one reload per page load, and the page it reloads into never reloads again, so it cannot loop;
 *  - never on an ordinary page load, a refresh or a navigation: only on the transition into a session;
 *  - the reload waits for the route to stop moving, so a sign-in that was headed somewhere (a quiz, a
 *    profile, an offer) still lands there after the reload;
 *  - if session storage cannot hold the marker, it does not reload at all, because a loop could not be ruled out.
 */
const RELOAD_MARKER = 'quizspace:signed-in-reload';
/** How long the route must stay still before reloading, and the longest we wait for that. */
const ROUTE_QUIET_MS = 500;
const ROUTE_SETTLE_MAX_MS = 3000;

let reloadScheduled = false;

function takeReloadMarker(): boolean {
  try {
    const seen = window.sessionStorage.getItem(RELOAD_MARKER) === '1';
    window.sessionStorage.removeItem(RELOAD_MARKER);
    return seen;
  } catch {
    return false;
  }
}

function rememberReload(): boolean {
  try {
    window.sessionStorage.setItem(RELOAD_MARKER, '1');
    return true;
  } catch {
    return false;
  }
}

/** True when this page load is the reload we already did for a sign-in. Fixed for the life of the page. */
const alreadyReloadedForSignIn = typeof window === 'undefined' ? false : takeReloadMarker();

function reloadWhenRouteSettles(): void {
  const startedAt = Date.now();
  let lastHash = window.location.hash;
  let quietSince = Date.now();
  const tick = () => {
    const now = Date.now();
    if (window.location.hash !== lastHash) {
      lastHash = window.location.hash;
      quietSince = now;
    }
    if (now - quietSince >= ROUTE_QUIET_MS || now - startedAt >= ROUTE_SETTLE_MAX_MS) {
      window.location.reload();
      return;
    }
    window.setTimeout(tick, 150);
  };
  window.setTimeout(tick, 200);
}

export function reloadOnceAfterSignIn(): void {
  if (typeof window === 'undefined') return;
  if (alreadyReloadedForSignIn || reloadScheduled) return;
  if (!rememberReload()) return;
  reloadScheduled = true;
  reloadWhenRouteSettles();
}
