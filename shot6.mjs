import { chromium } from '@playwright/test';
const theme = process.argv[2] || 'dark';
const stub = process.argv[3] === 'stub';
const frames = JSON.parse(process.argv[4]);
const state = process.argv[5] || 'ready';
const browser = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox'] });
for (const [name, wait] of frames) {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, reducedMotion: 'no-preference' });
  const page = await ctx.newPage();
  if (stub) {
    await page.addInitScript(() => {
      const original = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function (type, ...rest) {
        if (type === 'webgl' || type === 'webgl2' || type === 'experimental-webgl') return null;
        return original.call(this, type, ...rest);
      };
    });
  }
  await page.goto(`http://127.0.0.1:5199/box-harness.html?theme=${theme}&state=${state}`, { waitUntil: 'domcontentloaded' });
  await page.waitForSelector('[data-testid="daily-box-widget"]');
  await page.waitForTimeout(600);
  if (wait >= 0) {
    await page.click('[data-testid="daily-box-widget"]', { force: true });
    await page.waitForTimeout(wait);
  }
  await page.screenshot({ path: `/downloads/box/${theme}-${name}.png` });
  console.log('shot', name);
  await ctx.close();
}
await browser.close();
console.log('done');
