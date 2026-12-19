import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import puppeteer from 'puppeteer';

const ROOT = path.resolve(process.argv[2] ?? '.');
const OUT = path.resolve(process.argv[3] ?? '/tmp/chest_frames');
const FRAMES = Number(process.argv[4] ?? 16);
fs.mkdirSync(OUT, { recursive: true });

const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.glb': 'model/gltf-binary', '.png': 'image/png', '.json': 'application/json' };
const server = http.createServer((req, res) => {
  const url = decodeURIComponent((req.url ?? '/').split('?')[0]);
  const file = path.join(ROOT, url);
  if (!file.startsWith(ROOT) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { res.statusCode = 404; res.end('no'); return; }
  res.setHeader('Content-Type', types[path.extname(file)] ?? 'application/octet-stream');
  fs.createReadStream(file).pipe(res);
});
await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
const port = server.address().port;

const browser = await puppeteer.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox', '--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'] });
for (const rig of ['light', 'dark']) {
  // A fresh page per rig: reloading the old one left the previous lights in the
  // scene, so the two themes came out identical.
  const page = await browser.newPage();
  await page.setViewport({ width: 960, height: 960, deviceScaleFactor: 1 });
  page.on('pageerror', (e) => console.log('pageerror:', e.message));
  await page.goto(`http://127.0.0.1:${port}/tool/chest_viewer.html`, { waitUntil: 'load' });
  await page.waitForFunction(() => typeof window.load === 'function');
  const info = await page.evaluate((r) => window.load(r), rig);
  console.log(rig, 'clip', info.duration, 'size', info.size.map((n) => n.toFixed(2)).join('x'));
  const save = async (name, t) => {
    await page.evaluate((time) => window.renderAt(time), t);
    const dataUrl = await page.evaluate(() => window.shot());
    fs.writeFileSync(path.join(OUT, `${name}.png`), Buffer.from(dataUrl.split(',')[1], 'base64'));
  };
  await page.evaluate(() => window.setFittingsDark(false));
  await save(`chest-${rig}-closed`, 0);
  await page.evaluate(() => window.setFittingsDark(true));
  const duration = info.duration || 1;
  for (let i = 1; i <= FRAMES; i += 1) await save(`chest-${rig}-open-${String(i).padStart(2, '0')}`, (duration * i) / FRAMES);
  await page.close();
}
await browser.close();
server.close();
console.log('frames in', OUT);
