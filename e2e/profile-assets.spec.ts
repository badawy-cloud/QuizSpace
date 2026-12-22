import { expect, test } from '@playwright/test';

const profileId = process.env.E2E_PROFILE_ID;
const baseURL = (process.env.PLAYWRIGHT_BASE_URL || 'https://quiz-space-app.pages.dev/').replace(/\/?$/, '/');
const assetNames = [
  'boy-robotics-transparent.webp',
  'girl-pottery-transparent.webp',
  'boy-chef-transparent.webp',
  'girl-dance-transparent.webp',
  'boy-photography-transparent.webp',
  'girl-cycling-transparent.webp',
  'avatar-girl-robotics-v2.webp',
  'avatar-boy-football-analyst-v2.webp',
  'avatar-girl-design-artist-v2.webp',
  'avatar-boy-music-walker-v2.webp',
  'avatar-girl-astronomy-v2.webp',
  'avatar-boy-chess-strategist-v3.webp',
  'avatar-girl-basketball-scientist-v3.webp',
  'avatar-boy-photo-journalist-v3.webp',
  'avatar-girl-cyclist-coder-v3.webp',
  'nature-leaf-transparent.webp',
  'aurora-glass-transparent.webp',
  'galaxy-ring-transparent.webp',
  'cyber-orbit-transparent.webp',
  'ramadan-green-transparent.webp',
  'school-bus-transparent.webp',
  'school-stationary-transparent.webp',
  'star-crown-transparent.webp',
  'crystal-luxe-transparent.webp',
  'fire-trail-transparent.webp',
  'neon-orbit-transparent.webp',
  'royal-gold-transparent.webp',
  'frame-cyber-eagle-transparent.webp',
  'frame-ice-dragon-transparent.webp',
  'frame-dual-dragon-transparent.webp',
  'frame-sea-crown-transparent.webp',
  'frame-cyber-ice-ring-transparent.webp',
  'frame-inferno-spike-transparent.webp',
  'frame-royal-emerald-transparent.webp',
  'frame-wolf-guardian-transparent.webp',
  'frame-rose-thorn-transparent.webp',
];
const cachedAssetNames = [
  ...assetNames,
  'images/animated-frames/frame-aurora.gif',
  'images/animated-frames/frame-crystal-luxe.gif',
  'images/animated-frames/frame-fire.gif',
  'images/animated-frames/frame-galaxy.gif',
  'images/animated-frames/frame-nature-leaf.gif',
  'images/animated-frames/frame-neon-orbit.gif',
  'images/animated-frames/frame-royal-gold.gif',
  'images/animated-frames/frame-school-bus.gif',
  'images/animated-frames/frame-star-crown.gif',
];

async function expectLoadedImage(page: import('@playwright/test').Page, source: string) {
  const absoluteUrl = new URL(`clean-assets-replacement/${source}`, baseURL).toString();
  const imagePage = await page.context().newPage();
  try {
    const response = await imagePage.goto(absoluteUrl, { waitUntil: 'load' });
    expect(response?.ok(), `${source} should be reachable`).toBe(true);
    const contentType = response?.headers()['content-type'] || '';
    expect(contentType).toMatch(/^image\/(webp|png|jpeg)/);
    await expect.poll(() => imagePage.evaluate(() => document.images[0]?.naturalWidth || 0)).toBeGreaterThan(0);
    await expect.poll(() => imagePage.evaluate(() => document.images[0]?.naturalHeight || 0)).toBeGreaterThan(0);
  } finally {
    await imagePage.close();
  }
}

