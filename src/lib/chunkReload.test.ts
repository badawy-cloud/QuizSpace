import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { isChunkLoadError } from './chunkReload';
import { canSpendSessionReload, markSessionReloadSpent, sessionReloadCount } from './buildVersion';

describe('isChunkLoadError', () => {
  it('recognises the messages a browser gives for a module that is gone', () => {
    expect(isChunkLoadError(new TypeError('Failed to fetch dynamically imported module: /assets/x.js'))).toBe(true);
    expect(isChunkLoadError(new Error('error loading dynamically imported module'))).toBe(true);
    expect(isChunkLoadError(new Error('Importing a module script failed.'))).toBe(true);
    expect(isChunkLoadError(new Error('Loading chunk 42 failed.'))).toBe(true);
    expect(isChunkLoadError(new Error('Unable to preload CSS for /assets/x.css'))).toBe(true);
  });

  it('recognises a stale chunk that came back as the HTML fallback page', () => {
    // A replaced asset answers 404 with the HTML shell, and the browser reports the MIME mismatch.
    expect(isChunkLoadError(new Error('Failed to load module script: Expected a JavaScript module script but the server responded with a MIME type of "text/html". Strict MIME type checking is enforced for module scripts per HTML spec.'))).toBe(true);
  });

  it('never calls a render fault a loading problem', () => {
    expect(isChunkLoadError(new Error("Cannot read properties of undefined (reading 'id')"))).toBe(false);
    expect(isChunkLoadError(new Error('BOOTSTRAP_REQUEST_TIMEOUT'))).toBe(false);
  });
});

describe('the automatic reloads a tab may spend', () => {
  it('spends one reload for each build it has not reached, and never a second for the same build', () => {
    // The deployed build cannot be read (version.json blocked, or the connection dropped): the tab
    // still gets its one reload, and the same unreadable build is not a reason for another.
    expect(canSpendSessionReload(null)).toBe(true);
    markSessionReloadSpent(null);
    expect(sessionReloadCount()).toBe(1);
    expect(canSpendSessionReload(null)).toBe(false);

    // A deploy that landed while the recovery was running is a new build, so it gets its own reload.
    expect(canSpendSessionReload('build-a')).toBe(true);
    markSessionReloadSpent('build-a');
    expect(sessionReloadCount()).toBe(2);
    // The same build again is the same failure: reloading it again is the loop the guard stops.
    expect(canSpendSessionReload('build-a')).toBe(false);

    // This app deploys several times an evening. Every one of those is a new build, so a tab left
    // open across a night of deploys keeps recovering instead of dying on the third one.
    expect(canSpendSessionReload('build-b')).toBe(true);
    markSessionReloadSpent('build-b');
    expect(canSpendSessionReload('build-b')).toBe(false);
    expect(canSpendSessionReload('build-c')).toBe(true);
    markSessionReloadSpent('build-c');
    expect(sessionReloadCount()).toBe(4);
    expect(canSpendSessionReload('build-c')).toBe(false);
    expect(canSpendSessionReload('build-d')).toBe(true);
  });

  it('is never spent on a preload failure, which does not reload the page at all', () => {
    const source = readFileSync(new URL('./chunkReload.ts', import.meta.url), 'utf8');
    expect(source).not.toContain('reloadToDeployedBuild');
    expect(source).toContain("addEventListener('vite:preloadError'");
  });

  it('never swallows a preload failure, which would hand the route an undefined module', () => {
    // Vite hands this event the import's catch, so preventDefault() made the import resolve with
    // undefined: "Cannot read properties of undefined (reading 'ExploreSection')". The failure has to
    // stay a failure for the route's own recovery to see it.
    const source = readFileSync(new URL('./chunkReload.ts', import.meta.url), 'utf8');
    expect(source).not.toContain('event.preventDefault');
  });
});
