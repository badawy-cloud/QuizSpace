# Stale builds: how a tab moves to the new build by itself

Every deploy replaces the whole hashed asset set. A tab left open across a deploy still holds the
old entry bundle, so the next lazy route it opens asks for a chunk that no longer exists and the
import fails. That failure used to reach the route error boundary, which called it a platform
update and asked the user to reload.

## What the app does now

1. **Build identity.** `vite.config.ts` derives a build id (commit SHA from the Pages/GitHub build
   environment, a timestamp locally), inlines it as `__APP_BUILD_ID__`, and writes
   `version.json` into the build output. `public/_headers` serves `/version.json` with `no-store`,
   so the check is never answered from a cache.
2. **Self-update.** `src/lib/buildVersion.ts` compares the running id with `/version.json` on load,
   on `focus`, when the tab becomes visible, and every five minutes. When the server has moved on,
   the tab reloads into the new build once per build id. It never does that during an open quiz
   attempt (`#/quiz/...`) or while the user has text in a field.
3. **Route code that cannot be fetched.** `src/lib/routeLoadRecovery.ts` decides what to do, in
   order: retry the import once (a dropped mobile connection heals itself), move to the deployed
   build when one exists, clear the service worker and its caches once, and only then show the
   reload screen.
4. **Render faults are not build problems.** `LazyRouteErrorBoundary` in `src/app/AppRoutes.tsx`
   shows the reload screen only for a code-loading failure. An error thrown while a route renders
   gets its own card with a retry that remounts the screen and a way back home.

## When changing this

- Keep `/version.json` uncached. A cached build id makes every tab blind to deploys.
- Never let the build watcher reload during a quiz attempt or while an input holds text; losing an
  answer sheet is worse than running one build behind.
- The recovery ladder is unit-tested in `src/lib/routeLoadRecovery.test.ts`. Add a case there before
  changing the order.
