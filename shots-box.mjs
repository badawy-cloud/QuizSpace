import { chromium } from '@playwright/test';
import fs from 'node:fs';

const OUT = process.env.OUT || '/downloads/box';
const theme = process.argv[2] || 'dark';
fs.mkdirSync(OUT, { recursive: true });

const browser = await chromium.launch({
  executablePath: '/usr/bin/google-chrome',
  args: ['--no-sandbox', '--enable-unsafe-swiftshader'],
});
const ctx = await browser.newContext({
  viewport: { width: 390, height: 844 },
  deviceScaleFactor: 3,
  hasTouch: true,
  locale: 'ar-EG',
  reducedMotion: 'no-preference',
});
const page = await ctx.newPage();
page.on('pageerror', (e) => console.log('PAGE ERROR:', e.message));

const open = async (state) => {
  await page.goto(`http://127.0.0.1:5199/box-harness.html?theme=${theme}&state=${state}`, { waitUntil: 'networkidle' });
  await page.waitForSelector('[data-testid="daily-box-widget"]');
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(600);
};
const shot = async (name) => {
  await page.screenshot({ path: `${OUT}/${theme}-${name}.png` });
  console.log('shot', name);
};

await open('ready');
await shot('1-corner');

// The flight, scrubbed frame by frame so each one is the frame it says it is.
await page.click('[data-testid="daily-box-widget"]');
await page.evaluate(() => {
  const g = window.gsap;
  g.globalTimeline.pause();
  window.__base = g.globalTimeline.time();
});
for (const [name, offset] of [['2-flight', 0.14], ['3-turn', 0.3], ['4-arrive', 0.52], ['5-landed', 0.66]]) {
  await page.evaluate((o) => window.gsap.globalTimeline.time(window.__base + o), offset);
  await page.waitForTimeout(140);
  await shot(name);
}
await page.evaluate(() => window.gsap.globalTimeline.resume());

// The box's own opening runs on its own clock, so these are timed from the click.
await open('ready');
await page.click('[data-testid="daily-box-widget"]');
await page.waitForTimeout(2400);
await shot('6-opening');
await page.waitForTimeout(1600);
await shot('7-settled');

await open('locked');
await page.click('[data-testid="daily-box-widget"]');
await page.waitForTimeout(1100);
await shot('8-locked');

await browser.close();
