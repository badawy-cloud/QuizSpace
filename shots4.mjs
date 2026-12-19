import { chromium } from 'playwright';
const b = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox'] });
const ctx = await b.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, locale: 'ar-EG' });
const p = await ctx.newPage();
p.on('pageerror', e => console.log('PAGE EXCEPTION:', e.message));
await p.goto('http://127.0.0.1:5199/harness.html?date=2026-12-09&level=0', { waitUntil: 'networkidle' });
await p.waitForSelector('[data-testid="secret-word-game"]');
await p.evaluate(() => document.fonts.ready);
await p.waitForTimeout(400);
const info = await p.evaluate(() => {
  const lvl = window.__harnessLevel;
  const w = lvl.placements.find(pl => pl.cells.length >= 4);
  return { word: w.word, cells: w.cells };
});
console.log('drag word', info.word, JSON.stringify(info.cells));
const center = async ([r, c]) => {
  const box = await p.locator(`[data-cell="${r}-${c}"]`).boundingBox();
  return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
};
const first = await center(info.cells[0]);
await p.mouse.move(first.x, first.y);
await p.mouse.down();
for (const cell of info.cells.slice(1)) {
  const pt = await center(cell);
  await p.mouse.move(pt.x, pt.y, { steps: 6 });
  await p.waitForTimeout(30);
}
await p.screenshot({ path: '/downloads/drag-in-progress.png' });
await p.mouse.up();
await p.waitForTimeout(650);
const marks = await p.evaluate(() => [...document.querySelectorAll('[data-mark]')].map(n => n.getAttribute('data-mark')));
console.log('marks after drag:', JSON.stringify(marks));
await p.screenshot({ path: '/downloads/drag-after.png' });
const other = await p.evaluate(() => {
  const lvl = window.__harnessLevel;
  const done = [...document.querySelectorAll('[data-mark]')].map(n => n.getAttribute('data-mark'));
  const w = lvl.placements.find(pl => pl.cells.length >= 3 && !done.includes(pl.word));
  return { word: w.word, cells: w.cells };
});
const a = await center(other.cells[0]);
await p.mouse.click(a.x, a.y);
await p.waitForTimeout(120);
const z = await center(other.cells[other.cells.length - 1]);
await p.mouse.click(z.x, z.y);
await p.waitForTimeout(500);
const marks2 = await p.evaluate(() => [...document.querySelectorAll('[data-mark]')].map(n => n.getAttribute('data-mark')));
console.log('tap word', other.word, '| marks after tap:', JSON.stringify(marks2));
await p.screenshot({ path: '/downloads/tap-after.png' });
await b.close();
