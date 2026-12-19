// Generates level/theme posters (static SVG) and layered clips: STATIC flat-colour background,
// only the characters (stickers) move. Output: public/levels, public/art (+ video/*.mp4), src/lib/artColors.ts
// Usage: node scripts/build-level-art.mjs   (needs playwright + ffmpeg)
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';

const DIV = [
  { n: 1, a: '#007472', b: '#2AC3BB', main: '1F9ED', extra: ['1F3D6', '2B50', '2728'] },
  { n: 2, a: '#0284c7', b: '#22d3ee', main: '1F4DA', extra: ['1F4DC', '2728', '2B50'] },
  { n: 3, a: '#4f46e5', b: '#2AC3BB', main: '1F6E1', extra: ['2694', '2B50', '2728'] },
  { n: 4, a: '#9333ea', b: '#818cf8', main: '1F52D', extra: ['1F30C', '2B50', '1FA90'] },
  { n: 5, a: '#d97706', b: '#fcd34d', main: '1F989', extra: ['1F4DA', '2728', '2B50'] },
  { n: 6, a: '#e11d48', b: '#EE8361', main: '1F3DB', extra: ['1F947', '2728', '2B50'] },
  { n: 7, a: '#0d9488', b: '#34d399', main: '2694', extra: ['1F6E1', '1F525', '2B50'] },
  { n: 8, a: '#059669', b: '#2AC3BB', main: '1F9E0', extra: ['2728', '1F4DC', '2B50'] },
  { n: 9, a: '#c026d3', b: '#22d3ee', main: '1FA90', extra: ['2604', '1F30C', '2B50'] },
  { n: 10, a: '#007472', b: '#EE8361', main: '1F3C6', extra: ['1F31F', '2728', '2B50'] },
].map((d) => ({ ...d, key: `level-${d.n}`, dir: 'public/levels', file: `poster-${d.n}.svg`, vdir: 'public/levels/video', vfile: `level-${d.n}.mp4` }));
const THEMES = [
  { name: 'arcade', a: '#007472', b: '#EE8361', main: '1F3AE', extra: ['1F3B2', '1F9E9', '2B50'] },
  { name: 'rewards', a: '#d97706', b: '#EE8361', main: '1FA99', extra: ['1F3C6', '1F4B0', '2728'], bg: '#0a2c2c' },
  { name: 'create', a: '#0284c7', b: '#2AC3BB', main: '1F4DD', extra: ['270F', '1F9E0', '2728'] },
  { name: 'welcome', a: '#9333ea', b: '#2AC3BB', main: '1F389', extra: ['1F31F', '1F4DA', '2728'], bg: '#0f172a' },
].map((d) => ({ ...d, key: d.name, dir: 'public/art', file: `${d.name}.svg`, vdir: 'public/art/video', vfile: `${d.name}.mp4` }));

const mix = (h1, h2, t, dark = 0) => {
  const p = (h) => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16));
  const [r1, g1, b1] = p(h1), [r2, g2, b2] = p(h2);
  const c = [r1 + (r2 - r1) * t, g1 + (g2 - g1) * t, b1 + (b2 - b1) * t].map((v) => Math.round(v * (1 - dark)));
  return '#' + c.map((v) => v.toString(16).padStart(2, '0')).join('');
};

