/**
 * Draw with code: turn a line of shaped text into pen strokes.
 *
 * The font is used only as a shape source. We rasterise the line with the browser's own shaper (so
 * joining forms, ligatures and kerning are exactly what the student sees), thin the raster to a
 * one-pixel skeleton, and walk that skeleton into ordered polylines. Each polyline is then drawn as
 * a stroked SVG path with a moving pen, which is what makes width modulation, pen lift and a real
 * stroke order possible: a clip on a filled glyph can only ever reveal a font, not draw it.
 */

export type Pt = [number, number];

export type StrokeStroke = {
  /** Polyline in board units, ordered the way the pen should travel. */
  points: Pt[];
  /** Total length in board units. */
  len: number;
  /** A closed bowl (ط, ة): the pen comes back to where it started, so draw it as one loop. */
  closed: boolean;
};

export type LineInk = {
  /** Body strokes, right to left, in the order the pen should draw them. */
  strokes: StrokeStroke[];
  /** i'jam and other small isolated marks: a tap of the pen, not a stroke. */
  dots: { x: number; y: number; r: number }[];
  /** Pixel size of the raster this came from, for debugging. */
  raster: { w: number; h: number; scale: number };
};

/** Zhang-Suen thinning: reduce a filled raster to a one-pixel skeleton. */
export function thin(mask: Uint8Array, w: number, h: number, maxIterations = 200): Uint8Array {
  const out = Uint8Array.from(mask);
  const at = (x: number, y: number) => (x < 0 || y < 0 || x >= w || y >= h ? 0 : out[y * w + x]);
  let changed = true;
  let guard = 0;
  while (changed && guard++ < maxIterations) {
    changed = false;
    for (const step of [0, 1]) {
      const kill: number[] = [];
      for (let y = 1; y < h - 1; y++) {
        for (let x = 1; x < w - 1; x++) {
          const i = y * w + x;
          if (!out[i]) continue;
          const p2 = at(x, y - 1), p3 = at(x + 1, y - 1), p4 = at(x + 1, y), p5 = at(x + 1, y + 1);
          const p6 = at(x, y + 1), p7 = at(x - 1, y + 1), p8 = at(x - 1, y), p9 = at(x - 1, y - 1);
          const b = p2 + p3 + p4 + p5 + p6 + p7 + p8 + p9;
          if (b < 2 || b > 6) continue;
          const seq = [p2, p3, p4, p5, p6, p7, p8, p9, p2];
          let a = 0;
          for (let k = 0; k < 8; k++) if (seq[k] === 0 && seq[k + 1] === 1) a++;
          if (a !== 1) continue;
          const c1 = step === 0 ? p2 * p4 * p6 : p2 * p4 * p8;
          const c2 = step === 0 ? p4 * p6 * p8 : p2 * p6 * p8;
          if (c1 !== 0 || c2 !== 0) continue;
          kill.push(i);
        }
      }
      if (kill.length) {
        changed = true;
        for (const i of kill) out[i] = 0;
      }
    }
  }
  return out;
}

/** Remove short spurs left by thinning: repeatedly drop endpoints. */
export function pruneSpurs(skel: Uint8Array, w: number, h: number, rounds = 4): Uint8Array {
  let cur = Uint8Array.from(skel);
  for (let r = 0; r < rounds; r++) {
    const kill: number[] = [];
    for (let y = 1; y < h - 1; y++) {
      for (let x = 1; x < w - 1; x++) {
        const i = y * w + x;
        if (!cur[i]) continue;
        let deg = 0;
        for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
          if (!dy && !dx) continue;
          const nx = x + dx, ny = y + dy;
          if (nx >= 0 && ny >= 0 && nx < w && ny < h && cur[ny * w + nx]) deg++;
        }
        if (deg === 1) kill.push(i);
      }
    }
    if (!kill.length) break;
    for (const i of kill) cur[i] = 0;
  }
  return cur;
}

