import { chromium } from 'playwright';
const b = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox'] });
const ctx = await b.newContext({ viewport: { width: 900, height: 1100 }, deviceScaleFactor: 2 });
const p = await ctx.newPage();
p.on('pageerror', e => console.log('PAGE EXCEPTION:', e.message));
for (const [game, name] of [['cosmic','cm-field'],['wheel','wheel-field']]) {
  await p.goto(`http://127.0.0.1:5199/harness.html?game=${game}`, { waitUntil: 'networkidle' });
  await p.evaluate(() => document.fonts.ready);
  await p.waitForTimeout(1200);
  await p.screenshot({ path: `/downloads/${name}.png` });
  console.log('shot', name);
}
await b.close();
