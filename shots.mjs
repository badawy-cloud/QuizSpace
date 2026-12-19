import { chromium } from 'playwright';
import fs from 'node:fs';

const OUT = '/downloads';
const FRAMES = '/tmp/frames';
const URL = 'http://127.0.0.1:5199/harness.html?date=2026-12-09&level=0';

fs.rmSync(FRAMES, { recursive: true, force: true });
fs.mkdirSync(FRAMES, { recursive: true });

const browser = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox'] });
const ctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'ar-EG' });
const page = await ctx.newPage();
page.on('pageerror', (e) => console.log('PAGE EXCEPTION:', e.message));

await page.goto(URL, { waitUntil: 'networkidle' });
await page.waitForSelector('[data-testid="secret-word-game"]');
await page.evaluate(() => document.fonts.ready);
await page.waitForTimeout(400);

const level = await page.evaluate(() => ({
  secret: window.__harnessLevel.secret,
  category: window.__harnessLevel.category,
  level: window.__harnessLevel.level,
  size: window.__harnessLevel.size,
  words: window.__harnessLevel.words,
  placements: window.__harnessLevel.placements.map((p) => ({ word: p.word, cells: p.cells })),
  leftover: window.__harnessLevel.leftover,
}));
console.log('LEVEL', level.level, level.category, 'size', level.size, 'words', level.words.length, 'secret', level.secret);

let frame = 0;
const grab = async () => { frame += 1; await page.screenshot({ path: `${FRAMES}/f${String(frame).padStart(4, '0')}.png` }); };
const beat = async (n, ms = 100) => { for (let i = 0; i < n; i++) { await grab(); if (ms) await page.waitForTimeout(ms); } };
const shot = async (name) => { await page.screenshot({ path: `${OUT}/${name}.png` }); console.log('shot', name); };
const tapCell = async (r, c, wait = 90) => { await page.locator(`[data-cell="${r}-${c}"]`).click(); await page.waitForTimeout(wait); };
const findWord = async (placement, wait = 90) => {
  const first = placement.cells[0];
  const last = placement.cells[placement.cells.length - 1];
  await tapCell(first[0], first[1], wait);
  await tapCell(last[0], last[1], wait);
};

await beat(4, 110);
await shot('sw-01-level-1');

const order = [...level.placements].sort((a, b) => b.word.length - a.word.length);
for (const placement of order.slice(0, 4)) { await findWord(placement, 80); await beat(2, 90); }
await shot('sw-02-highlighter');

const marks = await page.evaluate(() => document.querySelectorAll('[data-mark]').length);
const markBoxes = await page.evaluate(() => [...document.querySelectorAll('[data-mark]')].map((n) => { const b = n.getBoundingClientRect(); return `${n.getAttribute('data-mark')}:${Math.round(b.width)}x${Math.round(b.height)}`; }));
console.log('MARKS', marks, markBoxes.join(' '));

for (const placement of order.slice(4)) { await findWord(placement, 70); await beat(2, 90); }
await page.waitForSelector('[data-testid="sw-done"]', { timeout: 8000 });
await beat(6, 140);
await shot('sw-03-level-done');

await page.locator('[data-testid="sw-next"]').click();
await page.waitForTimeout(700);
await page.waitForSelector('[data-testid="secret-word-game"]');
await beat(3, 120);
await shot('sw-04-level-2');
const second = await page.evaluate(() => ({ level: window.__harnessLevel.level, size: window.__harnessLevel.size, words: window.__harnessLevel.words.length, marks: document.querySelectorAll('[data-mark]').length }));
console.log('SECOND', JSON.stringify(second));

await ctx.close();
await browser.close();
console.log('frames', frame);
