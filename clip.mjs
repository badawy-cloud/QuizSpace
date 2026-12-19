import { chromium } from 'playwright';
const b = await chromium.launch({ channel: 'chrome', args: ['--no-sandbox','--disable-dev-shm-usage'] });
const page = await b.newPage({ viewport: { width: 1100, height: 1000 }, deviceScaleFactor: 2 });
const errs = []; page.on('pageerror', e => errs.push(String(e)));
await page.goto('http://localhost:5199/wb-harness.html', { waitUntil: 'domcontentloaded' });
await page.waitForSelector('svg[role="img"]');
await page.evaluate(() => document.fonts.ready);
await page.getByRole('button', { name: 'تشغيل', exact: true }).click();
await page.waitForTimeout(9000);
const svg = page.locator('svg[role="img"]');
await svg.screenshot({ path: '/downloads/wb-clip-board.png' });
// pan the board up hard: content must stay clipped to the board rect
const box = await svg.boundingBox();
await page.mouse.move(box.x + box.width/2, box.y + box.height/2);
await page.mouse.down();
await page.mouse.move(box.x + box.width/2, box.y + box.height/2 - 260, { steps: 15 });
await page.mouse.up();
await page.waitForTimeout(500);
const info = await page.evaluate(() => {
  const svg = document.querySelector('svg[role=img]');
  const vp = svg.querySelector('[data-testid=board-viewport]');
  return { transform: vp.getAttribute('transform'), clipped: !!svg.querySelector('[data-testid=board-bounds]')?.getAttribute('clip-path'), texts: [...svg.querySelectorAll('text')].map(t => (t.textContent||'').slice(0,30)) };
});
console.log(JSON.stringify({ info, errs: errs.slice(0,3) }));
await page.screenshot({ path: '/downloads/wb-clip-pan.png', clip: { x: 0, y: 0, width: 1100, height: 520 } });
await b.close();
