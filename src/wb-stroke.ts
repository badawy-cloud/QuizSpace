import { rasterizeLine, lineToInk, type Pt } from './lib/whiteboard/strokePath';

const params = new URLSearchParams(location.search);
const SHOW_GHOST = params.get('ghost') === '1';
const FACE = params.get('face') === 'ruqaa'
  ? { family: 'ArefRuqaaBoard', url: '/fonts/ArefRuqaa-Bold.ttf', size: 92 }
  : { family: 'HarmattanBoard', url: '/fonts/Harmattan-Regular.ttf', size: 96 };
const FONT_FAMILY = FACE.family;
const FONT_URL = FACE.url;
const FONT_SIZE = FACE.size;
const TEXT = 'النبتة تصنع طعامها';

type Seg = { a: Pt; b: Pt; w: number; start: number };

async function boot() {
  const face = new FontFace(FONT_FAMILY, `url(${FONT_URL})`);
  await face.load();
  document.fonts.add(face);

  const raster = rasterizeLine(TEXT, FONT_FAMILY, FONT_SIZE, 2);
  if (!raster) throw new Error('raster failed');
  const ink = lineToInk(raster, FONT_SIZE);

  // The ghost is the same raster the strokes came from, so the overlay cannot drift.
  const ghostCanvas = document.createElement('canvas');
  ghostCanvas.width = raster.w; ghostCanvas.height = raster.h;
  const gctx = ghostCanvas.getContext('2d')!;
  const img = gctx.createImageData(raster.w, raster.h);
  for (let i = 0; i < raster.mask.length; i++) {
    const v = raster.mask[i] ? 40 : 255;
    img.data[i*4] = v; img.data[i*4+1] = v; img.data[i*4+2] = v; img.data[i*4+3] = 255;
  }
  gctx.putImageData(img, 0, 0);
  const ghostUrl = ghostCanvas.toDataURL('image/png');

  const pad = 24;
  const W = Math.ceil(raster.w / raster.scale) + pad * 2;
  const H = Math.ceil(raster.h / raster.scale) + pad * 2;
  const board = document.getElementById('board')!;
  board.innerHTML = `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">
    <g transform="translate(${pad} ${pad})">
      ${SHOW_GHOST ? `<image href="${ghostUrl}" x="0" y="0" width="${raster.w / raster.scale}" height="${raster.h / raster.scale}" opacity="0.12"/>` : ''}
      <g id="pen"></g>
      <circle id="tip" r="4.5" fill="#0b1220" opacity="0"/>
    </g></svg>`;

  const pen = board.querySelector('#pen') as SVGGElement;
  const tip = board.querySelector('#tip') as SVGCircleElement;

  // Build segments with a width profile: the pen is thinner where it moves fast and thicker
  // where it slows, with a little pressure wobble so it does not read as a uniform ribbon.
  const segs: Seg[] = [];
  let cursor = 0;
  let strokeIndex = 0;
  for (const stroke of ink.strokes) {
    const pts = stroke.points;
    let travelled = 0;
    for (let i = 1; i < pts.length; i++) {
      const [ax, ay] = pts[i - 1];
      const [bx, by] = pts[i];
      const d = Math.hypot(bx - ax, by - ay);
      const steps = Math.max(1, Math.round(d / 3));
      for (let s = 0; s < steps; s++) {
        const t0 = s / steps, t1 = (s + 1) / steps;
        const a: Pt = [ax + (bx - ax) * t0, ay + (by - ay) * t0];
        const b: Pt = [ax + (bx - ax) * t1, ay + (by - ay) * t1];
        const speed = d / 3;
        const slow = 1 / (1 + speed * 0.45);
        const wobble = Math.sin((travelled + s * 3) * 0.09) * 0.4;
        // Ease in and out at the ends of a stroke: a pen lands light and lifts light.
        const fromStart = travelled;
        const fromEnd = stroke.len - travelled;
        const ease = Math.min(1, 0.28 + Math.min(fromStart, fromEnd) / 13);
        const w = (2.3 + slow * 6.2 + wobble) * ease;
        segs.push({ a, b, w, start: cursor });
        cursor += Math.hypot(b[0] - a[0], b[1] - a[1]);
        travelled += Math.hypot(b[0] - a[0], b[1] - a[1]);
      }
    }
    cursor += 14; // pen lift between strokes
    strokeIndex++;
  }
  for (const dot of ink.dots) {
    segs.push({ a: [dot.x, dot.y], b: [dot.x + 0.4, dot.y], w: dot.r * 1.7, start: cursor });
    cursor += 26;
  }

  const total = cursor;
  const els: SVGLineElement[] = segs.map(s => {
    const l = document.createElementNS('http://www.w3.org/2000/svg', 'line');
    l.setAttribute('x1', String(s.a[0])); l.setAttribute('y1', String(s.a[1]));
    l.setAttribute('x2', String(s.b[0])); l.setAttribute('y2', String(s.b[1]));
    l.setAttribute('stroke', '#16202c');
    l.setAttribute('stroke-width', String(s.w.toFixed(2)));
    l.setAttribute('stroke-linecap', 'round');
    l.setAttribute('opacity', '0');
    pen.appendChild(l);
    return l;
  });

  let penPos = 0;
  const speed = 520; // board units per second
  let last = performance.now();
  const frame = (now: number) => {
    const dt = Math.min(0.05, (now - last) / 1000);
    last = now;
    penPos = Math.min(total, penPos + speed * dt);
    let lastVisible: SVGLineElement | null = null;
    for (let i = 0; i < segs.length; i++) {
      if (segs[i].start <= penPos) { els[i].setAttribute('opacity', '1'); lastVisible = els[i]; }
    }
    if (lastVisible) {
      // The nib leads the ink by a few units, the way a real pen tip sits ahead of the line it lays.
      const x1 = Number(lastVisible.getAttribute('x1')), y1 = Number(lastVisible.getAttribute('y1'));
      const x2 = Number(lastVisible.getAttribute('x2')), y2 = Number(lastVisible.getAttribute('y2'));
      const dx = x2 - x1, dy = y2 - y1;
      const n = Math.hypot(dx, dy) || 1;
      tip.setAttribute('opacity', '1');
      tip.setAttribute('cx', String(x2 + (dx / n) * 4));
      tip.setAttribute('cy', String(y2 + (dy / n) * 4));
    }
    if (penPos < total) requestAnimationFrame(frame);
    else tip.setAttribute('opacity', '0');
  };
  requestAnimationFrame(frame);

  (window as unknown as Record<string, unknown>).__ink = { strokes: ink.strokes.length, closed: ink.strokes.filter(s => s.closed).length, dots: ink.dots.length, total: Math.round(total), segs: segs.length };
}

boot().catch(err => { document.body.innerHTML = `<pre style="color:#f88">${String(err)}</pre>`; });
