// Chunk loading helpers: recognise a module that could not be fetched, and the last-resort reload
// that drops the service worker and its caches. The decision about what to do with a failure lives
// in routeLoadRecovery.ts.

import {
  canSpendSessionReload,
  fetchDeployedBuildId,
  markSessionReloadSpent,
} from './buildVersion';

const CHUNK_ERROR_PATTERN =
  /Failed to fetch dynamically imported module|Importing a module script failed|error loading dynamically imported module|Loading chunk [\w-]+ failed|Loading CSS chunk|Unable to preload CSS|ChunkLoadError|dynamically imported module|Failed to load module script|Expected a JavaScript module script|MIME type of "text\/html"/i;

export function isChunkLoadError(error: unknown): boolean {
  const message = typeof error === 'string' ? error : (error as { message?: string } | null)?.message || String(error ?? '');
  return CHUNK_ERROR_PATTERN.test(message) || (error as { name?: string } | null)?.name === 'ChunkLoadError';
}

/** Drops the service worker and the app caches, so the next load cannot be answered from the dead build. */
async function dropAppCaches(): Promise<void> {
  try {
    const registrations = await navigator.serviceWorker?.getRegistrations?.();
    await Promise.all((registrations || []).map(registration => registration.unregister()));
    const keys = await window.caches?.keys?.();
    await Promise.all((keys || []).filter(key => key.startsWith('quiz-space-app-')).map(key => window.caches.delete(key)));
  } catch {
    /* the reload below is what matters */
  }
}

/** Last resort for the error screen button: drop the service worker and app caches, then reload. */
export async function hardReload(): Promise<void> {
  await dropAppCaches();
  const url = new URL(window.location.href);
  url.searchParams.set('asset-retry', Date.now().toString());
  window.location.replace(url.toString());
}

/** Set the moment one automatic reload starts, so a second failure in this page cannot start one. */
let automaticReloadInFlight = false;

/** Test seam: forget that a reload started, so a test can exercise the next page's attempt. */
export function resetAutomaticReloadLatch(): void {
  automaticReloadInFlight = false;
}

/**
 * The one reload a chunk that will not load is allowed.
 *
 * The service worker and the app caches go first: on an installed app those are what would hand the
 * same dead build back. The guard is keyed to the build the page moves to, so after the reload the
 * guard matches the build the page now runs, and a second failure shows the error screen instead of
 * reloading again. Returns false when this page already spent its reload.
 */
export async function recoverFromChunkFailure(deployedBuildId?: string | null): Promise<boolean> {
  if (typeof window === 'undefined') return false;
  // Checked and set before the first await. A deploy replaces every chunk at once, so two routes
  // fail together, and each used to await the deployed build id before either marked the reload
  // spent: both passed the guard and both called replace(). One navigation won that race, but
  // nothing in the code said only one reload may start.
  if (automaticReloadInFlight) return false;
  automaticReloadInFlight = true;
  const buildId = deployedBuildId === undefined ? await fetchDeployedBuildId() : deployedBuildId;
  if (!canSpendSessionReload(buildId)) {
    // No reload will happen, so the latch is released: a later failure for a build this tab has not
    // reached yet still gets its own single attempt.
    automaticReloadInFlight = false;
    return false;
  }
  markSessionReloadSpent(buildId);
  await dropAppCaches();
  const url = new URL(window.location.href);
  url.searchParams.set('build', buildId || 'unknown');
  window.location.replace(url.toString());
  return true;
}

/**
 * A preload or prefetch failure is not a reason to throw the page away, and it is not a reason to
 * hide it either.
 *
 * This used to reload the tab into the deployed build, which meant every deploy could pull the page
 * out from under whoever was using it, once per deploy. So it stopped reloading and started calling
 * preventDefault() on the failure. That was worse than it looked: Vite's preload helper hands the
 * failure to this handler as the catch of the import (`import().catch(handler)`), so a prevented
 * error made the import promise resolve with the handler's return value, which is undefined. The
 * route then got an undefined module and died on "Cannot read properties of undefined (reading
 * 'ExploreSection')" (or "... (reading 'default')"), a TypeError that no part of the app recognised
 * as a missing chunk: nothing moved to the deployed build, and the retry button re-threw the same
 * cached error.
 *
 * Leaving the event alone keeps the real chunk error, which the route's own recovery recognises and
 * acts on. A preload nobody is waiting for still only reaches the console.
 */
export function installChunkReloadHandler(): void {
  window.addEventListener('vite:preloadError', event => {
    if (!isChunkLoadError((event as unknown as { payload?: unknown }).payload)) return;
    // Never preventDefault here: see above. The route that needs this code decides what to do.
    console.warn('A preloaded chunk was gone; the screen that needs it will reload or retry.');
  });
  window.addEventListener('unhandledrejection', event => {
    if (!isChunkLoadError(event.reason)) return;
    console.warn('A chunk fetch failed outside a route load; leaving the page alone.');
  });
}
