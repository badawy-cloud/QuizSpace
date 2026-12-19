import { describe, it, expect } from 'vitest';
import { thin, trace, simplify, splitDots, length, toPathD, pruneSpurs } from './strokePath';

function maskFrom(w: number, h: number, on: (x: number, y: number) => boolean): Uint8Array {
  const m = new Uint8Array(w * h);
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) if (on(x, y)) m[y * w + x] = 1;
  return m;
}

describe('pen strokes from a raster', () => {
  it('thins a bar to a one-pixel skeleton and traces it as one stroke', () => {
    const w = 60, h = 24;
    const bar = maskFrom(w, h, (x, y) => x >= 8 && x <= 50 && y >= 10 && y <= 14);
    const skel = pruneSpurs(thin(bar, w, h), w, h, 2);
    let ink = 0;
    for (const v of skel) ink += v;
    expect(ink).toBeGreaterThan(30);
    expect(ink).toBeLessThan(60);
    const paths = trace(skel, w, h, 5);
    expect(paths.length).toBeGreaterThanOrEqual(1);
    const longest = paths.sort((a, b) => b.length - a.length)[0];
    expect(longest.length).toBeGreaterThan(30);
    // The skeleton of a horizontal bar stays on the bar's centre line.
    const ys = longest.map(p => p[1]);
    expect(Math.max(...ys) - Math.min(...ys)).toBeLessThanOrEqual(2);
  });

  it('keeps a small isolated blob out of the body and reports it as a dot', () => {
    const w = 60, h = 30;
    const m = maskFrom(w, h, (x, y) => (x >= 8 && x <= 40 && y >= 16 && y <= 20) || (x >= 50 && x <= 53 && y >= 6 && y <= 9));
    const { body, dots } = splitDots(m, w, h, 6);
    expect(dots).toHaveLength(1);
    expect(Math.round(dots[0].x)).toBeGreaterThan(48);
    let bodyInk = 0;
    for (const v of body) bodyInk += v;
    let allInk = 0;
    for (const v of m) allInk += v;
    expect(bodyInk).toBeLessThan(allInk);
  });

  it('simplifies a straight run to its endpoints without losing length', () => {
    const pts: [number, number][] = Array.from({ length: 40 }, (_, i) => [i, 0]);
    const simple = simplify(pts, 0.5);
    expect(simple.length).toBe(2);
    expect(length(simple)).toBeCloseTo(39, 5);
    expect(toPathD(simple)).toBe('M0.0 0.0L39.0 0.0');
  });

  it('does not trace a single stray pixel as a stroke', () => {
    const w = 20, h = 20;
    const m = maskFrom(w, h, (x, y) => x === 10 && y === 10);
    expect(trace(thin(m, w, h), w, h, 5)).toHaveLength(0);
  });
});