test.describe('published profile asset delivery', () => {
  test('serves every replacement avatar and frame as a loadable WebP', async ({ page }) => {
    await page.goto('./');
    for (const assetName of assetNames) {
      await expectLoadedImage(page, assetName);
    }
  });

  // The worker caches profile art on first request, never at install: a member who never opens the
  // picker should not download 45 images, which is why the precache message this test used to send no
  // longer exists (src/lib/serviceWorker.contract.test.ts pins that). What still has to be true, and is
  // what this test proves, is that the art a member does load ends up in Cache Storage for reuse.
  test('keeps every replacement avatar and frame it has served in Cache Storage for reuse', async ({ page }) => {
    test.setTimeout(180_000);
    await page.goto('./');

    await expect.poll(
      () => page.evaluate(async () => {
        const registrations = await navigator.serviceWorker.getRegistrations();
        return registrations.some((registration) => registration.active?.scriptURL.endsWith('/sw.js'));
      }),
      { timeout: 120_000, intervals: [1_000, 2_000, 5_000] },
    ).toBe(true);

    // A worker that is registered but not yet controlling the page intercepts nothing, so the fetches
    // below would never reach it.
    await expect.poll(
      () => page.evaluate(() => Boolean(navigator.serviceWorker.controller)),
      { timeout: 60_000, intervals: [500, 1_000, 2_000] },
    ).toBe(true);

    const wantedSuffixes = cachedAssetNames.map((name) => (
      name.startsWith('images/') ? name : `clean-assets-replacement/${name}`
    ));

    // Ask for every asset the way the profile picker does.
    const failed = await page.evaluate(async (suffixes) => {
      const results = await Promise.all(suffixes.map(async (suffix) => {
        try {
          const response = await fetch(`./${suffix}`, { cache: 'no-store' });
          return response.ok ? '' : `${suffix}: ${response.status}`;
        } catch (error) {
          return `${suffix}: ${String(error)}`;
        }
      }));
      return results.filter(Boolean);
    }, wantedSuffixes);
    expect(failed).toEqual([]);

    const cacheState = () => page.evaluate(async () => {
      const cacheName = (await caches.keys()).find((name) => name.startsWith('quiz-space-profile-assets-'));
      if (!cacheName) return { name: '', paths: [] as string[] };
      const cache = await caches.open(cacheName);
      const keys = await cache.keys();
      return { name: cacheName, paths: keys.map((request) => new URL(request.url).pathname) };
    });

    // cache.put is fired without being awaited by the worker, so the last asset can land a moment
    // after its response.
    await expect.poll(async () => {
      const state = await cacheState();
      return wantedSuffixes.filter((suffix) => !state.paths.some((path) => path.endsWith(suffix))).length;
    }, { timeout: 60_000, intervals: [500, 1_000, 2_000] }).toBe(0);

    const state = await cacheState();
    expect(state.name).not.toBe('');
    expect(state.paths.length).toBeGreaterThanOrEqual(wantedSuffixes.length);
    expect(state.paths.every((path) => (
      path.includes('/clean-assets-replacement/') || path.includes('/images/animated-frames/')
    ))).toBe(true);
  });
});

test.describe('authenticated profile asset persistence', () => {
  test.skip(!profileId, 'Set E2E_PROFILE_ID and PLAYWRIGHT_STORAGE_STATE for the state-changing authenticated profile test.');

  test('renders, saves, and restores a selected avatar and frame', async ({ page }) => {
    await page.goto(`./#/profile/${profileId}`);
    await expect(page.getByRole('button', { name: 'تعديل الملف الشامل' })).toBeVisible();
    await page.getByRole('button', { name: 'تعديل الملف الشامل' }).click();

    const avatarButtons = page.getByRole('button', { name: /اختيار أفاتار/ });
    const frameButtons = page.getByRole('button', { name: /اختيار إطار/ });
    await expect(avatarButtons).toHaveCount(6);
    await expect(frameButtons.first()).toBeVisible();

    for (const image of await page.locator('img[src*="clean-assets-replacement/"]').all()) {
      await expect(image).toHaveJSProperty('complete', true);
      await expect.poll(() => image.evaluate((element) => (element as HTMLImageElement).naturalWidth)).toBeGreaterThan(0);
    }

    const selectedAvatar = avatarButtons.nth(3);
    const selectedAvatarImage = selectedAvatar.locator('img');
    const selectedAvatarUrl = await selectedAvatarImage.getAttribute('src');
    expect(selectedAvatarUrl).toContain('clean-assets-replacement/');
    await selectedAvatar.click();

    const selectedFrame = frameButtons.first();
    const selectedFrameImage = selectedFrame.locator('img');
    const selectedFrameUrl = await selectedFrameImage.getAttribute('src');
    expect(selectedFrameUrl).toContain('clean-assets-replacement/');
    await selectedFrame.click();

    await page.getByRole('button', { name: 'حفظ إعدادات الملف الشامل' }).click();
    await expect(page.getByRole('button', { name: 'تعديل الملف الشامل' })).toBeVisible();

    await page.reload();
    await expect(page.getByRole('button', { name: 'تعديل الملف الشامل' })).toBeVisible();
    await page.getByRole('button', { name: 'تعديل الملف الشامل' }).click();

    const restoredAvatar = page.getByRole('button', { name: /اختيار أفاتار/ }).nth(3);
    const restoredFrame = page.getByRole('button', { name: /اختيار إطار/ }).first();
    await expect(restoredAvatar).toHaveClass(/border-primary/);
    await expect(restoredFrame).toHaveClass(/border-primary/);
  });
});

test.describe('mobile profile picker ergonomics', () => {
  test.skip(!profileId, 'Set E2E_PROFILE_ID and PLAYWRIGHT_STORAGE_STATE for the authenticated mobile picker test.');

  test('keeps avatar and frame choices at or above the 44px touch target', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(`./#/profile/${profileId}`);
    await page.getByRole('button', { name: 'تعديل الملف الشامل' }).click();

    const avatarButtons = page.getByRole('button', { name: /اختيار أفاتار/ });
    const frameButtons = page.getByRole('button', { name: /اختيار إطار/ });
    for (const button of [avatarButtons.first(), frameButtons.first()]) {
      const box = await button.boundingBox();
      expect(box?.width).toBeGreaterThanOrEqual(44);
      expect(box?.height).toBeGreaterThanOrEqual(44);
    }
  });
});
