import { chromium } from '@playwright/test';
const browser = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox'] });
const run = async (nobox) => {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 3, hasTouch: true });
  const page = await ctx.newPage();
  await page.goto(`http://127.0.0.1:5199/box-harness.html?theme=dark${nobox ? '&nobox=1' : ''}`, { waitUntil: 'domcontentloaded' });
  await page.waitForSelector(nobox ? 'main' : '[data-testid="daily-box-widget"]');
  await page.waitForTimeout(2500);
  const out = await page.evaluate(async () => {
    const dts = [];
    let last = performance.now();
    await new Promise((resolve) => {
      let n = 0;
      const tick = (now) => {
        dts.push(now - last); last = now;
        if (++n < 120) requestAnimationFrame(tick); else resolve();
      };
      requestAnimationFrame(tick);
    });
    const canvas = document.querySelector('[data-testid="daily-box-widget"] canvas');
    const gl = canvas?.getContext('webgl2') || canvas?.getContext('webgl');
    dts.sort((a, b) => a - b);
    return {
      frames: dts.length,
      medianMs: Math.round(dts[Math.floor(dts.length / 2)] * 10) / 10,
      p95Ms: Math.round(dts[Math.floor(dts.length * 0.95)] * 10) / 10,
      canvas: canvas ? { w: canvas.width, h: canvas.height, cssW: canvas.clientWidth } : null,
      gl: Boolean(gl),
    };
  });
  await ctx.close();
  return out;
};
console.log('no box   ', JSON.stringify(await run(true)));
console.log('with box ', JSON.stringify(await run(false)));
await browser.close();
