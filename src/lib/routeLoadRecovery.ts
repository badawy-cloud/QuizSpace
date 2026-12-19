// What to do when a route's code cannot be loaded.
//
// The old behaviour reloaded once, inside a 30 s guard, and showed the "reload to get the latest
// version" screen when that one attempt did not happen. That screen was also shown for every other
// error a route could throw, so a plain network miss or a real bug was dressed up as a platform
// update and a reload could never fix it.
//
// The decision below separates the three cases: a newer build really is deployed (move to it), the
// chunk just could not be fetched (try the import again), or the page's copy of the app is unusable
// (clear the worker and caches once, then give up honestly).

import { isChunkLoadError, recoverFromChunkFailure } from './chunkReload';
import {
  APP_BUILD_ID,
  canSpendSessionReload,
  fetchDeployedBuildId,
  isQuizAttemptOpen,
} from './buildVersion';

export type RouteLoadRecovery = 'retry-import' | 'reload-new-build' | 'hard-reload' | 'give-up';

/** Imports tried for one route before the page stops retrying and looks at the build instead. */
export const MAX_IMPORT_ATTEMPTS = 2;

export interface RouteLoadState {
  /** True only for a module/CSS loading failure, never for an error thrown while rendering. */
  isChunkError: boolean;
  /** How many imports of this route have already failed in this page. */
  importAttempts: number;
  /** Whether the server serves a build other than the one this page runs. */
  newBuildDeployed: boolean;
  /** Whether this tab may still reload itself to reach the deployed build. */
  reloadAvailable: boolean;
  /** Whether a quiz attempt is open on this page, which an automatic reload would eat. */
  quizAttemptOpen: boolean;
}

export function decideRouteLoadRecovery(state: RouteLoadState): RouteLoadRecovery {
  // An open attempt outranks every other answer, including a deploy: the one thing worse than a page
  // that needs a refresh is a reload over a member's answers. The card is shown instead, and its own
  // reload button is there for whoever decides the attempt is already lost.
  if (state.quizAttemptOpen) return 'give-up';
  // A route that threw while rendering is not, on its own, a stale build: reloading cannot fix a
  // real bug, and calling one a platform update would be a lie the user can never act on.
  //
  // But a page running an older build than the server serves fails in ways that look exactly like a
  // render fault: a chunk that resolves to nothing, an export that moved, "reading 'default' of
  // undefined". Those pages used to end on the error card and stay there, which is what a returning
  // visitor hit after a deploy. When the server has a different build and this tab may still spend
  // a reload, one reload into that build settles it; if the fault survives on the new build it is a
  // real bug and the card is the honest answer.
  if (!state.isChunkError) {
    return state.newBuildDeployed && state.reloadAvailable ? 'reload-new-build' : 'give-up';
  }
  if (state.newBuildDeployed) return state.reloadAvailable ? 'reload-new-build' : 'give-up';
  if (state.importAttempts < MAX_IMPORT_ATTEMPTS) return 'retry-import';
  if (state.reloadAvailable) return 'hard-reload';
  return 'give-up';
}

/**
 * Decides and performs the recovery for one failed route import. The result is what actually
 * happened, not only what was decided: when the reload cannot start (this page already spent it for
 * this build) the answer is 'give-up', so the caller shows the screen instead of waiting on a reload
 * that will never come.
 */
export async function recoverRouteLoad(
  importAttempts: number,
  options: { isChunkError?: boolean } = {},
): Promise<RouteLoadRecovery> {
  const deployed = await fetchDeployedBuildId();
  const newBuildDeployed = Boolean(deployed && APP_BUILD_ID !== 'dev' && deployed !== APP_BUILD_ID);
  const decision = decideRouteLoadRecovery({
    isChunkError: options.isChunkError !== false,
    importAttempts,
    newBuildDeployed,
    reloadAvailable: canSpendSessionReload(deployed),
    quizAttemptOpen: isQuizAttemptOpen(),
  });
  if (decision === 'reload-new-build' || decision === 'hard-reload') {
    const started = await recoverFromChunkFailure(deployed);
    if (!started) return 'give-up';
  }
  return decision;
}

/** True when a failed import should be treated as "this page cannot load that code at all". */
export function isRouteLoadFailure(error: unknown): boolean {
  return isChunkLoadError(error) || Boolean((error as { routeLoadFailed?: boolean } | null)?.routeLoadFailed);
}
