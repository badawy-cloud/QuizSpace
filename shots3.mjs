import { chromium } from 'playwright';
const b = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox'] });
const ctx = await b.newContext({ viewport: { width: 900, height: 1000 }, deviceScaleFactor: 2, locale: 'ar-EG' });
const p = await ctx.newPage();
p.on('pageerror', e => console.log('PAGE EXCEPTION:', e.message));
await p.goto('http://127.0.0.1:5199/harness.html?game=hub', { waitUntil: 'networkidle' });
await p.waitForSelector('.hub-enter');
await p.evaluate(() => document.fonts.ready);
for (const t of [120, 260]) {
  const op = await p.evaluate((tt) => {
    const list = [...document.getAnimations()].filter(a => a.animationName === 'hub-rise');
    list.forEach(a => { a.pause(); a.currentTime = tt; });
    return { cards: document.querySelectorAll('.hub-enter').length, animations: list.length, opacities: [...document.querySelectorAll('.hub-enter')].map(n => getComputedStyle(n).opacity) };
  }, t);
  console.log('t=' + t, JSON.stringify(op));
  await p.waitForTimeout(120);
  await p.screenshot({ path: `/downloads/hub-mid-${t}.png` });
}
await p.evaluate(() => [...document.getAnimations()].filter(a => a.animationName === 'hub-rise').forEach(a => a.play()));
await p.waitForTimeout(900);
await p.screenshot({ path: '/downloads/hub-settled.png' });
console.log('settled');
await b.close();
