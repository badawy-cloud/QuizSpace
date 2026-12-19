// Loading a component chunk that may be gone after a deploy.
//
// Every deploy replaces the whole hashed asset set, so a tab left open across one asks for a chunk
// that no longer exists. A component-level lazy load (the robot guide, the lanyard card, the support
// card) used to fail straight into the route error boundary and stay there, even though a reload
// would have brought the new build. This gives those loads the same recovery the routes have: a
// chunk that will not load reloads the page once onto the deployed build, and anything the module
// throws while it renders is passed straight through, because that is not a loading problem.
//
// A load that resolves without a component in it is the same missing chunk seen from the other side,
// and is reported as one (requireLoadedModule) instead of surfacing as a TypeError.

import React from 'react';
import { isChunkLoadError } from './chunkReload';
import { MAX_IMPORT_ATTEMPTS, recoverRouteLoad } from './routeLoadRecovery';

/**
 * A module that came back without the component in it did not really load.
 *
 * A chunk that is gone (a tab left open across a deploy, an evicted cache entry, a connection that
 * dropped mid-download) can resolve to nothing at all. Reading a component off that empty result is
 * a TypeError: "Cannot read properties of undefined (reading 'ExploreSection')", or "... (reading
 * 'default')" for a plain lazy route. A TypeError is not recognisable as a loading problem, so the
 * failure used to land on the "something went wrong on this page" screen with no way out, while the
 * one thing that would have fixed it, moving to the deployed build, was never tried. Naming it a
 * chunk error puts it back on the recovery path.
 */
function emptyModuleError(label: string): Error {
  const error = new Error(`CHUNK_LOAD_EMPTY_MODULE:${label}`);
  error.name = 'ChunkLoadError';
  return error;
}

/** Rejects a load that produced no component, so it is handled like any other missing chunk. */
export function requireLoadedModule<T>(loaded: { default?: T } | null | undefined, label: string): { default: T } {
  if (!loaded || typeof loaded !== 'object' || loaded.default === undefined || loaded.default === null) {
    throw emptyModuleError(label);
  }
  return loaded as { default: T };
}

/**
 * How long one chunk import may take before the page stops waiting for it.
 *
 * A chunk that never arrives is not a slow chunk: nothing rejects, so no error boundary ever hears
 * about it and the Suspense fallback under it stays on screen for the life of the tab. This is the
 * backstop that ends that wait.
 *
 * It is deliberately far above honest slowness, because a route load really is slow on a cold
 * browser. Measured on the live site with a browser that had never fetched the site before: Explore
 * stayed on its skeleton for 59 s and rendered at 67 s, paying 12.6-18.8 s for each of eleven chunks
 * it pulls before its first paint. A deadline anywhere near that would show the error card over a
 * page that was arriving normally. The skeleton therefore offers a way out at 12 s (see
 * RouteLoadingFallback) while the load carries on, and this deadline is only for a wait that is
 * genuinely dead: two minutes, after which nothing has arrived and nothing will.
 */
export const CHUNK_LOAD_DEADLINE_MS = 120_000;

export function withChunkDeadline<T>(
  load: Promise<T>,
  label: string,
  deadlineMs: number = CHUNK_LOAD_DEADLINE_MS,
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      const error = new Error(`CHUNK_LOAD_TIMEOUT:${label}`) as Error & { routeLoadFailed?: boolean };
      error.routeLoadFailed = true;
      reject(error);
    }, deadlineMs);
    load.then(
      (value) => { clearTimeout(timer); resolve(value); },
      (error) => { clearTimeout(timer); reject(error); },
    );
  });
}

/**
 * Imports one chunk, with the recovery a missing chunk deserves, and returns its module.
 *
 * This is the loader itself rather than a `React.lazy` around it, because React caches a lazy
 * payload that rejected for the life of the component: re-rendering it throws the same error again
 * without asking the server. A caller that can make a new lazy (see AppRoutes' route components)
 * gets a real second attempt out of this.
 */
export async function loadChunkWithRecovery<T>(
  loader: () => Promise<T>,
  label: string,
): Promise<T> {
  let lastError: unknown;
  for (let attempt = 1; attempt <= MAX_IMPORT_ATTEMPTS; attempt += 1) {
    try {
      // A load that hangs never reaches the catch below, so it needs its own way out: the deadline
      // turns it into a failure the boundary can render.
      return await withChunkDeadline(loader(), label);
    } catch (error) {
      lastError = error;
      // An error thrown while the module renders is not a loading problem: the boundary reports it.
      if (!isChunkLoadError(error)) throw error;
      const recovery = await recoverRouteLoad(attempt);
      if (recovery === 'retry-import') {
        // A dropped connection is the usual cause on a phone; one more try often just works.
        await new Promise(resolve => window.setTimeout(resolve, 400 * attempt));
        continue;
      }
      // The page is on its way to a usable build; hold the skeleton until it leaves.
      if (recovery === 'reload-new-build' || recovery === 'hard-reload') {
        return new Promise<never>(() => undefined);
      }
      break;
    }
  }
  const failure = new Error(`CHUNK_LOAD_FAILED:${label}`) as Error & { routeLoadFailed?: boolean; cause?: unknown };
  failure.routeLoadFailed = true;
  failure.cause = lastError;
  throw failure;
}

/**
 * A `React.lazy` component for a chunk that may be gone after a deploy.
 *
 * The import is checked before React sees it (see requireLoadedModule): an empty module is reported
 * as a missing chunk, never as an undefined component.
 */
export function lazyWithChunkRecovery<T extends React.ComponentType<any>>(
  loader: () => Promise<{ default: T }>,
  label: string,
) {
  return React.lazy(() => loadChunkWithRecovery(loader, label).then(loaded => requireLoadedModule(loaded, label)));
}