/** Walk a skeleton into polylines, starting from endpoints so each stroke has a natural beginning. */
export function trace(skel: Uint8Array, w: number, h: number, minPoints = 5): Pt[][] {
  const alive = new Uint8Array(skel);
  const deg = (x: number, y: number) => {
    let d = 0;
    for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
      if (!dy && !dx) continue;
      const nx = x + dx, ny = y + dy;
      if (nx >= 0 && ny >= 0 && nx < w && ny < h && alive[ny * w + nx]) d++;
    }
    return d;
  };
  const paths: Pt[][] = [];
  const endpoints: Pt[] = [];
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (alive[y * w + x] && deg(x, y) === 1) endpoints.push([x, y]);
  const startAt = (x: number, y: number): Pt[] => {
    const path: Pt[] = [[x, y]];
    alive[y * w + x] = 0;
    let [cx, cy] = [x, y];
    for (;;) {
      let best: Pt | null = null;
      let bestScore = -1;
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
        if (!dy && !dx) continue;
        const nx = cx + dx, ny = cy + dy;
        if (nx < 0 || ny < 0 || nx >= w || ny >= h || !alive[ny * w + nx]) continue;
        // Prefer straight continuation over a diagonal turn, so strokes do not zig-zag.
        const score = (dx === 0 || dy === 0 ? 2 : 1) + deg(nx, ny) * 0.01;
        if (score > bestScore) { bestScore = score; best = [nx, ny]; }
      }
      if (!best) break;
      [cx, cy] = best;
      alive[cy * w + cx] = 0;
      path.push([cx, cy]);
    }
    return path;
  };
  for (const [x, y] of endpoints) if (alive[y * w + x]) {
    const p = startAt(x, y);
    if (p.length >= minPoints) paths.push(p);
  }
  // Closed loops with no endpoint left behind.
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (alive[y * w + x]) {
    const p = startAt(x, y);
    if (p.length >= minPoints) paths.push(p);
  }
  return paths;
}

/** Ramer-Douglas-Peucker: keep the points that carry the shape. */
export function simplify(points: Pt[], eps = 1.2): Pt[] {
  if (points.length < 3) return points;
  const [ax, ay] = points[0];
  const [bx, by] = points[points.length - 1];
  const dx = bx - ax, dy = by - ay;
  const norm = Math.hypot(dx, dy) || 1;
  let worst = 0;
  let index = 0;
  for (let i = 1; i < points.length - 1; i++) {
    const [px, py] = points[i];
    const dist = Math.abs(dy * px - dx * py + bx * ay - by * ax) / norm;
    if (dist > worst) { worst = dist; index = i; }
  }
  if (worst <= eps) return [points[0], points[points.length - 1]];
  const left = simplify(points.slice(0, index + 1), eps);
  const right = simplify(points.slice(index), eps);
  return [...left.slice(0, -1), ...right];
}

export function length(points: Pt[]): number {
  let total = 0;
  for (let i = 1; i < points.length; i++) total += Math.hypot(points[i][0] - points[i - 1][0], points[i][1] - points[i - 1][1]);
  return total;
}

export function toPathD(points: Pt[]): string {
  if (points.length < 2) return '';
  const [x0, y0] = points[0];
  let d = `M${x0.toFixed(1)} ${y0.toFixed(1)}`;
  for (let i = 1; i < points.length; i++) d += `L${points[i][0].toFixed(1)} ${points[i][1].toFixed(1)}`;
  return d;
}

/** Split a raster into small isolated blobs (dots) and the rest (the body we skeletonise). */
export function splitDots(mask: Uint8Array, w: number, h: number, dotMax: number): { body: Uint8Array; dots: { x: number; y: number; r: number }[] } {
  const seen = new Uint8Array(mask.length);
  const body = Uint8Array.from(mask);
  const dots: { x: number; y: number; r: number }[] = [];
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const start = y * w + x;
    if (!mask[start] || seen[start]) continue;
    const stack: Pt[] = [[x, y]];
    seen[start] = 1;
    const cells: Pt[] = [];
    let minX = x, maxX = x, minY = y, maxY = y;
    while (stack.length) {
      const [cx, cy] = stack.pop()!;
      cells.push([cx, cy]);
      if (cx < minX) minX = cx; if (cx > maxX) maxX = cx;
      if (cy < minY) minY = cy; if (cy > maxY) maxY = cy;
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
        const nx = cx + dx, ny = cy + dy;
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        const ni = ny * w + nx;
        if (mask[ni] && !seen[ni]) { seen[ni] = 1; stack.push([nx, ny]); }
      }
    }
    const bw = maxX - minX + 1;
    const bh = maxY - minY + 1;
    if (Math.max(bw, bh) <= dotMax) {
      // Two dots of a letter like ت touch after antialiasing, so one blob can hold two marks.
      const along = bw >= bh ? 'x' : 'y';
      const span = Math.max(bw, bh);
      const thick = Math.min(bw, bh);
      const count = Math.max(1, Math.round(span / Math.max(1, thick)));
      const r = thick / 2;
      if (count > 1) {
        for (let k = 0; k < count; k++) {
          const t = (k + 0.5) / count;
          dots.push(along === 'x'
            ? { x: minX + span * t, y: (minY + maxY) / 2, r }
            : { x: (minX + maxX) / 2, y: minY + span * t, r });
        }
      } else {
        let sx = 0, sy = 0;
        for (const [cx, cy] of cells) { sx += cx; sy += cy; }
        dots.push({ x: sx / cells.length, y: sy / cells.length, r });
      }
      for (const [cx, cy] of cells) body[cy * w + cx] = 0;
    }
  }
  return { body, dots };
}

