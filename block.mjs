import { chromium } from 'playwright';
const b = await chromium.launch({ channel: 'chrome', args: ['--no-sandbox','--disable-dev-shm-usage'] });
const page = await b.newPage({ viewport: { width: 1100, height: 1000 }, deviceScaleFactor: 2 });
const errs = []; page.on('pageerror', e => errs.push(String(e)));
await page.goto('http://localhost:5199/wb-harness.html', { waitUntil: 'domcontentloaded' });
await page.waitForSelector('svg[role="img"]');
await page.evaluate(() => document.fonts.ready);
await page.getByRole('button', { name: 'تشغيل', exact: true }).click();
await page.waitForTimeout(14000);
const info = await page.evaluate(() => {
  const svg = document.querySelector('svg[role=img]');
  const rep = document.querySelector('#report');
  return { texts: [...svg.querySelectorAll('text')].map(t => ({ txt: (t.textContent||'').slice(0,30), x: t.getAttribute('x'), y: t.getAttribute('y') })), report: rep ? rep.textContent.slice(0, 600) : null };
});
console.log(JSON.stringify({ info, errs: errs.slice(0,2) }));
await page.locator('svg[role="img"]').screenshot({ path: '/downloads/wb-block.png' });
await b.close();
