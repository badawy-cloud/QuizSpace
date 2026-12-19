import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { isQuizAttemptOpen } from './buildVersion';
import { MAX_IMPORT_ATTEMPTS, decideRouteLoadRecovery, isRouteLoadFailure } from './routeLoadRecovery';

const state = (overrides: Partial<Parameters<typeof decideRouteLoadRecovery>[0]> = {}) => ({
  isChunkError: true,
  importAttempts: 1,
  newBuildDeployed: false,
  reloadAvailable: true,
  quizAttemptOpen: false,
  ...overrides,
});

describe('decideRouteLoadRecovery', () => {
  it('does not reload for a render fault on the build the server serves', () => {
    expect(decideRouteLoadRecovery(state({ isChunkError: false }))).toBe('give-up');
    // A deploy with no reload left: the card is honest, a reload would loop.
    expect(decideRouteLoadRecovery(state({ isChunkError: false, newBuildDeployed: true, reloadAvailable: false }))).toBe('give-up');
  });

  it('moves a stale page to the deployed build when a render fault is what a stale build looks like', () => {
    // "reading 'default' of undefined" after a deploy is a page running an older build, not a bug in
    // the route: one capped reload into the deployed build settles it.
    expect(decideRouteLoadRecovery(state({ isChunkError: false, newBuildDeployed: true, reloadAvailable: true }))).toBe('reload-new-build');
  });

  it('moves to the deployed build when the server has one, before anything else', () => {
    expect(decideRouteLoadRecovery(state({ newBuildDeployed: true }))).toBe('reload-new-build');
    expect(decideRouteLoadRecovery(state({ newBuildDeployed: true, importAttempts: 9 }))).toBe('reload-new-build');
  });

  it('retries the import while attempts remain, so a dropped connection heals itself', () => {
    expect(decideRouteLoadRecovery(state({ importAttempts: 1 }))).toBe('retry-import');
  });

  it('clears the worker and caches once before giving up', () => {
    expect(decideRouteLoadRecovery(state({ importAttempts: MAX_IMPORT_ATTEMPTS }))).toBe('hard-reload');
  });

  it('stops after the cache-clearing reload instead of looping', () => {
    expect(decideRouteLoadRecovery(state({ importAttempts: MAX_IMPORT_ATTEMPTS, reloadAvailable: false }))).toBe('give-up');
  });

  it('gives up only when the tab has spent its reloads, never as the first answer', () => {
    const spent = { importAttempts: MAX_IMPORT_ATTEMPTS, reloadAvailable: false };
    expect(decideRouteLoadRecovery(state(spent))).toBe('give-up');
    // A deploy is not a reason to reload a tab that has no reload left: that would loop the page.
    expect(decideRouteLoadRecovery(state({ ...spent, newBuildDeployed: true }))).toBe('give-up');
    // While a reload is still available, a deploy always wins over the error card.
    expect(decideRouteLoadRecovery(state({ importAttempts: MAX_IMPORT_ATTEMPTS, newBuildDeployed: true, reloadAvailable: true }))).toBe('reload-new-build');
  });
});

describe('an open quiz attempt', () => {
  it('is never reloaded over, whatever the page could otherwise do', () => {
    // A deploy is the strongest reason to reload, and it still loses to an attempt in progress.
    expect(decideRouteLoadRecovery(state({ quizAttemptOpen: true, newBuildDeployed: true }))).toBe('give-up');
    expect(decideRouteLoadRecovery(state({ quizAttemptOpen: true, importAttempts: MAX_IMPORT_ATTEMPTS }))).toBe('give-up');
    expect(decideRouteLoadRecovery(state({ quizAttemptOpen: true, isChunkError: false, newBuildDeployed: true }))).toBe('give-up');
    // The same page with nothing in progress takes the reload, so the guard is the attempt alone.
    expect(decideRouteLoadRecovery(state({ newBuildDeployed: true }))).toBe('reload-new-build');
  });
});

describe('isRouteLoadFailure', () => {
  it('recognises a chunk that could not be fetched', () => {
    expect(isRouteLoadFailure(new Error('Failed to fetch dynamically imported module: /assets/x.js'))).toBe(true);
  });

  it('recognises a route that gave up after its retries', () => {
    expect(isRouteLoadFailure(Object.assign(new Error('ROUTE_LOAD_FAILED:landing'), { routeLoadFailed: true }))).toBe(true);
  });

  it('does not treat a render fault as a build problem', () => {
    expect(isRouteLoadFailure(new Error("Cannot read properties of undefined (reading 'id')"))).toBe(false);
  });
});

describe('isQuizAttemptOpen', () => {
  it('protects an open quiz attempt from an automatic reload', () => {
    expect(isQuizAttemptOpen('#/quiz/abc123')).toBe(true);
    expect(isQuizAttemptOpen('#/dashboard')).toBe(false);
    expect(isQuizAttemptOpen('#/dashboard/my-quizzes')).toBe(false);
    expect(isQuizAttemptOpen('')).toBe(false);
  });
});

describe('the build watcher is wired into the app', () => {
  it('starts from the entry point', () => {
    const source = readFileSync(new URL('../main.tsx', import.meta.url), 'utf8');
    expect(source).toContain('startBuildWatcher()');
  });
});
