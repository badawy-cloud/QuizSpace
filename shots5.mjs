import { chromium } from 'playwright';
const b = await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox','--use-gl=swiftshader','--enable-unsafe-swiftshader'] });
const p = await (await b.newContext({ viewport: { width: 900, height: 1000 }, deviceScaleFactor: 2, locale: 'ar-EG' })).newPage();
p.on('pageerror', e => console.log('PAGE EXCEPTION:', e.message));
p.on('console', m => { if (m.type()==='error') console.log('CONSOLE', m.text().slice(0,160)); });
await p.goto('http://127.0.0.1:5199/harness.html?game=room', { waitUntil: 'networkidle' });
await p.waitForSelector('[data-testid="chest-model"]', { timeout: 15000 }).catch(()=>console.log('no chest-model node'));
await p.waitForTimeout(2500);
const has = await p.evaluate(() => ({ model: !!document.querySelector('[data-testid="chest-model"] canvas'), svg: !!document.querySelector('svg[viewBox="0 0 160 140"]') }));
console.log('stage state:', JSON.stringify(has));
await p.screenshot({ path: '/downloads/room-closed.png' });
// tap the chest
const box = await p.locator('[data-testid="chest-model"]').boundingBox();
if (box) { await p.mouse.click(box.x + box.width/2, box.y + box.height/2); }
await p.waitForTimeout(2600);
await p.screenshot({ path: '/downloads/room-open.png' });
console.log('shots done');
await b.close();
