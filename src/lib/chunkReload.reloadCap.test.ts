import { afterEach, describe, expect, it, vi } from 'vitest';
import { readFileSync } from 'node:fs';
import { isChunkLoadError } from './chunkReload';

/**
 * One automatic reload per page, and never a second for the same build.
 *
 * The reload exists because a deploy replaces every hashed chunk at once: a tab left open asks for a
 * chunk that no longer exists, and dropping the worker and the caches gets it to the deployed build.
 * What must never happen is the reload repeating - a page that reloads itself over and over is the
 * worst state this app can be in, because nothing on the screen can be used to stop it.
 *
 * These tests drive the real module with a fake window, so the guard is exercised as written rather
 * than described.
 */

type Harness = { replace: ReturnType<typeof vi.fn>; store: Map<string, string> };

function installWindow(options: { storage: 'ok' | 'throws' }): Harness {
  const replace = vi.fn();
  const store = new Map<string, string>();
  const sessionStorage = options.storage === 'ok'
    ? {
      getItem: (key: string) => (store.has(key) ? store.get(key)! : null),
      setItem: (key: string, value: string) => { store.set(key, value); },
      removeItem: (key: string) => { store.delete(key); },
    }
    : {
      // What a browser with cookies blocked does: the object exists and every call throws.
      getItem: () => { throw new Error('storage blocked'); },
      setItem: () => { throw new Error('storage blocked'); },
      removeItem: () => { throw new Error('storage blocked'); },
    };

  Object.defineProperty(globalThis, 'window', {
    configurable: true,
    writable: true,
    value: {
      location: { href: 'https://www.quiz-space.live/#/profile', replace },
      sessionStorage,
      caches: { keys: async () => [], delete: async () => true },
    },
  });
  // navigator is an accessor on the node global, so it is redefined rather than assigned.
  Object.defineProperty(globalThis, 'navigator', {
    configurable: true,
    writable: true,
    value: { serviceWorker: { getRegistrations: async () => [] } },
  });
  return { replace, store };
}

/** A fresh copy of the modules, so one test's spent reload is not the next test's. */
async function loadRecovery() {
  vi.resetModules();
  return import('./chunkReload');
}

afterEach(() => {
  delete (globalThis as unknown as { window?: unknown }).window;
  delete (globalThis as unknown as { navigator?: unknown }).navigator;
});

describe('an automatic reload cannot be started twice', () => {
  it('starts one reload when two routes fail together, not two', async () => {
    const harness = installWindow({ storage: 'ok' });
    const { recoverFromChunkFailure } = await loadRecovery();

    // A deploy breaks every lazy chunk at once, so two routes reach recovery in the same tick.
    const results = await Promise.all([
      recoverFromChunkFailure('build-a'),
      recoverFromChunkFailure('build-a'),
    ]);

    expect(results.filter(Boolean)).toHaveLength(1);
    expect(harness.replace).toHaveBeenCalledTimes(1);
  });

  it('refuses the next failure in the same page', async () => {
    const harness = installWindow({ storage: 'ok' });
    const { recoverFromChunkFailure } = await loadRecovery();

    expect(await recoverFromChunkFailure('build-a')).toBe(true);
    expect(await recoverFromChunkFailure('build-b')).toBe(false);

    expect(harness.replace).toHaveBeenCalledTimes(1);
  });

  it('refuses to reload again for the build it already reloaded into', async () => {
    const harness = installWindow({ storage: 'ok' });
    const first = await loadRecovery();
    expect(await first.recoverFromChunkFailure('build-a')).toBe(true);

    // The reloaded page: new module state, same session, same build still deployed.
    const second = await loadRecovery();
    expect(await second.recoverFromChunkFailure('build-a')).toBe(false);

    expect(harness.replace).toHaveBeenCalledTimes(1);
  });

  it('never reloads when the browser cannot remember that it did', async () => {
    // Blocked storage means a reload would be forgotten, so the next page load would reload again,
    // for as long as the failure lasts. The error screen is the honest answer instead.
    const harness = installWindow({ storage: 'throws' });
    const { recoverFromChunkFailure } = await loadRecovery();

    expect(await recoverFromChunkFailure('build-a')).toBe(false);
    expect(await recoverFromChunkFailure('build-a')).toBe(false);

    expect(harness.replace).not.toHaveBeenCalled();
  });
});

describe('nothing reloads on a bootstrap timeout', () => {
  it('does not treat a bootstrap deadline as a chunk that could not be fetched', () => {
    expect(isChunkLoadError(new Error('BOOTSTRAP_TIMEOUT:profile-stats'))).toBe(false);
    expect(isChunkLoadError(new Error('BOOTSTRAP_TIMEOUT:get-session'))).toBe(false);
  });

  it('keeps the account bootstrap free of any reload of its own', () => {
    const bootstrap = readFileSync(new URL('../hooks/useAuthBootstrap.ts', import.meta.url), 'utf8');
    expect(bootstrap).not.toContain('location.reload');
    expect(bootstrap).not.toContain('location.replace');
    expect(bootstrap).not.toContain('recoverFromChunkFailure');
    expect(bootstrap).not.toContain('hardReload');
    expect(bootstrap).not.toContain('reloadOnceAfterSignIn');
  });

  it('reports a missed paint budget as information, not as an error', () => {
    const bootstrap = readFileSync(new URL('../hooks/useAuthBootstrap.ts', import.meta.url), 'utf8');
    // The miss is expected on a healthy cold load, so it must not be the branch that logs an error.
    expect(bootstrap).toContain('if (isBootstrapTimeout(e))');
    const missBranch = bootstrap.slice(bootstrap.indexOf('if (isBootstrapTimeout(e))'));
    expect(missBranch.indexOf('console.info')).toBeGreaterThan(-1);
    expect(missBranch.indexOf('console.info')).toBeLessThan(missBranch.indexOf('console.error'));
  });

  it('does not read the profile bundle again for an auth event after the first read started', () => {
    const bootstrap = readFileSync(new URL('../hooks/useAuthBootstrap.ts', import.meta.url), 'utf8');
    expect(bootstrap).toContain('if (statsRead) statsReadForUserRef.current = user.id;');
  });
});
