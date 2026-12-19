import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const workerSource = readFileSync(new URL('../../public/sw.js', import.meta.url), 'utf8');
const registrationSource = readFileSync(new URL('./serviceWorker.ts', import.meta.url), 'utf8');
const promptSource = readFileSync(new URL('../components/ServiceWorkerUpdatePrompt.tsx', import.meta.url), 'utf8');

describe('service worker update contract', () => {
  it('takes over at once instead of letting an old shell outlive its build', () => {
    // The old rule kept a new worker waiting so the page was never pulled out from under anyone.
    // That is what left an old shell running against a new chunk graph. The page is no longer
    // reloaded by an update, so the worker can take over immediately.
    const installBlock = workerSource.split("self.addEventListener('activate'")[0];
    expect(installBlock).toContain('self.skipWaiting()');
    expect(workerSource).toContain('self.clients.claim()');
    expect(workerSource).toContain("event.data?.type === 'SKIP_WAITING'");
  });

  it('bypasses cached worker scripts and exposes an explicit update path', () => {
    expect(registrationSource).toContain("updateViaCache: 'none'");
    expect(registrationSource).toContain('void registration.update()');
    expect(registrationSource).toContain("type: 'SKIP_WAITING'");
    expect(promptSource).toContain('controllerchange');
    expect(promptSource).toContain('تحديث الآن');
  });

  it('names every cache after the build the worker serves, never a hand-bumped version', () => {
    // A hand-bumped version string stayed the same across deploys whenever nobody bumped it, so an
    // old shell kept its caches and could boot against a new chunk graph.
    expect(workerSource).not.toContain('CACHE_VERSION');
    expect(workerSource).toContain("fetch(appAsset('/version.json')");
    expect(workerSource).toContain('`${CACHE_PREFIX}-app-${build}`');
    expect(workerSource).toContain('`${CACHE_PREFIX}-profile-assets-${build}`');
    expect(workerSource).toContain('key.startsWith(`${CACHE_PREFIX}-`)');
  });

  it('precaches the shell but only caches profile art after it is requested', () => {
    const installBlock = workerSource.split("self.addEventListener('activate'")[0];
    expect(installBlock).toContain('cache.addAll(APP_SHELL)');
    expect(installBlock).not.toContain('PROFILE_ASSETS_TO_PRECACHE');
    expect(installBlock).not.toContain('cacheProfileAssets');
    expect(workerSource).not.toContain('PRECACHE_PROFILE_ASSETS');
    expect(registrationSource).not.toContain('precacheQuizSpaceProfileAssets');
    expect(promptSource).not.toContain('precacheQuizSpaceProfileAssets');
    expect(workerSource).toContain('/clean-assets-replacement/');
    expect(workerSource).toContain('/images/animated-frames/');
    expect(workerSource).toContain('isProfileAsset ? names.profile');
    expect(workerSource).toContain('const cached = await cache.match(event.request');
    expect(workerSource).toContain('if (cached) return cached');
    expect(workerSource).toContain('if (response.ok) cache.put(event.request');
    expect(workerSource).not.toContain('VIDEOS_TO_PRECACHE');
  });

  it('derives notification and video paths from the active deployment scope', () => {
    expect(workerSource).toContain("const APP_PATH = new URL('./', self.registration.scope).pathname.replace(/\\/$/, '')");
    expect(workerSource).toContain('const DEFAULT_CLASSROOMS_URL = `${APP_PATH}/#/classrooms`');
    expect(workerSource).not.toContain("data.url || '/quiz-space/#/classrooms'");
    expect(workerSource).not.toContain("event.notification.data?.url || '/quiz-space/#/classrooms'");
  });
});