export type RasterLine = { mask: Uint8Array; w: number; h: number; originX: number; originY: number; scale: number };

/** Rasterise a line with the browser's shaper. Board units in, board units out. */
export function rasterizeLine(text: string, fontFamily: string, fontSize: number, superSample = 2): RasterLine | null {
  if (typeof document === 'undefined' || !text.trim()) return null;
  const measure = document.createElement('canvas').getContext('2d');
  if (!measure) return null;
  const font = `${fontSize}px ${fontFamily}`;
  measure.font = font;
  const width = Math.ceil(measure.measureText(text).width) + 8;
  const height = Math.ceil(fontSize * 1.8);
  const canvas = document.createElement('canvas');
  canvas.width = Math.ceil(width * superSample);
  canvas.height = Math.ceil(height * superSample);
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  if (!ctx) return null;
  ctx.fillStyle = '#000';
  ctx.font = `${fontSize * superSample}px ${fontFamily}`;
  ctx.textBaseline = 'alphabetic';
  ctx.fillText(text, 4 * superSample, fontSize * 1.3 * superSample);
  const data = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
  const mask = new Uint8Array(canvas.width * canvas.height);
  for (let i = 0; i < mask.length; i++) mask[i] = data[i * 4 + 3] > 128 ? 1 : 0;
  return { mask, w: canvas.width, h: canvas.height, originX: 0, originY: 0, scale: superSample };
}


/** Distance from a point to a polyline. */
function distToPolyline(p: Pt, line: Pt[]): number {
  let best = Infinity;
  for (let i = 1; i < line.length; i++) {
    const [ax, ay] = line[i - 1];
    const [bx, by] = line[i];
    const dx = bx - ax, dy = by - ay;
    const l2 = dx * dx + dy * dy;
    let t = l2 ? ((p[0] - ax) * dx + (p[1] - ay) * dy) / l2 : 0;
    t = Math.max(0, Math.min(1, t));
    const d = Math.hypot(p[0] - (ax + t * dx), p[1] - (ay + t * dy));
    if (d < best) best = d;
  }
  return best;
}

/**
 * A wide bowl thins into two walls, which the pen would never draw twice. Drop a stroke that runs
 * alongside a longer one: it is the second wall of the same bowl.
 */
export function dropParallelDuplicates<T extends { points: Pt[]; len: number }>(strokes: T[], tolerance: number): T[] {
  const kept: T[] = [];
  for (const stroke of [...strokes].sort((a, b) => b.len - a.len)) {
    const shadowed = kept.some(other => {
      if (other.len < stroke.len * 1.15) return false;
      let sum = 0;
      for (const p of stroke.points) sum += distToPolyline(p, other.points);
      return sum / stroke.points.length < tolerance;
    });
    if (!shadowed) kept.push(stroke);
  }
  return kept;
}

/** Full pipeline: a line of text in, ordered pen strokes out. */
export function lineToInk(line: RasterLine, fontSize: number): LineInk {
  const { mask, w, h, scale } = line;
  const dotMax = Math.round(fontSize * scale * 0.35);
  const { body, dots } = splitDots(mask, w, h, dotMax);
  const skel = pruneSpurs(thin(body, w, h), w, h, 6);
  const raw = trace(skel, w, h, 6).map(p => simplify(p, 1.1 * scale));
  const deduped = dropParallelDuplicates(
    raw.map(points => ({ points })),
    fontSize * 0.22,
  ).map(s => s.points);
  const strokes: StrokeStroke[] = deduped
    .map(points => {
      const board = points.map(([x, y]) => [x / scale, y / scale] as Pt);
      const head = board[0];
      const tail = board[board.length - 1];
      const closed = board.length > 6 && Math.hypot(tail[0] - head[0], tail[1] - head[1]) < fontSize * 0.16;
      return { points: board, len: length(board), closed };
    })
    .filter(s => s.len > fontSize * 0.12)
    // Arabic runs right to left: draw the rightmost stroke first.
    .sort((a, b) => Math.max(...b.points.map(p => p[0])) - Math.max(...a.points.map(p => p[0])));
  return {
    strokes,
    dots: dots.map(d => ({ x: d.x / scale, y: d.y / scale, r: d.r / scale })).sort((a, b) => b.x - a.x),
    raster: { w, h, scale },
  };
}