const W = 800, H = 1000;
const inner = (code, id) => {
  const t = fs.readFileSync(`public/whiteboard/stickers/${code}.svg`, 'utf8');
  const m = t.match(/<svg[^>]*>([\s\S]*)<\/svg>/i);
  const ns = `s${id}-${code}-`;
  return m[1].replace(/id="/g, `id="${ns}`).replace(/url\(#/g, `url(#${ns}`).replace(/href="#/g, `href="#${ns}`);
};
const place = (code, id, x, y, size, rot = 0) =>
  `<g transform="translate(${x} ${y}) rotate(${rot}) scale(${size / 72}) translate(-36 -36)">${inner(code, id)}</g>`;

const all = [...DIV, ...THEMES];
const colors = {};
const chars = (d) => [
  { code: d.main, x: 400, y: 420, size: 380, rot: -4, amp: 14, ph: 0 },
  { code: d.extra[0], x: 150, y: 210, size: 120, rot: -14, amp: 18, ph: 1.6 },
  { code: d.extra[1], x: 660, y: 250, size: 100, rot: 12, amp: 16, ph: 3.2 },
  { code: d.extra[2], x: 640, y: 700, size: 96, rot: 8, amp: 14, ph: 4.4 },
  { code: '2728', x: 140, y: 690, size: 90, rot: -10, amp: 12, ph: 5.3 },
];
const bgSvg = (d, bg) => {
  const dots = Array.from({ length: 22 }, (_, i) => {
    const x = (i * 197 + 53) % W, y = (i * 311 + 91) % H;
    return `<circle cx="${x}" cy="${y}" r="${2 + (i % 3)}" fill="#fff" opacity="${0.1 + (i % 4) * 0.04}"/>`;
  }).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">
<rect width="${W}" height="${H}" fill="${bg}"/>
${dots}
<circle cx="400" cy="420" r="292" fill="#fff" opacity="0.08"/>
<circle cx="400" cy="420" r="232" fill="#FCF6EE" opacity="0.95"/>
<circle cx="400" cy="420" r="258" fill="none" stroke="#fff" stroke-opacity="0.45" stroke-width="4" stroke-dasharray="14 18" stroke-linecap="round"/>
</svg>`;
};

const { chromium } = await import(fs.existsSync('/tmp/node_modules/playwright/index.mjs') ? '/tmp/node_modules/playwright/index.mjs' : 'playwright');
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: 480, height: 600 } });
const SC = 0.6;
const render = async (svgInner, w, h, out, transparent) => {
  const html = `<html><body style="margin:0;background:transparent"><svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w / SC} ${h / SC}">${svgInner}</svg></body></html>`;
  await page.setViewportSize({ width: Math.ceil(w), height: Math.ceil(h) });
  await page.setContent(html);
  await page.screenshot({ path: out, omitBackground: transparent, clip: { x: 0, y: 0, width: Math.ceil(w), height: Math.ceil(h) } });
};
fs.mkdirSync('/tmp/layers', { recursive: true });

for (const d of all) {
  const bg = d.bg || mix(d.a, d.b, 0.45, 0.3);
  colors[d.key] = bg;
  fs.mkdirSync(d.dir, { recursive: true });
  fs.mkdirSync(d.vdir, { recursive: true });
  const cs = chars(d);
  const id = d.key.replace(/\W/g, '');
  const full = bgSvg(d, bg).replace('</svg>', cs.map((c, i) => place(c.code, `${id}${i}`, c.x, c.y, c.size, c.rot)).join('') + '</svg>');
  fs.writeFileSync(path.join(d.dir, d.file), full);
  // layers at 480x600
  const bgInner = bgSvg(d, bg).replace(/^<svg[^>]*>/, '').replace('</svg>', '');
  await render(bgInner, 480, 600, `/tmp/layers/${d.key}-bg.png`, false);
  const args = ['-y', '-loglevel', 'error', '-loop', '1', '-t', '6', '-framerate', '24', '-i', `/tmp/layers/${d.key}-bg.png`];
  let filter = '';
  let last = '0:v';
  for (let i = 0; i < cs.length; i++) {
    const c = cs[i];
    const pad = Math.round(c.size * 1.45); // canvas in svg units
    await render(place(c.code, `${id}${i}`, pad / 2, pad / 2, c.size, c.rot), pad * SC, pad * SC, `/tmp/layers/${d.key}-c${i}.png`, true);
    args.push('-loop', '1', '-t', '6', '-framerate', '24', '-i', `/tmp/layers/${d.key}-c${i}.png`);
    const cx = (c.x - pad / 2) * SC, cy = (c.y - pad / 2) * SC;
    const A = c.amp * SC, ph = c.ph.toFixed(2);
    const out = i === cs.length - 1 ? 'vout' : `v${i + 1}`;
    filter += `[${last}][${i + 1}:v]overlay=x='${cx.toFixed(1)}+${(A * 0.4).toFixed(1)}*sin(2*PI*t/6+${ph})':y='${cy.toFixed(1)}+${A.toFixed(1)}*sin(2*PI*t/3+${ph})':format=auto[${out}];`;
    last = out;
  }
  filter += `[vout]format=yuv420p[final]`;
  args.push('-filter_complex', filter, '-map', '[final]', '-t', '6', '-r', '24', '-c:v', 'libx264', '-crf', '30', '-preset', 'slow', '-movflags', '+faststart', '-an', path.join(d.vdir, d.vfile));
  execFileSync('ffmpeg', args);
}
await browser.close();
fs.writeFileSync('src/lib/artColors.ts', `// Generated by scripts/build-level-art.mjs: the flat background colour of each poster/clip.\nexport const ART_BG: Record<string, string> = ${JSON.stringify(colors, null, 2)};\n`);
console.log('ok', Object.keys(colors).length);
