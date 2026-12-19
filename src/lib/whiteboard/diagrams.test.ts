import { describe, expect, it } from 'vitest';
import { GLYPHS, INK_FILL, diagramGlyph, glyphBounds, glyphsInText, inkScale, primPath, primTip, resolveDiagramGlyph } from './diagrams';

describe('drawn board diagrams', () => {
  it('picks a diagram from the model keyword, then from the catalog name', () => {
    expect(resolveDiagramGlyph('mobile-phone', 'phone')).toBe('phone');
    expect(resolveDiagramGlyph('electric-plug', 'plug')).toBe('plug');
    expect(resolveDiagramGlyph('battery', undefined)).toBe('battery');
    expect(resolveDiagramGlyph('light-bulb', 'idea')).toBe('bulb');
    expect(resolveDiagramGlyph('resistor', 'ohm')).toBe('resistor');
  });

  it('draws Arabic keywords, so an Arabic lesson does not fall through to a placeholder', () => {
    expect(['leaf', 'tree', 'sun']).toContain(resolveDiagramGlyph(undefined, 'البناء الضوئي'));
    expect(resolveDiagramGlyph('نبته', undefined)).toBe('leaf');
    expect(resolveDiagramGlyph(undefined, 'دورة الماء')).toBe('drop');
    expect(resolveDiagramGlyph(undefined, 'الدورة الدموية في جسم الإنسان')).toBe('heart');
    expect(['drop', 'cloud']).toContain(resolveDiagramGlyph(undefined, 'التبخر والتكثف'));
    expect(resolveDiagramGlyph(undefined, 'جمع الكسور المتشابهة')).toBe('ruler');
  });

  it('does not fall back to the same lamp for every unmatched illustration', () => {
    const a = resolveDiagramGlyph('something-not-in-the-catalog', undefined, undefined, 'n1');
    const b = resolveDiagramGlyph('another-unknown-thing', undefined, undefined, 'n2');
    expect(a).not.toBe('bulb');
    expect(b).not.toBe('bulb');
    expect(diagramGlyph(a).parts.length).toBeGreaterThan(0);
    // the mark is stable for one node, so a lesson does not reshuffle between reads
    expect(resolveDiagramGlyph('something-not-in-the-catalog', undefined, undefined, 'n1')).toBe(a);
  });

  it('keeps the bulb for an actual lamp or idea', () => {
    expect(resolveDiagramGlyph('light-bulb', 'idea')).toBe('bulb');
    expect(resolveDiagramGlyph(undefined, 'فكرة')).toBe('bulb');
  });

  it('draws every diagram from primitives only (no picture files)', () => {
    for (const name of ['phone', 'plug', 'bulb', 'battery', 'magnet', 'book', 'clock', 'drop', 'sun', 'cloud', 'tree', 'flask', 'ruler', 'laptop', 'person', 'house', 'car', 'gear', 'check', 'cross', 'question', 'wave', 'star', 'graph', 'scale', 'leaf', 'heart']) {
      const glyph = diagramGlyph(name);
      expect(glyph.parts.length).toBeGreaterThan(0);
      for (const part of glyph.parts) {
        expect(primPath(part)).toMatch(/^M /);
        const tip = primTip(part, 0.5);
        expect(Number.isFinite(tip.x)).toBe(true);
        expect(Number.isFinite(tip.y)).toBe(true);
      }
    }
  });

  it('draws an unmatched illustration from the lesson subject instead of a fixed mark', () => {
    const family = glyphsInText('البناء الضوئي: النبتة تصنع طعامها باستخدام ضوء الشمس والماء');
    expect(family.length).toBeGreaterThan(0);
    const a = resolveDiagramGlyph('1F4A1', undefined, undefined, 'n6', family);
    expect(family).toContain(a);
    expect(a).not.toBe('bulb');
  });
});

describe('the cloud drawing', () => {
  it('is one closed outline with a bumpy top and a flat base', () => {
    const g = diagramGlyph('cloud');
    expect(g.parts).toHaveLength(1);
    const part = g.parts[0] as { k: string; pts: [number, number][]; close?: boolean };
    expect(part.k).toBe('poly');
    expect(part.close).toBe(true);
    const xs = part.pts.map(p => p[0]);
    const ys = part.pts.map(p => p[1]);
    expect(Math.min(...xs)).toBeLessThan(12);
    expect(Math.max(...xs)).toBeGreaterThan(88);
    expect(Math.max(...ys)).toBe(72);
    expect(Math.min(...ys)).toBeLessThan(30);
    const n = part.pts.length;
    expect(part.pts[n - 1]).toEqual([8, 72]);
    expect(part.pts[n - 2]).toEqual([92, 72]);
    // a dip between two bumps: the outline goes back down somewhere in the middle of the top
    const top = part.pts.slice(0, n - 2).map(p => p[1]);
    const lowest = Math.max(...top);
    const dip = top.some((y, i) => i > 2 && i < top.length - 3 && y > top[i - 1] && y > top[i + 1] && y < lowest - 4);
    expect(dip).toBe(true);
  });
});

describe('every drawing reads the same size', () => {
  const box = 240;

  it('sizes the ink of every glyph, not its box, to the same share of the space', () => {
    const keys = Object.keys(GLYPHS);
    expect(keys.length).toBeGreaterThan(10);
    for (const key of keys) {
      const glyph = GLYPHS[key];
      const ink = glyphBounds(glyph);
      const inkW = Math.max(1, ink.x1 - ink.x0);
      const inkH = Math.max(1, ink.y1 - ink.y0);
      const scale = inkScale(ink, box, box);
      const drawn = Math.max(inkW, inkH) * scale;
      // the longer side of the ink lands on INK_FILL of the box, whatever the glyph's own box use
      expect(drawn).toBeCloseTo(box * INK_FILL, 5);
      // and nothing spills outside the space it was given
      expect(inkW * scale).toBeLessThanOrEqual(box * INK_FILL + 1e-6);
      expect(inkH * scale).toBeLessThanOrEqual(box * INK_FILL + 1e-6);
    }
  });

  it('scales a glyph that draws small in its box up more than one that fills its box', () => {
    const small = inkScale({ x0: 25, y0: 25, x1: 75, y1: 75 }, box, box);
    const full = inkScale({ x0: 0, y0: 0, x1: 100, y1: 100 }, box, box);
    expect(small).toBeGreaterThan(full);
    expect(small / full).toBeCloseTo(2, 5);
  });

  it('keeps a wide drawing inside a tall box without stretching it', () => {
    const scale = inkScale({ x0: 0, y0: 0, x1: 100, y1: 40 }, 300, 120);
    expect(100 * scale).toBeCloseTo(300 * INK_FILL, 5);
    expect(40 * scale).toBeLessThanOrEqual(120 * INK_FILL);
  });

  it('draws a drop round at the top and pointed at the bottom', () => {
    const drop = diagramGlyph('drop')!;
    const pts = (drop.parts[0] as { pts: [number, number][] }).pts.map(([x, y]) => ({ x, y }));
    const ys = pts.map(p => p.y);
    const top = Math.min(...ys);
    const bottom = Math.max(...ys);
    // The bottom is one point; the top is a dome, so several points share the top and they span width.
    expect(pts.filter(p => p.y === bottom)).toHaveLength(1);
    const topRow = pts.filter(p => p.y <= top + 1);
    expect(topRow.length).toBeGreaterThanOrEqual(2);
    const span = Math.max(...topRow.map(p => p.x)) - Math.min(...topRow.map(p => p.x));
    expect(span).toBeGreaterThanOrEqual(6);
  });
});
