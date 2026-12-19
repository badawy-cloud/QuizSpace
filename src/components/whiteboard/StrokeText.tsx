import React, { useEffect, useMemo, useState } from 'react';
import type { WhiteboardNode } from '../../lib/whiteboard/lessonSchema';
import { lineToInk, toPathD, type StrokeStroke } from '../../lib/whiteboard/strokePath';

/**
 * Experimental: write a line as pen strokes instead of revealing a filled glyph through a clip.
 *
 * The face is used only as a shape source. Harmattan is monoline, so thinning its raster gives the
 * path a hand would actually take; the width of the drawn stroke comes from our own profile.
 *
 * Gated behind ?strokes=1 while it is being proven. The default reveal is untouched.
 */
const STROKE_FONT_FAMILY = 'HarmattanBoard';
const STROKE_FONT_URL = '/fonts/Harmattan-Regular.ttf';

type Ink = { strokes: StrokeStroke[]; dots: { x: number; y: number; r: number }[]; total: number };
const cache = new Map<string, Ink | null>();

function extract(text: string, size: number, rtl: boolean, align: string, originX: number, originY: number): Ink | null {
  if (typeof document === 'undefined' || !text.trim()) return null;
  const key = `${text}|${size}|${align}|${rtl}`;
  if (cache.has(key)) return cache.get(key)!;
  const measure = document.createElement('canvas').getContext('2d');
  if (!measure) return null;
  const font = `700 ${size}px ${STROKE_FONT_FAMILY}`;
  measure.font = font;
  measure.direction = rtl ? 'rtl' : 'ltr';
  const width = Math.ceil(measure.measureText(text).width);
  const pad = Math.ceil(size * 0.9);
  const canvas = document.createElement('canvas');
  const scale = 2;
  canvas.width = (width + pad * 2) * scale;
  canvas.height = Math.ceil(size * 2.4) * scale;
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  if (!ctx) return null;
  ctx.scale(scale, scale);
  ctx.fillStyle = '#000';
  ctx.font = font;
  ctx.direction = rtl ? 'rtl' : 'ltr';
  ctx.textBaseline = 'alphabetic';
  ctx.textAlign = align === 'center' ? 'center' : align === 'end' ? (rtl ? 'left' : 'right') : rtl ? 'right' : 'left';
  const anchorX = align === 'center' ? (width + pad * 2) / 2 : align === 'end' ? (rtl ? pad : width + pad) : rtl ? width + pad : pad;
  const baselineY = pad + size * 0.9;
  ctx.fillText(text, anchorX, baselineY);
  const data = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
  const mask = new Uint8Array(canvas.width * canvas.height);
  for (let i = 0; i < mask.length; i++) mask[i] = data[i * 4 + 3] > 128 ? 1 : 0;
  const ink = lineToInk({ mask, w: canvas.width, h: canvas.height, originX: 0, originY: 0, scale }, size);
  // Raster space to board space: undo the scale, then put the anchor on the node.
  const toBoard = (x: number, y: number): [number, number] => [originX + x - anchorX, originY + y - baselineY];
  const strokes: StrokeStroke[] = ink.strokes.map(s => ({
    ...s,
    points: s.points.map(([x, y]) => toBoard(x, y)),
  }));
  const dots = ink.dots.map(d => {
    const [x, y] = toBoard(d.x, d.y);
    return { x, y, r: d.r };
  });
  const total = strokes.reduce((a, s) => a + s.len, 0) + dots.length * 18;
  const out = { strokes, dots, total };
  cache.set(key, out);
  return out;
}

export default function StrokeText({ node, progress, rtl, color }: { node: WhiteboardNode; progress: number; rtl: boolean; color: string }) {
  const [ready, setReady] = useState(0);
  const text = node.text ?? '';
  const size = node.fontSize ?? 32;

  useEffect(() => {
    let alive = true;
    if (typeof document === 'undefined') return;
    const face = new FontFace(STROKE_FONT_FAMILY, `url(${STROKE_FONT_URL})`);
    face.load().then(f => {
      if (!alive) return;
      document.fonts.add(f);
      setReady(r => r + 1);
    }).catch(() => {});
    return () => { alive = false; };
  }, []);

  const ink = useMemo(
    () => extract(text, size, rtl, node.align ?? 'start', node.x, node.y),
    [text, size, rtl, node.align, node.x, node.y, ready],
  );
  if (!ink) return null;

  const p = Math.min(1, Math.max(0, progress));
  const reveal = p * ink.total;
  let cursor = 0;
  let penX = node.x;
  let penY = node.y;
  const parts: React.ReactNode[] = [];
  for (let i = 0; i < ink.strokes.length; i++) {
    const stroke = ink.strokes[i];
    const start = cursor;
    cursor += stroke.len;
    if (reveal <= start) continue;
    const shown = Math.min(stroke.len, reveal - start);
    const d = toPathD(stroke.points);
    if (!d) continue;
    // Width comes from the stroke itself: a long sweep is written fast and reads thinner.
    const width = Math.max(1.6, 3.4 - Math.min(1.4, stroke.len / 260));
    parts.push(
      <path
        key={`s${i}`}
        d={d}
        fill="none"
        stroke={color}
        strokeWidth={width}
        strokeLinecap="round"
        strokeLinejoin="round"
        strokeDasharray={stroke.len}
        strokeDashoffset={stroke.len - shown}
      />,
    );
    if (shown < stroke.len) {
      const at = shown / (stroke.len || 1);
      const idx = Math.min(stroke.points.length - 1, Math.max(1, Math.round(at * (stroke.points.length - 1))));
      penX = stroke.points[idx][0];
      penY = stroke.points[idx][1];
    }
  }
  for (const dot of ink.dots) {
    const start = cursor;
    cursor += 18;
    if (reveal <= start) continue;
    parts.push(<circle key={`d${start}`} cx={dot.x} cy={dot.y} r={Math.max(1.4, dot.r)} fill={color} />);
    penX = dot.x;
    penY = dot.y;
  }
  const drawing = p > 0 && p < 1;
  return (
    <g data-testid="stroke-text">
      {parts}
      {drawing && <circle cx={penX + 2} cy={penY} r={2.4} fill={color} opacity={0.9} />}
    </g>
  );
}
