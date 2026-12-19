import { CANVAS_HEIGHT, CANVAS_WIDTH, LIMITS, type LessonStep, type StepLayout, type WhiteboardLesson, type WhiteboardNode } from './lessonSchema';
import { glyphCandidates, glyphObject, resolveStepGlyph, subjectFamily } from './diagrams';
import type { StepIntent } from './lessonSchema';
import {
  boardLineStep, INK_ABOVE_EM, INK_BELOW_EM, isUnbreakableRun, measureTextInk, measureTextWidth, splitSourceLines,
  textInkHeight, wrappedLines,
} from './textMetrics';
import { tableFontSize, tableGeometry } from './tableLayout';

/**
 * Layout checker for AI lessons. The model cannot measure text, so we estimate each text box,
 * repair what is repairable (shrink to fit, nudge to a free slot) and report what is not.
 */
export const SAFE = { left: 24, right: CANVAS_WIDTH - 24, top: 24, bottom: CANVAS_HEIGHT - 20 } as const;
/** Board text must stay readable on a 390px phone (the 1280px board is shown at ~0.27 scale): never smaller than this. */
const MIN_TEXT_SIZE = 30;
const GAP = 10;

export interface Box { x0: number; y0: number; x1: number; y1: number }

/** Width of board text, measured with the real font in the browser (see textMetrics). */
export function textWidth(text: string, fontSize: number, rtl = false): number {
  return measureTextWidth(text, fontSize, rtl);
}

export function textBox(node: WhiteboardNode, rtl: boolean): Box {
  const size = node.fontSize ?? 32;
  const ink = measureTextInk(node.text ?? '', size, rtl);
  const align = node.align ?? 'start';
  const left = align === 'center' ? node.x - ink.width / 2 : (align === 'start') === rtl ? node.x - ink.width : node.x;
  return { x0: left, x1: left + ink.width, y0: node.y - ink.ascent, y1: node.y + ink.descent };
}

const intersects = (a: Box, b: Box, pad = 0) => a.x0 < b.x1 + pad && b.x0 < a.x1 + pad && a.y0 < b.y1 + pad && b.y0 < a.y1 + pad;
const contains = (outer: Box, inner: Box) => inner.x0 >= outer.x0 && inner.x1 <= outer.x1 && inner.y0 >= outer.y0 && inner.y1 <= outer.y1;
const shapeBox = (n: WhiteboardNode): Box => ({ x0: n.x, y0: n.y, x1: n.x + (n.w ?? 0), y1: n.y + (n.h ?? 0) });

/** Text drawn inside a rectangle/ellipse is centred in the shape by the player. */
export function shapeTextBox(node: WhiteboardNode, rtl = false): Box | null {
  if (!node.text) return null;
  const size = node.fontSize ?? 32;
  const ink = measureTextInk(node.text, size, rtl);
  const cx = node.x + (node.w ?? 0) / 2;
  const cy = node.y + (node.h ?? 0) / 2 + size / 3;
  return { x0: cx - ink.width / 2, x1: cx + ink.width / 2, y0: cy - ink.ascent, y1: cy + ink.descent };
}

function fitInto(node: WhiteboardNode, rtl: boolean, allowShrink = true) {
  if (node.type !== 'text') return;
  let size = node.fontSize ?? 32;
  let box = textBox(node, rtl);
  while (allowShrink && (box.x0 < SAFE.left || box.x1 > SAFE.right) && size > MIN_TEXT_SIZE) {
    size -= 2;
    node.fontSize = size;
    box = textBox(node, rtl);
  }
  // Still wider than the board after shrinking: pull the anchor inward as far as it can go.
  if (box.x0 < SAFE.left) { node.x += SAFE.left - box.x0; box = textBox(node, rtl); }
  if (box.x1 > SAFE.right) { node.x -= box.x1 - SAFE.right; box = textBox(node, rtl); }
  if (box.y0 < SAFE.top) node.y += SAFE.top - box.y0;
  if (box.y1 > SAFE.bottom) node.y -= box.y1 - SAFE.bottom;
}

export interface LayoutReport {
  lesson: WhiteboardLesson;
  /** Things we repaired automatically. */
  fixes: string[];
  /** Problems that remain after repair; the lesson should not be shown as-is when this is non-empty. */
  problems: string[];
}

export function segmentHitsBox(n: WhiteboardNode, b: Box, pad = 0): boolean {
  const x2 = n.x2 ?? n.x; const y2 = n.y2 ?? n.y;
  const steps = 40;
  for (let k = 0; k <= steps; k++) {
    const x = n.x + ((x2 - n.x) * k) / steps; const y = n.y + ((y2 - n.y) * k) / steps;
    if (x >= b.x0 - pad && x <= b.x1 + pad && y >= b.y0 - pad && y <= b.y1 + pad) return true;
  }
  return false;
}


const nodeBox = (n: WhiteboardNode, rtl: boolean): Box | null => {
  if (n.type === 'text') return textBox(n, rtl);
  if (n.type === 'rectangle' || n.type === 'ellipse' || n.type === 'sticker' || n.type === 'icon') return shapeBox(n);
  return null;
};
const centre = (b: Box) => ({ x: (b.x0 + b.x1) / 2, y: (b.y0 + b.y1) / 2 });
const distBetween = (a: Box, b: Box) => {
  const dx = Math.max(0, a.x0 - b.x1, b.x0 - a.x1); const dy = Math.max(0, a.y0 - b.y1, b.y0 - a.y1);
  return Math.hypot(dx, dy);
};

/**
 * A sticker must appear together with the sentence it illustrates. The model often lists all
 * stickers last, so they pop in after the whole step has been written. Move each sticker/icon right
 * after the nearest text, keeping every other node in its original order.
 */
export function orderStickersWithText(nodes: WhiteboardNode[], rtl: boolean): WhiteboardNode[] {
  const isPic = (n: WhiteboardNode) => n.type === 'sticker' || n.type === 'icon';
  const texts = nodes.filter(n => n.type === 'text' && n.text);
  if (!texts.length || !nodes.some(isPic)) return nodes;
  const after = new Map<WhiteboardNode, WhiteboardNode[]>();
  const rest: WhiteboardNode[] = [];
  for (const n of nodes) {
    if (!isPic(n)) { rest.push(n); continue; }
    const nb = nodeBox(n, rtl)!;
    let best = texts[0]; let bestD = Infinity;
    for (const t of texts) { const d = distBetween(nb, textBox(t, rtl)); if (d < bestD) { bestD = d; best = t; } }
    after.set(best, [...(after.get(best) ?? []), n]);
  }
  const out: WhiteboardNode[] = [];
  for (const n of rest) { out.push(n); const pics = after.get(n); if (pics) out.push(...pics); }
  return out;
}

/** Put a drawing (sticker or icon) right next to the text it illustrates when the model left it far away. */
export function placeStickersNearText(nodes: WhiteboardNode[], rtl: boolean): WhiteboardNode[] {
  const texts = nodes.filter(n => n.type === 'text' && n.text);
  if (!texts.length) return nodes;
  const boxes = nodes.filter(n => n.type === 'text' || n.type === 'rectangle' || n.type === 'ellipse' || n.type === 'icon').map(n => nodeBox(n, rtl)!);
  const stickerBoxes: Box[] = [];
  return nodes.map((n, index) => {
    if (n.type !== 'sticker' && n.type !== 'icon') return n;
    const own = nodeBox(n, rtl)!;
    // A drawing illustrates the line it follows in the source, not whichever line happens to be
    // closest: the writer emits the drawing right after its line, so that line owns it.
    // A heading is not the item a drawing illustrates, even when the writer put the drawing after it.
    const isHeading = (x: WhiteboardNode) => (x.align ?? 'start') === 'center' && x.y <= 150;
    const preceding = nodes.slice(0, index).reverse().filter(x => x.type === 'text' && x.text);
    let ownLine = preceding.find(x => !isHeading(x)) ?? null;
    // The writer normally emits a drawing right after the line it illustrates, but when it lists the
    // drawings at the end of the step, the y it gave them is the only record of which line they belong to.
    // Compare the drawing's top with each line's baseline: both are in the same space, so this holds
    // whether or not the block was scaled.
    const anchorY = n.raw?.y ?? n.y;
    const bodyLines = texts.filter(x => !isHeading(x));
    const vGap = (t: WhiteboardNode) => Math.abs(t.y - anchorY);
    if (bodyLines.length) {
      const byY = bodyLines.reduce((a, b) => (vGap(b) < vGap(a) ? b : a));
      if (!ownLine || (byY !== ownLine && vGap(byY) + 80 < vGap(ownLine))) ownLine = byY;
    }
    let tb: Box | null = ownLine ? textBox(ownLine, rtl) : null;
    let bd = tb ? distBetween(own, tb) : Infinity;
    if (!tb) {
      for (const t of texts) { const b = textBox(t, rtl); const d = distBetween(own, b); if (d < bd) { bd = d; tb = b; } }
    }
    const inShape = nodes.some(x => (x.type === 'rectangle' || x.type === 'ellipse') && own.x0 >= x.x - 4 && own.x1 <= x.x + (x.w ?? 0) + 4 && own.y0 >= x.y - 4 && own.y1 <= x.y + (x.h ?? 0) + 4);
    if (!tb || bd <= 150 || inShape) { stickerBoxes.push(own); return n; }
    const w = Math.min(n.w ?? 120, 150); const h = Math.min(n.h ?? 120, 150);
    const cy = (tb.y0 + tb.y1) / 2;
    const gap = 24;
    const cands = [
      { x: tb.x1 + gap, y: cy - h / 2 }, { x: tb.x0 - gap - w, y: cy - h / 2 },
      { x: (tb.x0 + tb.x1) / 2 - w / 2, y: tb.y1 + gap }, { x: (tb.x0 + tb.x1) / 2 - w / 2, y: tb.y0 - gap - h },
    ];
    const fits = (c: { x: number; y: number }) => {
      const b: Box = { x0: c.x, y0: c.y, x1: c.x + w, y1: c.y + h };
      if (b.x0 < SAFE.left || b.x1 > SAFE.right || b.y0 < SAFE.top || b.y1 > SAFE.bottom) return false;
      return !boxes.some(o => intersects(b, o, 6)) && !stickerBoxes.some(o => intersects(b, o, 6));
    };
    for (const c of cands) {
      if (!fits(c)) continue;
      stickerBoxes.push({ x0: c.x, y0: c.y, x1: c.x + w, y1: c.y + h });
      return { ...n, x: Math.round(c.x), y: Math.round(c.y), w, h };
    }
    // Crowded board: scan for the free slot nearest the sentence instead of leaving the drawing adrift.
    const scored: { x: number; y: number; d: number }[] = [];
    for (let gy = SAFE.top; gy + h <= SAFE.bottom; gy += 40) {
      for (let gx = SAFE.left; gx + w <= SAFE.right; gx += 40) {
        scored.push({ x: gx, y: gy, d: Math.hypot(gx + w / 2 - (tb.x0 + tb.x1) / 2, gy + h / 2 - (tb.y0 + tb.y1) / 2) });
      }
    }
    scored.sort((a, b) => a.d - b.d);
    for (const c of scored) {
      if (!fits(c)) continue;
      stickerBoxes.push({ x0: c.x, y0: c.y, x1: c.x + w, y1: c.y + h });
      return { ...n, x: Math.round(c.x), y: Math.round(c.y), w, h };
    }
    stickerBoxes.push(own);
    return n;
  });
}

/**
 * A drawing must not sit on top of a sentence. When an illustration lands on text (the model often
 * parks it "somewhere in the middle"), move it to the nearest free slot above, below or beside that
 * text instead of leaving a picture covering the words.
 */
export function nudgeIllustrationsOffText(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const isIllustration = (n: WhiteboardNode) => n.type === 'sticker' || n.type === 'icon';
  const texts = nodes.filter(n => n.type === 'text' && n.text);
  if (!texts.length || !nodes.some(isIllustration)) return nodes;
  const textBoxes = texts.map(t => textBox(t, rtl));
  const taken: Box[] = nodes.filter(n => n.type === 'rectangle' || n.type === 'ellipse').map(shapeBox);
  const placed: Box[] = [];
  return nodes.map((n, i) => {
    if (!isIllustration(n)) return n;
    const own = shapeBox(n);
    const w = own.x1 - own.x0; const h = own.y1 - own.y0;
    const hit = textBoxes.find(tb => intersects(own, tb, 6));
    if (!hit) { placed.push(own); return n; }
    const gap = 18;
    const cx = (hit.x0 + hit.x1) / 2; const cy = (hit.y0 + hit.y1) / 2;
    const cands: { x: number; y: number }[] = [
      { x: own.x0, y: hit.y0 - gap - h },
      { x: own.x0, y: hit.y1 + gap },
      { x: hit.x0 - gap - w, y: own.y0 },
      { x: hit.x1 + gap, y: own.y0 },
    ];
    // Crowded board: scan for the free slot nearest the sentence instead of leaving the drawing on top of it.
    for (let gy = SAFE.top; gy + h <= SAFE.bottom; gy += 40) {
      for (let gx = SAFE.left; gx + w <= SAFE.right; gx += 40) cands.push({ x: gx, y: gy });
    }
    const scored = cands
      .map(c => ({ c, d: Math.hypot(c.x + w / 2 - cx, c.y + h / 2 - cy) }))
      .sort((a, b) => a.d - b.d)
      .map(s => s.c);
    for (const c of scored) {
      const b: Box = { x0: c.x, y0: c.y, x1: c.x + w, y1: c.y + h };
      if (b.x0 < SAFE.left || b.x1 > SAFE.right || b.y0 < SAFE.top || b.y1 > SAFE.bottom) continue;
      if (textBoxes.some(tb => intersects(b, tb, 6))) continue;
      if (taken.some(o => intersects(b, o, 6)) || placed.some(o => intersects(b, o, 6))) continue;
      fixes.push(`${where}, illustration ${i + 1}: moved off the text so it does not cover the words.`);
      placed.push(b);
      return { ...n, x: Math.round(c.x), y: Math.round(c.y) };
    }
    placed.push(own);
    return n;
  });
}

const EDGE_GAP = 10;
const SNAP_RANGE = 170;
function edgePoint(b: Box, from: { x: number; y: number }) {
  const c = centre(b); let dx = from.x - c.x; let dy = from.y - c.y;
  if (dx === 0 && dy === 0) dx = 1;
  const hw = (b.x1 - b.x0) / 2 + EDGE_GAP; const hh = (b.y1 - b.y0) / 2 + EDGE_GAP;
  const k = Math.min(hw / Math.abs(dx || 1e-9), hh / Math.abs(dy || 1e-9));
  return { x: c.x + dx * k, y: c.y + dy * k };
}
const insideBox = (p: { x: number; y: number }, b: Box, pad = 0) => p.x >= b.x0 - pad && p.x <= b.x1 + pad && p.y >= b.y0 - pad && p.y <= b.y1 + pad;

/** How far from a box an arrow end still counts as touching it. */
const ARROW_PAD = 30;

/**
 * A leader arrow from a drawing to a line of text is not a teacher's mark. A picture beside the
 * sentence it illustrates needs no pointer, and a long straight line at body height reads as a
 * divider rather than a pointer, so any arrow that joins a drawing to text is dropped.
 */
export function dropLeaderArrows(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string, strict = false): WhiteboardNode[] {
  const drawings = nodes.filter(n => n.type === 'sticker' || n.type === 'icon').map(n => nodeBox(n, rtl)).filter((b): b is Box => !!b);
  const texts = nodes.filter(n => n.type === 'text' && n.text).map(n => nodeBox(n, rtl)).filter((b): b is Box => !!b);
  if (!drawings.length || !texts.length) return nodes;
  const touches = (p: { x: number; y: number }, boxes: Box[]) => boxes.some(b => insideBox(p, b, ARROW_PAD));
  // A generated step may only keep a connector that joins two labelled shapes. Anything else is a
  // stray line: it adds nothing, and a drawing never points at a line of text.
  const labelled = nodes
    .filter(n => n.type !== 'text' && n.type !== 'arrow' && (n.text ?? '').trim())
    .map(n => nodeBox(n, rtl)).filter((b): b is Box => !!b);
  let dropped = 0;
  const out = nodes.filter(n => {
    if (n.type !== 'arrow') return true;
    const a = { x: n.x, y: n.y };
    const b = { x: n.x2 ?? n.x, y: n.y2 ?? n.y };
    if (strict) {
      if (touches(a, labelled) && touches(b, labelled)) return true;
      dropped += 1;
      return false;
    }
    const startDraw = touches(a, drawings);
    const endDraw = touches(b, drawings);
    // Categorical: a drawing never points at the page. Only a connector with both ends inside a
    // drawing survives, and text is never a valid end for one.
    if (startDraw !== endDraw || (startDraw && touches(a, texts)) || (endDraw && touches(b, texts))) { dropped += 1; return false; }
    return true;
  });
  if (dropped) fixes.push(`${where}: ${dropped} pointer(s) from a drawing to a line of text removed.`);
  return out;
}

/**
 * Arrows point at something. Snap each end to the edge of the nearest element (text, shape, sticker)
 * so the arrow starts at one thing and lands on another instead of floating in empty space.
 */
export function snapArrows(nodes: WhiteboardNode[], rtl: boolean): WhiteboardNode[] {
  const targets = nodes.map(n => (n.type === 'arrow' ? null : nodeBox(n, rtl))).filter((b): b is Box => !!b);
  if (targets.length < 2) return nodes;
  return nodes.flatMap(n => {
    if (n.type !== 'arrow') return [n];
    const start = { x: n.x, y: n.y }; const end = { x: n.x2 ?? n.x, y: n.y2 ?? n.y };
    const nearest = (p: { x: number; y: number }, skip?: Box) => {
      let best: Box | null = null; let bd = Infinity;
      for (const b of targets) {
        if (b === skip) continue;
        const d = distBetween({ x0: p.x, y0: p.y, x1: p.x, y1: p.y }, b);
        if (d < bd) { bd = d; best = b; }
      }
      return bd <= SNAP_RANGE ? best : null;
    };
    const tail = nearest(start);
    const head = nearest(end, tail ?? undefined);
    if (!head) return []; // an arrow must land on something visible
    const tailC = tail ? centre(tail) : start; const headC = head ? centre(head) : end;
    const ns = tail && !insideBox(start, tail, 0) ? edgePoint(tail, headC) : tail ? edgePoint(tail, headC) : start;
    const ne = head ? edgePoint(head, tailC) : end;
    return [{ ...n, x: Math.round(ns.x), y: Math.round(ns.y), x2: Math.round(ne.x), y2: Math.round(ne.y) }];
  });
}

/**
 * Raise too-small text to the readable minimum, then fit it to the space it has without ever
 * cutting inside a word:
 *  - lines break at spaces only (an Arabic word is one unit; splitting it destroys the joined script);
 *  - a formula or a run of Latin/digits is one object and stays on one line;
 *  - when the text still does not fit, the font shrinks before anything is broken or dropped.
 */
export function enforceReadableText(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const out: WhiteboardNode[] = [];
  for (const n of nodes) {
    if (n.type !== 'text' || !n.text) { out.push(n); continue; }
    const align = n.align ?? 'start';
    const requested = n.fontSize ?? 32;
    let size = Math.max(MIN_TEXT_SIZE, requested);
    // A newline in the source is a line break, not a space: two items or two bullets stay two lines even
    // when they would fit together. Break at the item boundary first, then at spaces inside an item, then
    // shrink the font - never inside a word.
    const sourceLines = splitSourceLines(n.text);
    if (!sourceLines.length) sourceLines.push(n.text.trim());
    const room = align === 'center' ? Math.min(n.x - SAFE.left, SAFE.right - n.x) * 2 : (align === 'start') === rtl ? n.x - SAFE.left : SAFE.right - n.x;
    const anchorRoom = Math.max(320, Math.min(1180, room));
    // A line that fits the whole board is never broken into a narrow column just because its anchor
    // leaves little room: the anchor moves inward (fitInto below) instead of the line wrapping.
    const widestSourceLine = Math.max(...sourceLines.map(line => textWidth(line, size, rtl)));
    const maxW = widestSourceLine <= SAFE.right - SAFE.left ? SAFE.right - SAFE.left : anchorRoom;
    const wrap = (s: number) => sourceLines.flatMap(line => (isUnbreakableRun(line) ? [line] : wrappedLines(line, s, maxW, rtl)));
    let lines = wrap(size);
    // Too wide even after wrapping (a long word, an equation, a crowded half of the board): shrink, never break.
    while (Math.max(...lines.map(l => textWidth(l, size, rtl))) > maxW && size > MIN_TEXT_SIZE) {
      size -= 2;
      lines = wrap(size);
    }
    if (size !== requested || lines.length > 1) {
      fixes.push(`${where}, text "${n.id}": ${size !== requested ? 'shrunk to fit' : 'kept at a readable size'}${lines.length > 1 ? ` and wrapped to ${lines.length} lines` : ''}.`);
    }
    const step = boardLineStep(size);
    lines.forEach((line, i) => out.push({ ...n, id: i === 0 ? n.id : `${n.id}-l${i + 1}`, text: line, fontSize: size, y: n.y + Math.round(i * step) }));
  }
  return out;
}

/**
 * A stroke drawn across words is a correction mark, not a connection: put it along the baseline of
 * the line it marks instead of slashing diagonally through the letters. Arrows keep pointing at
 * things, so an arrow that runs through text is still dropped.
 */
export function alignCorrectionStrokes(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const texts = nodes.filter(n => n.type === 'text' && n.text);
  if (!texts.length) return nodes;
  return nodes.flatMap((n, i) => {
    if (n.type !== 'line' && n.type !== 'arrow') return [n];
    const marked = texts
      .map(t => ({ t, box: textBox(t, rtl) }))
      .find(({ box }) => segmentHitsBox(n, box, 4));
    if (!marked) return [n];
    if (n.type === 'arrow') {
      fixes.push(`${where}, arrow ${i + 1}: removed because it crossed text.`);
      return [];
    }
    const y = Math.round(marked.t.y + (marked.t.fontSize ?? 32) * 0.34);
    fixes.push(`${where}, line ${i + 1}: drawn along the baseline of the text it marks.`);
    return [{ ...n, x: Math.round(marked.box.x0 - 10), y, x2: Math.round(marked.box.x1 + 10), y2: y }];
  });
}

const ARROW_ONLY = /^[\u2190-\u21ff\u27f5-\u27ff\u2794\u279c\u2b05-\u2b07\u27a1\u2b06]+$/;
const ARROW_DIRS: Record<string, { dx: number; dy: number }> = {
  '\u2192': { dx: 1, dy: 0 }, '\u27f6': { dx: 1, dy: 0 }, '\u2794': { dx: 1, dy: 0 }, '\u279c': { dx: 1, dy: 0 }, '\u21d2': { dx: 1, dy: 0 }, '\u27a1': { dx: 1, dy: 0 },
  '\u2190': { dx: -1, dy: 0 }, '\u27f5': { dx: -1, dy: 0 }, '\u21d0': { dx: -1, dy: 0 }, '\u2b05': { dx: -1, dy: 0 },
  '\u2191': { dx: 0, dy: -1 }, '\u2b06': { dx: 0, dy: -1 },
  '\u2193': { dx: 0, dy: 1 }, '\u2b07': { dx: 0, dy: 1 },
};

/**
 * Models often write an arrow as a text character. A printed "->" between two ideas is not a drawing,
 * so a text node that is nothing but arrow glyphs becomes a real arrow that can be snapped to the
 * things it connects.
 */
export function convertTextArrows(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  return nodes.map((n, i) => {
    if (n.type !== 'text' || !n.text) return n;
    const glyphs = n.text.trim();
    if (!ARROW_ONLY.test(glyphs)) return n;
    const dir = ARROW_DIRS[glyphs[0]] ?? { dx: 1, dy: 0 };
    const length = 96;
    fixes.push(`${where}, text ${i + 1}: an arrow character was drawn as a real arrow.`);
    return { ...n, type: 'arrow' as const, text: undefined, x2: n.x + dir.dx * length, y2: n.y + dir.dy * length };
  });
}

/**
 * Where the body of the writing sits. A heading belongs in the middle of the board, and the body
 * lines belong centred underneath it; a block that hugs one edge with the rest of the board empty
 * reads as broken, and in Arabic it also reads in the wrong direction. Only the body moves: headings
 * stay centred, and this runs before drawings are placed so each one is measured against its final line.
 *
 * Measured on the live board: the earlier rule judged the block by every node including drawings, so
 * one drawing parked at the far edge defeated it and the body stayed pinned to the left.
 */
export function centreBodyBlock(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const isHeading = (n: WhiteboardNode) => (n.align ?? 'start') === 'center';
  const body = nodes.filter(n => n.type === 'text' && n.text && !isHeading(n));
  if (!body.length) return nodes;
  const boxes = body.map(n => textBox(n, rtl));
  const x0 = Math.min(...boxes.map(b => b.x0));
  const x1 = Math.max(...boxes.map(b => b.x1));
  const span = x1 - x0;
  if (span > (SAFE.right - SAFE.left) * 0.7) return nodes;
  const boardCentre = (SAFE.left + SAFE.right) / 2;
  const centre = (x0 + x1) / 2;
  if (Math.abs(centre - boardCentre) <= 40) return nodes;
  const dx = Math.round(Math.max(SAFE.left - x0, Math.min(SAFE.right - x1, boardCentre - centre)));
  if (!dx) return nodes;
  const y0 = Math.min(...boxes.map(b => b.y0));
  const y1 = Math.max(...boxes.map(b => b.y1));
  fixes.push(`${where}: the body was moved ${Math.abs(dx)}px to sit under the heading instead of hugging one edge.`);
  const move = (n: WhiteboardNode): WhiteboardNode => {
    const moved: WhiteboardNode = { ...n, x: Math.round(n.x + dx) };
    if (n.x2 !== undefined) moved.x2 = Math.round(n.x2 + dx);
    if (n.cx !== undefined) moved.cx = Math.round(n.cx + dx);
    return moved;
  };
  return nodes.map(n => {
    if (n.type === 'text' && n.text) return isHeading(n) ? n : move(n);
    if (n.type === 'icon' || n.type === 'sticker') return n; // placed after this pass
    // A stroke or arrow drawn as part of the body (an arrow between two words, an underline) moves with it.
    const b = shapeBox(n);
    const inside = b.x0 >= x0 - 140 && b.x1 <= x1 + 140 && (b.y0 + b.y1) / 2 >= y0 - 60 && (b.y0 + b.y1) / 2 <= y1 + 60;
    return inside ? move(n) : n;
  });
}

/**
 * A lesson written before the readable minimum existed can carry body text at 22px, which is about
 * 14px on the rendered card and unreadable on a phone. Scale the whole block by one factor taken
 * from the stored values on every read: the smallest line reaches the readable minimum when the block
 * has room for it, and never more than the safe box can hold. The heading/body ratio is the author's,
 * so it is preserved exactly, and nothing is stamped - the same lesson scales the same way every time.
 */
export function scaleLegacyBlock(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const texts = nodes.filter(n => n.type === 'text' && n.text);
  if (!texts.length) return nodes;
  const sizes = texts.map(t => t.fontSize ?? 32);
  const minFont = Math.min(...sizes);
  if (minFont >= MIN_TEXT_SIZE) return nodes;
  const target = MIN_TEXT_SIZE / minFont;
  const boxes = texts.map(t => textBox(t, rtl));
  const x0 = Math.min(...boxes.map(b => b.x0)); const x1 = Math.max(...boxes.map(b => b.x1));
  const y0 = Math.min(...boxes.map(b => b.y0)); const y1 = Math.max(...boxes.map(b => b.y1));
  const roomW = (SAFE.right - SAFE.left) / Math.max(1, x1 - x0);
  const roomH = (SAFE.bottom - SAFE.top) / Math.max(1, y1 - y0);
  // The schema caps a font at 96, so scaling past that would break the ratio on the next load.
  const roomFont = LIMITS.maxFontSize / Math.max(...sizes);
  const scale = Math.min(target, roomW, roomH, roomFont, 3);
  if (scale <= 1.02) return nodes;
  const cy = (y0 + y1) / 2;
  // Vertical spacing grows with the type. Horizontal anchors are left where the writer put them: a
  // centred heading is already centred on the board, and the body is centred under it by centreBodyBlock.
  const sy = (v: number) => Math.round(cy + (v - cy) * scale);
  fixes.push(`${where}: written at ${Math.round(minFont)}px, scaled ${scale.toFixed(2)}x to stay readable.`);
  return nodes.map(n => {
    const size = n.fontSize !== undefined ? Math.round(n.fontSize * scale)
      : (n.type === 'text' || n.type === 'rectangle' || n.type === 'ellipse' ? Math.round(32 * scale) : undefined);
    const out: WhiteboardNode = { ...n, y: sy(n.y), fontSize: size };
    if (n.y2 !== undefined) out.y2 = sy(n.y2);
    if (n.w !== undefined) out.w = Math.round(n.w * scale);
    if (n.h !== undefined) out.h = Math.round(n.h * scale);
    return out;
  });
}

/**
 * Body lines share one margin. The writer anchors each line at its own x, so a block that is centred
 * as a whole still reads ragged: in RTL every start-aligned line must end at the same right edge, in
 * LTR every one must begin at the same left edge. Headings are left alone.
 */
export function alignBodyMargin(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const wordy = (t: string) => /[\p{L}]{2,}/u.test(t);
  const starts = nodes.filter(n => n.type === 'text' && n.text && wordy(n.text) && (n.align ?? 'start') === 'start');
  if (starts.length < 2) return nodes;
  // Two lines on the same baseline are a row (a formula, a flow, an arrow between two terms), not a
  // paragraph, so they keep their own x. Only a vertical stack is pulled onto one margin.
  const band = (n: WhiteboardNode) => Math.round(n.y / 8);
  const counts = new Map<number, number>();
  for (const n of starts) counts.set(band(n), (counts.get(band(n)) ?? 0) + 1);
  const stack = new Set(starts.filter(n => (counts.get(band(n)) ?? 0) === 1));
  if (stack.size < 2) return nodes;
  const target = rtl ? Math.max(...[...stack].map(n => n.x)) : Math.min(...[...stack].map(n => n.x));
  let moved = 0;
  const out = nodes.map(n => {
    if (!stack.has(n)) return n;
    if (Math.abs(n.x - target) < 2) return n;
    moved += 1;
    return { ...n, x: target };
  });
  if (moved) fixes.push(`${where}: ${moved} line(s) moved onto the shared ${rtl ? 'right' : 'left'} margin.`);
  return out;
}

/**
 * Two body lines the writer put on the same baseline at the same margin are two lines, not a row:
 * the second one gets pushed down by a line height instead of printing over the first.
 */
export function separateSharedBaseline(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  const wordy = (t: string) => /[\p{L}]{2,}/u.test(t);
  const body = nodes.filter(n => n.type === 'text' && n.text && wordy(n.text) && (n.align ?? 'start') === 'start');
  if (body.length < 2) return nodes;
  const out = [...nodes];
  let moved = 0;
  for (let i = 0; i < body.length; i += 1) {
    for (let j = i + 1; j < body.length; j += 1) {
      const a = body[i];
      const b = body[j];
      if (Math.abs(a.y - b.y) > 4 || Math.abs(a.x - b.x) > 8) continue;
      const idx = out.findIndex(n => n.id === b.id);
      if (idx < 0) continue;
      const fs = Math.max(a.fontSize ?? 22, b.fontSize ?? 22);
      out[idx] = { ...b, y: out[idx].y + Math.round(fs * 1.6) };
      moved += 1;
    }
  }
  if (moved) fixes.push(`${where}: ${moved} line(s) written on a shared baseline were separated.`);
  return out;
}

/**
 * In RTL the page reads from the right: the body block sits on the right margin and the picture that
 * illustrates it lives in the left gutter. When the writer puts the picture on the right of the text,
 * the composition is mirrored as a whole. Connectors and shapes stay where the diagram needs them.
 */
export function rtlGutter(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  if (!rtl) return nodes;
  const wordy = (t: string) => /[\p{L}]{2,}/u.test(t);
  const body = nodes.filter(n => n.type === 'text' && n.text && wordy(n.text) && (n.align ?? 'start') === 'start');
  const draws = nodes.filter(n => n.type === 'sticker' || n.type === 'icon');
  if (body.length < 2 || draws.length === 0) return nodes;
  const bodyRight = Math.max(...body.map(n => n.x));
  const drawCentre = draws.reduce((s, n) => s + n.x, 0) / draws.length;
  const bodyCentre = body.reduce((s, n) => s + n.x, 0) / body.length;
  if (drawCentre <= bodyCentre) return nodes;
  const rightMargin = SAFE.right - 76;
  const gutterCentre = 300;
  const dxText = rightMargin - bodyRight;
  const dxDraw = gutterCentre - drawCentre;
  if (Math.abs(dxText) < 8 && Math.abs(dxDraw) < 8) return nodes;
  const bodyIds = new Set(body.map(n => n.id));
  const drawIds = new Set(draws.map(n => n.id));
  const out = nodes.map(n => {
    if (bodyIds.has(n.id)) return { ...n, x: n.x + dxText };
    if (drawIds.has(n.id)) return { ...n, x: Math.max(SAFE.left + 80, n.x + dxDraw) };
    return n;
  });
  fixes.push(`${where}: body block moved onto the right margin and the picture into the left gutter.`);
  return out;
}

/** A heading the writer centred belongs on the board's centre line, wherever the writer put its x. */
export function snapCentredHeadings(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  // Only the step's top line is the heading; a centred caption lower down was centred on purpose.
  const centredText = nodes.filter(n => n.type === 'text' && n.text && n.align === 'center');
  if (centredText.length === 0) return nodes;
  const heading = centredText.reduce((a, b) => (b.y < a.y ? b : a));
  let moved = 0;
  const out = nodes.map(n => {
    if (n.id !== heading.id) return n;
    if (Math.abs(n.x - CANVAS_WIDTH / 2) < 2) return n;
    moved += 1;
    return { ...n, x: CANVAS_WIDTH / 2 };
  });
  if (moved) fixes.push(`${where}: ${moved} centred line(s) snapped to the board centre.`);
  return out;
}

/** The board's own type scale. The writer's numbers are ignored: role decides the size. */
const BODY_TARGET = 30;
const HEADING_TARGET = 60;
const BODY_MAX = 34;

/**
 * The writer cannot be trusted with type size: given a range it picks the largest number it saw, and a
 * board set at 60 units holds three lines. So the renderer owns the scale. A body block larger than the
 * board's scale is compressed to it, spacing included, about the block's own top line. A heading keeps
 * its size, so the hierarchy survives.
 */
export function capBodyType(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  const wordy = (t: string) => /[\p{L}]{2,}/u.test(t);
  const texts = nodes.filter(n => n.type === 'text' && n.text && wordy(n.text));
  if (texts.length === 0) return nodes;
  // Role decides the size: the step's top centred line is the heading, the rest is body. The writer's
  // own fontSize is only a starting point; it has already proven it picks the schema maximum.
  const heading = texts.filter(n => n.align === 'center').sort((a, b) => a.y - b.y)[0];
  const body = texts.filter(n => n !== heading);
  if (body.length === 0 && !heading) return nodes;
  const ids = new Set([...body, ...(heading ? [heading] : [])].map(n => n.id));
  const maxFs = Math.max(...body.map(n => n.fontSize ?? BODY_TARGET), 0);
  const factor = maxFs > BODY_TARGET ? BODY_TARGET / maxFs : 1;
  const top = body.length ? Math.min(...body.map(n => n.y)) : 0;
  let changed = 0;
  const out = nodes.map(n => {
    if (!ids.has(n.id)) return n;
    if (heading && n.id === heading.id) {
      if ((n.fontSize ?? 0) === HEADING_TARGET) return n;
      changed += 1;
      return { ...n, fontSize: HEADING_TARGET };
    }
    const y = factor < 1 ? Math.round(top + (n.y - top) * factor) : n.y;
    if ((n.fontSize ?? 0) === BODY_TARGET && y === n.y) return n;
    changed += 1;
    return { ...n, fontSize: BODY_TARGET, y };
  });
  if (changed) fixes.push(`${where}: type set to the board scale (heading ${HEADING_TARGET}, body ${BODY_TARGET}).`);
  return out;
}

/**
 * Two zones, no search. A generated step with a drawing puts every drawing in a fixed left column
 * and every word in the right column: nothing is placed by nearest-neighbour heuristics, so a
 * second drawing cannot land on the text and a shape cannot drift up beside the heading.
 */
export const ZONE_TEXT = { left: 470, right: 1180 } as const;
export const ZONE_DRAW = { left: 40, right: 470 } as const;
const ZONE_BAND = { top: 170, bottom: 640 } as const;

export function applyTwoZoneLayout(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string, opts: { drawShare?: number } = {}): WhiteboardNode[] {
  const isDraw = (n: WhiteboardNode) => n.type === 'sticker' || n.type === 'icon';
  // A drawing the writer made itself is a group of ink nodes in board coordinates: it counts as one
  // drawing for the layout, and its coordinates are the model's, so it is never repositioned.
  const ink = nodes.filter(n => INK_TYPES.has(n.type));
  const allDraws = nodes.filter(isDraw);
  // The writer should never emit three; if it does, the first two stay and the rest go.
  const draws = allDraws.slice(0, 2);
  const dropped = allDraws.slice(2);
  const kept = new Set(draws.map(n => n.id));
  // The board mirrors with the reading direction: in Arabic the drawing column is on the left.
  // A diagram step hands the drawing a wider column, because there the picture is the explanation.
  const share = opts.drawShare;
  const drawRtl = share ? { left: 40, right: Math.round(40 + CANVAS_WIDTH * share) } : ZONE_DRAW;
  const textRtl = share ? { left: drawRtl.right + 20, right: ZONE_TEXT.right } : ZONE_TEXT;
  // With no drawing in the step the words own the whole board: a text-only step measures to the board
  // margins, so a long line wraps instead of running off the edge.
  const textSpan = draws.length === 0 && ink.length === 0 ? { left: 80, right: ZONE_TEXT.right } : textRtl;
  const drawZone = rtl ? drawRtl : { left: 1280 - drawRtl.right, right: 1280 - drawRtl.left };
  const textZone = rtl ? textSpan : { left: 1280 - textSpan.right, right: 1280 - textSpan.left };
  const drawWidth = drawZone.right - drawZone.left;
  const bandHeight = ZONE_BAND.bottom - ZONE_BAND.top;
  const centre = (drawZone.left + drawZone.right) / 2;
  const heading = nodes.filter(n => n.type === 'text' && n.align === 'center' && (n.text ?? '').trim()).sort((a, b) => a.y - b.y)[0] ?? null;
  const headingX = draws.length || ink.length ? Math.round((textZone.left + textZone.right) / 2) : Math.round(1280 / 2);
  let changed = 0;
  const out: WhiteboardNode[] = [];
  for (const n of nodes) {
    if (INK_TYPES.has(n.type)) { out.push(n); continue; }
    if (isDraw(n) && !kept.has(n.id)) { changed += 1; continue; }
    if (isDraw(n)) {
      const index = draws.findIndex(d => d.id === n.id);
      if (draws.length === 1) {
        const w = Math.round(drawWidth * 0.72);
        const h = Math.min(w, Math.round(bandHeight * 0.85));
        out.push({ ...n, w, h, x: Math.round(centre - w / 2), y: Math.round(ZONE_BAND.top + (bandHeight - h) / 2) });
      } else {
        const gap = 26;
        const h = Math.round((bandHeight - gap * 3) / 2);
        const w = Math.min(h, drawWidth);
        out.push({ ...n, w, h, x: Math.round(centre - w / 2), y: Math.round(ZONE_BAND.top + gap + index * (h + gap)) });
      }
      changed += 1;
      continue;
    }
    if (heading && n.id === heading.id && n.x !== headingX) { changed += 1; out.push({ ...n, x: headingX }); continue; }
    if (n.type === 'text' && (n.text ?? '').trim()) {
      // The text column has a measure: a long line wraps inside it instead of running under the drawing.
      const size = n.fontSize ?? BODY_TARGET;
      const measure = textZone.right - textZone.left;
      const x = rtl ? Math.min(n.x, textZone.right) : Math.max(n.x, textZone.left);
      const lines = wrappedLines(n.text ?? '', size, measure, rtl);
      if (lines.length > 1) {
        const lineStep = Math.ceil(textInkHeight(size)) + 12;
        const startY = Math.round(n.y - ((lines.length - 1) * lineStep) / 2);
        lines.forEach((t, i) => out.push({ ...n, id: i === 0 ? n.id : `${n.id}-z${i}`, text: t, x, y: Math.round(startY + i * lineStep), align: 'start', fontSize: size }));
        changed += 1;
        continue;
      }
      if (x !== n.x) { changed += 1; out.push({ ...n, x }); continue; }
      out.push(n);
      continue;
    }
    out.push(n);
  }
  if (changed) fixes.push(`${where}: two-zone layout (${draws.length} drawing(s) in the left column${dropped.length ? `, ${dropped.length} extra dropped` : ''}).`);
  return out;
}

/**
 * Two columns on one baseline grid: a comparison or a cause/effect pair fills the board instead of
 * stacking into one tall column. The first column of the content is the reading column, so in Arabic
 * it sits on the right. Both columns start on the same first baseline and step by the same amount,
 * which is what makes two blocks read as one page.
 */
export const COLUMN_GUTTER = 72;
const COLUMN_ZONE = { left: 80, right: 1200 } as const;

export function layoutTwoColumns(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const texts = nodes.filter(n => n.type === 'text' && (n.text ?? '').trim() !== '');
  const heading = texts.filter(n => n.align === 'center').sort((a, b) => a.y - b.y)[0] ?? null;
  const body = texts.filter(t => t !== heading);
  if (body.length < 2) return nodes;
  const colWidth = Math.floor((COLUMN_ZONE.right - COLUMN_ZONE.left - COLUMN_GUTTER) / 2);
  let size = body[0].fontSize ?? BODY_TARGET;
  // One grid for both columns, spaced for the ink rather than the em box, so no line is nudged later.
  const stepFor = (s: number) => Math.ceil(textInkHeight(s)) + 14;
  // Wrap each line into the column measure first, so both columns hold the same width. A line is
  // measured in the face it will be drawn in (Latin runs are monospace on an Arabic board), and the
  // type comes down until every line fits its column: an English sentence in the board font measured
  // 29% narrow and ran off the board edge.
  const wrapAll = (s: number) => body.flatMap(b => wrappedLines(b.text ?? '', s, colWidth, rtl).map(t => ({ node: b, text: t })));
  let wrapped = wrapAll(size);
  while (wrapped.some(l => measureTextWidth(l.text, size, rtl) > colWidth) && size > MIN_TEXT_SIZE) {
    size -= 2;
    wrapped = wrapAll(size);
  }
  const step = stepFor(size);
  const lines: { node: WhiteboardNode; text: string; id: string }[] = [];
  const seen = new Map<string, number>();
  wrapped.forEach(({ node, text }) => {
    const n = (seen.get(node.id) ?? 0) + 1;
    seen.set(node.id, n);
    lines.push({ node, text, id: n === 1 ? node.id : `${node.id}-w${n}` });
  });
  const half = Math.ceil(lines.length / 2);
  const first = lines.slice(0, half);
  const second = lines.slice(half);
  const colX = rtl
    ? [COLUMN_ZONE.right, COLUMN_ZONE.right - colWidth - COLUMN_GUTTER]
    : [COLUMN_ZONE.left, COLUMN_ZONE.left + colWidth + COLUMN_GUTTER];
  const headingSize = heading?.fontSize ?? HEADING_TARGET;
  const headingBaseline = BAND.top + Math.round(headingSize);
  const top = Math.round(headingBaseline + INK_BELOW_EM * headingSize + 26 + INK_ABOVE_EM * size);
  const out: WhiteboardNode[] = nodes.filter(n => n.type !== 'text');
  if (heading) out.push({ ...heading, x: Math.round((COLUMN_ZONE.left + COLUMN_ZONE.right) / 2), y: headingBaseline, align: 'center' });
  const place = (list: typeof first, x: number) => list.forEach((l, i) => {
    out.push({ ...l.node, id: l.id, text: l.text, x, y: top + i * step, align: 'start', fontSize: size });
  });
  place(first, colX[0]);
  place(second, colX[1]);
  fixes.push(`${where}: two columns (${first.length} + ${second.length} lines) on one baseline grid.`);
  return out;
}

/** A table step: heading, then the table itself across the board, with any lead line above it. */
export function layoutTableStep(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const table = nodes.find(n => n.type === 'table');
  if (!table || !table.rows || table.rows.length === 0) return nodes;
  const texts = nodes.filter(n => n.type === 'text' && (n.text ?? '').trim() !== '');
  const heading = texts.filter(n => n.align === 'center').sort((a, b) => a.y - b.y)[0] ?? texts[0] ?? null;
  const body = texts.filter(t => t !== heading);
  const left = COLUMN_ZONE.left;
  const right = COLUMN_ZONE.right;
  const width = right - left;
  const out: WhiteboardNode[] = nodes.filter(n => n.type !== 'text' && n !== table);
  let cursor = BAND.top;
  if (heading) {
    const size = heading.fontSize ?? HEADING_TARGET;
    cursor += Math.round(size);
    out.push({ ...heading, x: Math.round((left + right) / 2), y: cursor, align: 'center' });
    cursor += 26;
  }
  const bodySize = BODY_TARGET;
  const lineStep = Math.ceil(textInkHeight(bodySize)) + 14;
  for (const line of body) {
    const parts = wrappedLines(line.text ?? '', bodySize, width, rtl);
    parts.forEach((t, i) => {
      cursor += lineStep;
      out.push({ ...line, id: i === 0 ? line.id : `${line.id}-w${i}`, text: t, x: rtl ? right : left, y: cursor, align: 'start', fontSize: bodySize });
    });
  }
  const tableTop = Math.round(cursor + INK_BELOW_EM * bodySize + 30);
  const available = BAND.bottom - tableTop;
  // The table takes the whole content width, not the width of its own words: a table that covered a
  // fifth of the board read as an empty board.
  let geom = tableGeometry(table.rows, tableFontSize(BODY_TARGET), width, rtl);
  while (geom.height > available && geom.fontSize > 20) geom = tableGeometry(table.rows, geom.fontSize - 1, width, rtl);
  out.push({ ...table, x: left, y: tableTop, w: geom.width, h: Math.min(available, geom.height), fontSize: geom.fontSize });
  fixes.push(`${where}: table (${table.rows.length} rows, ${geom.colWidths.length} columns, cells at ${geom.fontSize}) drawn across the board.`);
  return out;
}

/** A picture has to read at a glance: at least DRAW_MIN units wide, never more than DRAW_MAX. */
const DRAW_MIN = 140;
const DRAW_MAX = 320;

export function enforceDrawingSize(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  let changed = 0;
  const out = nodes.map(n => {
    if (n.type !== 'sticker' && n.type !== 'icon') return n;
    const w = n.w ?? 0;
    if (w >= DRAW_MIN && w <= DRAW_MAX) return n;
    const target = Math.min(DRAW_MAX, Math.max(DRAW_MIN, w || DRAW_MIN));
    const h = n.h ?? target;
    const ratio = target / (w || target);
    changed += 1;
    return { ...n, w: target, h: Math.round(h * ratio) };
  });
  if (changed) fixes.push(`${where}: ${changed} picture(s) resized to the board scale.`);
  return out;
}

/**
 * Which arrangement a step gets. The writer chooses it per step; when it says nothing the content
 * decides, so an older lesson still lays out the way it did before the field existed.
 */
export function inferStepLayout(step: LessonStep): StepLayout {
  // A table cannot live inside a two-column step: the columns layout places its own blocks and the
  // table ends up drawn over the heading. A table node always means the table layout.
  if (step.nodes.some(n => n.type === 'table')) return 'table';
  if (step.layout) return step.layout;
  if (step.nodes.some(n => n.type === 'sticker' || n.type === 'icon' || n.type === 'path' || n.type === 'curve')) return 'text+drawing';
  // Two parallel things side by side are two columns. The writer should choose it; when it does not,
  // the renderer does, because the layout is a rendering decision and never a reason to lose content.
  const texts = step.nodes.filter(n => n.type === 'text' && (n.text ?? '').trim() !== '');
  const heading = texts.filter(n => n.align === 'center').sort((a, b) => a.y - b.y)[0];
  const body = texts.filter(t => t !== heading);
  const paired = body.length === 2 && body.every(t => /^[^:\u060C]{2,24}:\s*\S/.test((t.text ?? '').trim()));
  if (paired) return 'columns';
  return 'text';
}

/** The band a generated step has to fill, and the type scale that fills it. */
const BAND = { top: 170, bottom: 640 } as const;
const BODY_MIN = 28;
const BODY_MAX_SIZE = 34;
const HEADING_MAX = 72;
const LINE_FACTOR = 1.45;
const RIGHT_MARGIN = SAFE.right - 76;
const LEFT_MARGIN = SAFE.left + 76;

/**
 * For a generated lesson the writer's numbers are ignored. The line count decides the size: four lines
 * come out large, ten come out small, and the block fills most of the content band either way. The
 * heading stays about twice the body, the block sits on the reading margin, and a paragraph is put on
 * one grid from the band top.
 */
export function fitBodyToBand(nodes: WhiteboardNode[], rtl: boolean, fixes: string[], where: string): WhiteboardNode[] {
  const wordy = (t: string) => /[\p{L}]{2,}/u.test(t);
  const texts = nodes.filter(n => n.type === 'text' && n.text && wordy(n.text));
  if (texts.length === 0) return nodes;
  const heading = texts.filter(n => n.align === 'center').sort((a, b) => a.y - b.y)[0];
  const body = texts.filter(n => n !== heading && (n.align ?? 'start') === 'start');
  if (body.length === 0) return nodes;
  const n = body.length;
  // Smaller handwriting holds more text: the size is capped so a board reads as a page, not a poster.
  const fs = Math.min(BODY_MAX_SIZE, Math.max(BODY_MIN, Math.floor((BAND.bottom - BAND.top) / (n * LINE_FACTOR))));
  const headingSize = Math.min(HEADING_MAX, Math.round(fs * 2));
  const sharesBaseline = body.some((b, i) => body.some((c, j) => j > i && Math.abs(b.y - c.y) < 8));
  const stack = !sharesBaseline && body.every(b => Math.abs(b.x - body[0].x) < 8);
  const blockH = n * LINE_FACTOR * fs;
  const top = Math.round(BAND.top + Math.max(0, (BAND.bottom - BAND.top - blockH) / 2));
  const index = new Map(body.map((b, i) => [b.id, i]));
  let changed = 0;
  const out = nodes.map(node => {
    if (heading && node.id === heading.id) {
      if (node.fontSize === headingSize) return node;
      changed += 1;
      return { ...node, fontSize: headingSize };
    }
    const i = index.get(node.id);
    if (i === undefined) return node;
    const y = stack ? Math.round(top + fs + i * LINE_FACTOR * fs) : node.y;
    // RTL text sits on the right edge of the column, every line on the same edge, so a paragraph reads as one block.
    const x = stack ? (rtl ? RIGHT_MARGIN : LEFT_MARGIN) : node.x;
    if (node.fontSize === fs && node.y === y && node.x === x) return node;
    changed += 1;
    return { ...node, fontSize: fs, y, x };
  });
  if (changed) fixes.push(`${where}: type fitted to the band (${n} lines at ${fs}, heading ${headingSize}).`);
  return out;
}

/** Scales one path's coordinates, keeping arc radii in proportion and the flags untouched. */
export function scalePath(d: string, sx: number, sy: number, dx: number, dy: number): string {
  const tokens = d.match(/[MLQCTSAZ]|-?\d*\.?\d+(?:e[-+]?\d+)?/gi) ?? [];
  const out: string[] = [];
  let i = 0;
  const num = () => Number(tokens[i++]);
  const px = (v: number) => (v * sx + dx).toFixed(1);
  const py = (v: number) => (v * sy + dy).toFixed(1);
  while (i < tokens.length) {
    const cmd = tokens[i++];
    const c = cmd.toUpperCase();
    if (c === 'Z') { out.push(cmd); continue; }
    if (c === 'M' || c === 'L' || c === 'T') {
      const x = num(), y = num();
      out.push(`${cmd} ${px(x)} ${py(y)}`);
    } else if (c === 'C') {
      const x1 = num(), y1 = num(), x2 = num(), y2 = num(), x = num(), y = num();
      out.push(`${cmd} ${px(x1)} ${py(y1)} ${px(x2)} ${py(y2)} ${px(x)} ${py(y)}`);
    } else if (c === 'S' || c === 'Q') {
      const x1 = num(), y1 = num(), x = num(), y = num();
      out.push(`${cmd} ${px(x1)} ${py(y1)} ${px(x)} ${py(y)}`);
    } else if (c === 'A') {
      const rx = num(), ry = num(), rot = num(), laf = num(), saf = num(), x = num(), y = num();
      out.push(`${cmd} ${(rx * sx).toFixed(1)} ${(ry * sy).toFixed(1)} ${rot} ${laf} ${saf} ${px(x)} ${py(y)}`);
    } else {
      out.push(cmd);
    }
  }
  return out.join(' ');
}

/**
 * The object of a board takes the space it is given. The writer picks its own scale, so a drawing that
 * comes back small in a corner is scaled to the drawing box and centred in it, strokes and all. A
 * drawing already at the right size is left exactly as drawn.
 */
export function fitDrawingsToBox(nodes: WhiteboardNode[], fixes: string[], where: string, force = false): WhiteboardNode[] {
  const ink = nodes.filter(n => INK_TYPES.has(n.type));
  if (!ink.length) return nodes;
  const boxes = ink.map(n => inkBounds(n));
  const b = {
    x0: Math.min(...boxes.map(x => x.x0)), y0: Math.min(...boxes.map(x => x.y0)),
    x1: Math.max(...boxes.map(x => x.x1)), y1: Math.max(...boxes.map(x => x.y1)),
  };
  const w = b.x1 - b.x0;
  const h = b.y1 - b.y0;
  if (w < 4 || h < 4) return nodes;
  const target = { left: 52, right: 456, top: 182, bottom: 628 };
  let scale = Math.min((target.right - target.left) / w, (target.bottom - target.top) / h);
  // Forced, for a drawing that came back outside its box: it is scaled into the box rather than dropped.
  if (!force && scale > 0.92 && scale < 1.15) return nodes;
  scale = Math.min(scale, 3.5);
  const cx = (b.x0 + b.x1) / 2;
  const cy = (b.y0 + b.y1) / 2;
  const dx = (target.left + target.right) / 2 - cx * scale;
  const dy = (target.top + target.bottom) / 2 - cy * scale;
  const scaled = nodes.map(node => {
    if (!INK_TYPES.has(node.type)) return node;
    if (node.type === 'path' && node.d) return { ...node, d: scalePath(node.d, scale, scale, dx, dy) };
    const mapX = (v?: number) => (v === undefined ? v : v * scale + dx);
    const mapY = (v?: number) => (v === undefined ? v : v * scale + dy);
    const mapW = (v?: number) => (v === undefined ? v : v * scale);
    return { ...node, x: mapX(node.x), y: mapY(node.y), x2: mapX(node.x2), y2: mapY(node.y2), cx: mapX(node.cx), cy: mapY(node.cy), w: mapW(node.w), h: mapW(node.h) };
  });
  fixes.push(`${where}: drawing scaled ${scale.toFixed(2)}x to fill the drawing box.`);
  return scaled;
}

/** Two lines that say the same thing are a defect: the heading already carries it. A body line that
 *  repeats the step heading (the writer sometimes answers the title by copying it) is dropped. */
export function dropHeadingEcho(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  const norm = (t: string) => t.replace(/[\u064B-\u0652\u0670]/g, '').replace(/[\s\u00A0]+/g, ' ').replace(/[.،,؛;:!?؟«»"'()]/g, '').trim();
  const heading = nodes.filter(n => n.type === 'text' && n.align === 'center' && (n.text ?? '').trim()).sort((a, b) => a.y - b.y)[0];
  if (!heading) return nodes;
  const key = norm(heading.text ?? '');
  if (!key) return nodes;
  let dropped = 0;
  const out = nodes.filter(n => {
    if (n.type !== 'text' || (n.align ?? 'start') !== 'start') return true;
    if (norm(n.text ?? '') !== key) return true;
    dropped += 1;
    return false;
  });
  if (dropped) fixes.push(`${where}: ${dropped} body line(s) repeating the heading removed.`);
  return out;
}

function layoutStep(step: LessonStep, si: number, rtl: boolean, fixes: string[], problems: string[], fixed: Box[], opts: LayoutOptions): { step: LessonStep; boxes: Box[] } {
  const where = `step ${si + 1}`;
  const prepared = convertTextArrows(step.nodes.map(n => ({ ...n })), fixes, where);
  // Place-only is for a lesson saved before layout was computed on read: its sizes were fitted once
  // already, so re-fitting them is what inflated the type. Placement still runs.
  const sized = opts.placeOnly ? scaleLegacyBlock(prepared, rtl, fixes, where) : enforceReadableText(prepared, rtl, fixes, where);
  const capped = capBodyType(sized, fixes, where);
  const separated = separateSharedBaseline(capped, fixes, where);
  const centred = snapCentredHeadings(separated, fixes, where);
  const aligned = alignBodyMargin(centred, rtl, fixes, where);
  const deduped = opts.generated ? dropHeadingEcho(aligned, fixes, where) : aligned;
  const readable = opts.generated ? fitBodyToBand(deduped, rtl, fixes, where) : centreBodyBlock(deduped, rtl, fixes, where);
  const drawn = opts.generated ? fitDrawingsToBox(readable, fixes, where) : readable;
  // A generated step is laid out in two fixed zones; the legacy heuristics below are only for
  // lessons authored before the zones existed, where the writer's own coordinates still matter.
  // A step that carries the writer's own ink keeps it, whatever layout the writer labelled: a drawing
  // that exists is never thrown away because the step was tagged "text". A table or a two-column step
  // still has no room for one.
  const declared = inferStepLayout(step);
  const layout = declared === 'text' && step.nodes.some(n => INK_TYPES.has(n.type)) ? 'text+drawing' : declared;
  // A table or a two-column step has no drawing, so it has nothing for an arrow to connect: an arrow
  // left in by the writer draws a rule across the board, which is the stray mark we banned.
  const withoutArrows = layout === 'table' || layout === 'columns'
    ? readable.filter(n => { if (n.type !== 'arrow') return true; fixes.push(`${where}: arrow removed (${layout} step has no two labelled ends).`); return false; })
    : readable;
  // A thin columns step is a note for the writer, never a reason to drop the step: content outranks layout.
  if (opts.generated && layout === 'columns' && withoutArrows.filter(n => n.type === 'text' && (n.text ?? '').trim() && n.align !== 'center').length < 4) {
    fixes.push(`${where}: two columns with fewer than four lines; the step is kept and the writer should expand it next time.`);
  }
  const arranged = !opts.generated ? withoutArrows
    : layout === 'columns' ? layoutTwoColumns(withoutArrows, rtl, fixes, where)
      : layout === 'table' ? layoutTableStep(withoutArrows, rtl, fixes, where)
        : withoutArrows;
  const ordered = opts.generated
    ? (layout === 'columns' || layout === 'table' ? arranged : applyTwoZoneLayout(arranged, rtl, fixes, where, layout === 'diagram' ? { drawShare: 0.46 } : {}))
    : orderStickersWithText(arranged, rtl);
  const near = opts.generated ? ordered : placeStickersNearText(ordered, rtl);
  const cleared = opts.generated ? near : nudgeIllustrationsOffText(near, rtl, fixes, where);
  const sizedDrawings = opts.generated ? cleared : enforceDrawingSize(cleared, fixes, where);
  const mirrored = rtlGutter(sizedDrawings, rtl, fixes, where);
  const nodes: WhiteboardNode[] = snapArrows(dropLeaderArrows(mirrored, rtl, fixes, where, opts.generated), rtl);  // 1) Keep every text inside the board.
  nodes.forEach((n, i) => {
    if (n.type !== 'text') return;
    const before = JSON.stringify([n.x, n.y, n.fontSize]);
    fitInto(n, rtl, !opts.placeOnly);
    if (JSON.stringify([n.x, n.y, n.fontSize]) !== before) fixes.push(`${where}, text ${i + 1}: moved or resized to stay inside the board.`);
  });
  // 2) Shape labels must fit their shape.
  nodes.forEach((n, i) => {
    if (opts.placeOnly) return;
    if ((n.type !== 'rectangle' && n.type !== 'ellipse') || !n.text) return;
    let size = n.fontSize ?? 32;
    const maxW = (n.w ?? 0) * (n.type === 'ellipse' ? 0.7 : 0.9);
    while (textWidth(n.text, size, rtl) > maxW && size > MIN_TEXT_SIZE) size -= 2;
    if (size !== (n.fontSize ?? 32)) { n.fontSize = size; fixes.push(`${where}, shape ${i + 1}: label shrunk to fit.`); }
    if (textWidth(n.text, size, rtl) > maxW) problems.push(`${where}, shape ${i + 1}: label does not fit its shape.`);
  });
  // 3) Resolve text-vs-text overlaps by nudging later text down, then check what is left.
  // Drawing carried over from earlier steps is fixed: new text moves around it, never over it.
  const placed: Box[] = [...fixed];
  nodes.forEach((n, i) => {
    const box = n.type === 'text' ? textBox(n, rtl) : shapeTextBox(n, rtl);
    if (!box) return;
    let moved = 0;
    let guard = 0;
    while (placed.some(p => intersects(box, p, GAP)) && guard++ < 30) {
      const dy = 16;
      n.y += dy; box.y0 += dy; box.y1 += dy; moved += dy;
      if (box.y1 > SAFE.bottom) break;
    }
    if (moved && !placed.some(p => intersects(box, p, 0)) && box.y1 <= SAFE.bottom) fixes.push(`${where}, item ${i + 1}: moved down ${moved}px to avoid overlap.`);
    else if (placed.some(p => intersects(box, p, 0)) || box.y1 > SAFE.bottom) problems.push(`${where}, item ${i + 1}: overlaps other text.`);
    placed.push(box);
  });
  // 4) Free text must not sit half on top of a shape (fully inside a shape is fine, that is a label).
  nodes.forEach((n, i) => {
    if (n.type !== 'text') return;
    const tb = textBox(n, rtl);
    nodes.forEach((s, j) => {
      if (s.type !== 'rectangle' && s.type !== 'ellipse') return;
      const sb = shapeBox(s);
      const cx = (tb.x0 + tb.x1) / 2; const cy = (tb.y0 + tb.y1) / 2;
      const centreInside = cx >= sb.x0 && cx <= sb.x1 && cy >= sb.y0 && cy <= sb.y1;
      // A label may overflow its shape by a hair (circled answer); text running over the frame line is a collision.
      const slack = 14;
      if (centreInside && intersects(tb, sb, 0) && !contains({ x0: sb.x0 - slack, y0: sb.y0 - slack, x1: sb.x1 + slack, y1: sb.y1 + slack }, tb)) { problems.push(`${where}, text ${i + 1} runs over the edge of shape ${j + 1}.`); return; }
      // Text centred in a shape is a label or a circled answer; text whose centre is outside but overlaps the edge is a collision.
      if (intersects(tb, sb, 0) && !contains(sb, tb) && !centreInside) problems.push(`${where}, text ${i + 1} crosses shape ${j + 1}.`);
    });
  });
  // 5) Strokes that run through words: a line becomes a correction mark along that text's baseline,
  //    an arrow (which only connects things) is dropped.
  const kept = alignCorrectionStrokes(nodes, rtl, fixes, where);
  return { step: { ...step, nodes: kept }, boxes: placed };
}

export interface LayoutOptions {
  /** A freshly generated lesson: the renderer owns type, placement and picture size. */
  generated?: boolean;
  /** Keep every text at the size it was saved with: placement only, no fit and no scale. */
  placeOnly?: boolean;
  /** Record the input coordinates as `raw` (off for a place-only lesson, so it stays place-only). */
  stamp?: boolean;
}

/**
 * One lesson, one of each: a step's drawing comes from that step's own heading and body, and a glyph
 * the lesson already used is never handed out again. The topic alone is not a source, because that is
 * what made five steps draw the same picture.
 */
/**
 * What a step is for. The writer is asked to declare it, but a model that skips the field must not
 * change how the board is drawn, so the heading decides when the field is missing. The heading is the
 * one thing the writer gets right every time.
 */
export function inferStepIntent(step: LessonStep): StepIntent {
  if (step.intent) return step.intent;
  const words = [step.title ?? '', ...step.nodes.filter(n => n.type === 'text').map(n => n.text ?? '')].join(' ');
  if (/خطأ|مفهوم خاطئ|اعتقاد|misconception|wrong idea/i.test(words)) return 'misconception';
  if (/مثال|أمثلة|example/i.test(words)) return 'example';
  if (/خلاصة|ملخص|مراجعة|الدورة كاملة|summary|review/i.test(words)) return 'summary';
  return 'explain';
}

const isDrawNode = (n: WhiteboardNode) => n.type === 'sticker' || n.type === 'icon';

/** The area a drawing takes on the board, so an arrow that points into it can be tied to it. */
function drawingBox(n: WhiteboardNode) {
  const w = n.w ?? 220;
  const h = n.h ?? 220;
  return { x0: n.x, y0: n.y, x1: n.x + w, y1: n.y + h };
}

/**
 * An arrow that points at a drawing belongs to that drawing: ownership is recorded on the arrow, so
 * the drawing can take it away with itself. This is what left a lone arrow pointing at empty board
 * when the intent rule removed the picture the arrow was drawn for.
 */
function attachLeaderArrows(nodes: WhiteboardNode[]): WhiteboardNode[] {
  const boxes = nodes.filter(isDrawNode).map(d => ({ id: d.id, box: drawingBox(d) }));
  if (!boxes.length) return nodes;
  const slack = 40;
  const ownerOf = (x: number, y: number) =>
    boxes.find(({ box }) => x >= box.x0 - slack && x <= box.x1 + slack && y >= box.y0 - slack && y <= box.y1 + slack)?.id;
  return nodes.map(n => {
    if (n.type !== 'arrow') return n;
    const owner = ownerOf(n.x, n.y) ?? ownerOf(n.x2 ?? n.x, n.y2 ?? n.y);
    return owner ? { ...n, owner } : n;
  });
}

/**
 * Every way a step can end up drawing nothing goes through here, so nothing that only existed for
 * the drawing is left behind on the board.
 */
function withoutDrawings(nodes: WhiteboardNode[]): WhiteboardNode[] {
  const owned = new Set(nodes.filter(isDrawNode).map(n => n.id));
  return nodes.filter(n => !isDrawNode(n) && !(n.owner && owned.has(n.owner)));
}

/** The ink the writer draws itself: these nodes are what the drawing-safety check owns. */
const INK_TYPES = new Set(['path', 'line', 'curve']);

function inkBounds(n: WhiteboardNode) {
  // A path is drawn from its own geometry: its x/y are only the top-left of that geometry, so they
  // add nothing, and a path whose x/y were left at zero is still the box its commands describe.
  if (n.d) {
    const nums = (n.d.match(/-?\d+(?:\.\d+)?/g) ?? []).map(Number);
    const xs: number[] = [];
    const ys: number[] = [];
    for (let i = 0; i + 1 < nums.length; i += 2) { xs.push(nums[i]); ys.push(nums[i + 1]); }
    if (!xs.length) return { x0: n.x, y0: n.y, x1: n.x, y1: n.y };
    return { x0: Math.min(...xs), y0: Math.min(...ys), x1: Math.max(...xs), y1: Math.max(...ys) };
  }
  const xs: number[] = [n.x];
  const ys: number[] = [n.y];
  if (n.x2 !== undefined) xs.push(n.x2);
  if (n.y2 !== undefined) ys.push(n.y2);
  if (n.cx !== undefined) xs.push(n.cx);
  if (n.cy !== undefined) ys.push(n.cy);
  if (n.w !== undefined) xs.push(n.x + n.w);
  if (n.h !== undefined) ys.push(n.y + n.h);
  return { x0: Math.min(...xs), y0: Math.min(...ys), x1: Math.max(...xs), y1: Math.max(...ys) };
}

/**
 * The writer draws the picture itself, so the renderer's job here is execution and safety: a drawing
 * that leaves its rectangle, reaches into the text column, or is too busy to read is not drawn at all.
 * Half a drawing is worse than none, and a blank board is always a correct outcome.
 */
export function enforceDrawingSafety(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  const ink = nodes.filter(n => INK_TYPES.has(n.type));
  if (!ink.length) return nodes;
  // The drawing space is the writer's rectangle plus a small tolerance. The right edge stops short of
  // the text column, so a drawing that reaches the words is still refused; the old edge sat 2px inside
  // the rectangle the prompt named, so a drawing that obeyed the prompt could still be thrown away.
  const zone = { left: SAFE.left, right: ZONE_TEXT.left - 4, top: 150, bottom: 660 };
  const commands = ink.reduce((sum, n) => sum + ((n.d?.match(/[MLQCAZ]/gi) ?? []).length), 0);
  const outside = ink.filter(n => {
    const b = inkBounds(n);
    return b.x0 < zone.left || b.x1 > zone.right || b.y0 < zone.top || b.y1 > zone.bottom;
  });
  if (ink.length > 60 || commands > 400 || outside.length) {
    fixes.push(`${where}: drawing rejected (${outside.length ? 'it leaves the drawing space' : 'too busy'}), so the step draws nothing.`);
    return nodes.filter(n => !INK_TYPES.has(n.type));
  }
  return nodes;
}

const STOP_WORDS = new Set([
  'في', 'من', 'على', 'الى', 'عن', 'مع', 'هو', 'هي', 'هذا', 'هذه', 'ذلك', 'التي', 'الذي', 'ثم', 'او',
  'لا', 'ما', 'ان', 'قد', 'كل', 'بين', 'كما', 'عند', 'حتى', 'هنا', 'هناك', 'و',
]);
const normaliseArabic = (s: string) => s
  .replace(/[\u064B-\u0652\u0670\u0640]/g, '')
  .replace(/[\u0623\u0625\u0622\u0671]/g, '\u0627')
  .replace(/\u0649/g, '\u064A')
  .replace(/\u0629/g, '\u0647');

function contentWords(text: string): string[] {
  return normaliseArabic(text)
    .split(/[^\u0621-\u064Aa-zA-Z]+/)
    .map(w => w.replace(/^\u0648(?=.{3,})/, ''))
    .filter(w => w.length > 1 && !STOP_WORDS.has(w));
}

/**
 * A step that says its point twice teaches nothing twice. When the first line of a step restates the
 * lines under it, the lead goes and the lines stay.
 */
function dropRestatingLead(nodes: WhiteboardNode[], fixes: string[], where: string): WhiteboardNode[] {
  const texts = nodes.filter(n => n.type === 'text' && (n.text ?? '').trim()).sort((a, b) => a.y - b.y);
  if (texts.length < 4) return nodes;
  const heading = texts.find(n => n.align === 'center') ?? texts[0];
  const body = texts.filter(n => n !== heading);
  if (body.length < 3) return nodes;
  const lead = body[0];
  const rest = new Set(body.slice(1).flatMap(n => contentWords(n.text ?? '')));
  const words = contentWords(lead.text ?? '');
  if (words.length < 3) return nodes;
  const covered = words.filter(w => rest.has(w)).length / words.length;
  if (covered < 0.85) return nodes;
  fixes.push(`${where}: the first line repeats the lines under it, so the repeat is gone.`);
  return nodes.filter(n => n !== lead);
}

/**
 * Words that say what a step is for, not what it is about: «الفكرة» is not a light bulb, «بناء هرم» is
 * not a leaf, and «مثال محلول» is not a chemistry flask. They are removed before a heading is read for
 * something to draw.
 */
const ROLE_WORDS = /مثال محلول|مثال|أمثلة|خطأ شائع|اعتقاد شائع|خلاصة|ملخص|مراجعة|الفكرة|فكرة|تمهيد|مقدمة|تعريف|ملاحظة|تطبيق|نشاط|الخطوة|خطوة/g;
const stripRoleWords = (t: string) => t.replace(ROLE_WORDS, ' ');

/** The object an example names in its own heading, when the board can draw it and has not used it. */
function namedObjectGlyph(step: LessonStep, used: Set<string>): string {
  const texts = step.nodes.filter(n => n.type === 'text' && (n.text ?? '').trim()).sort((a, b) => a.y - b.y);
  const heading = texts.find(n => n.align === 'center') ?? texts[0];
  // «مثال محلول» and «خطأ شائع» say what the step is, not what it is about: the word «محلول» must not
  // hand an example a chemistry flask.
  const sources = [step.title ?? '', heading?.text ?? ''].map(stripRoleWords).filter(t => t.trim());
  return glyphCandidates(sources).find(g => !used.has(glyphObject(g))) ?? '';
}

export function assignStepGlyphs(lesson: WhiteboardLesson, fixes: string[]): WhiteboardLesson {
  const used = new Set<string>();
  // The lesson's own subject is the pool a step may fall back to.
  const family = subjectFamily(glyphCandidates([lesson.title]));
  const steps = lesson.steps.map((raw, i) => {
    const s: LessonStep = { ...raw, nodes: attachLeaderArrows(raw.nodes) };
    const where = `step ${i + 1}`;
    s.nodes = enforceDrawingSafety(s.nodes, fixes, where);
    // A step says its point once: a lead line that restates the lines under it goes first, before the
    // layout is chosen from what is left.
    const deduped = dropRestatingLead(s.nodes, fixes, where);
    const step: LessonStep = deduped.length === s.nodes.length ? s : { ...s, nodes: deduped };
    // A text, table or two-column step carries no drawing: the picture would have nowhere to sit, and
    // a table already says what the step is about.
    const layout = inferStepLayout(step);
    if (layout === 'text' || layout === 'table' || layout === 'columns') {
      const without = withoutDrawings(step.nodes);
      if (without.length !== step.nodes.length) {
        fixes.push(`${where}: ${layout} layout, drawing removed (${step.nodes.length - without.length}).`);
        return { ...step, nodes: without };
      }
      return step;
    }
    if (!step.nodes.some(isDrawNode)) return step;
    // The drawing follows the step's intent before its words. An example draws the object it names or
    // nothing; a misconception draws the contrast, which this renderer cannot build from one object,
    // so it draws nothing; a summary draws the whole cycle, not one object out of it.
    const intent = inferStepIntent(step);
    if (intent === 'misconception') {
      fixes.push(`${where}: misconception step, no drawing (the contrast is the picture).`);
      return { ...step, nodes: withoutDrawings(step.nodes) };
    }
    if (intent === 'example') {
      const glyph = namedObjectGlyph(step, used);
      if (!glyph) {
        fixes.push(`${where}: example step names nothing the board can draw, no drawing.`);
        return { ...step, nodes: withoutDrawings(step.nodes) };
      }
      used.add(glyphObject(glyph));
      fixes.push(`${where}: example draws the object it names (${glyph}).`);
      return { ...step, nodes: step.nodes.map(n => (isDrawNode(n) ? { ...n, name: glyph, keyword: glyph } : n)) };
    }
    if (intent === 'summary') {
      const words = [step.title ?? '', ...step.nodes.map(n => n.text ?? '')];
      const glyph = !used.has(glyphObject('cycle')) && glyphCandidates(words).includes('cycle') ? 'cycle' : '';
      if (!glyph) {
        fixes.push(`${where}: summary step with no relationship to draw, no drawing.`);
        return { ...step, nodes: withoutDrawings(step.nodes) };
      }
      used.add(glyphObject(glyph));
      fixes.push(`${where}: summary drawing (${glyph}).`);
      return { ...step, nodes: step.nodes.map(n => (isDrawNode(n) ? { ...n, name: glyph, keyword: glyph } : n)) };
    }
    const texts = step.nodes.filter(n => n.type === 'text' && (n.text ?? '').trim()).sort((a, b) => a.y - b.y);
    const heading = texts.find(n => n.align === 'center') ?? texts[0];
    const headingSources = [step.title ?? '', heading?.text ?? ''].map(stripRoleWords).filter(t => t.trim());
    const bodySources = texts.filter(n => n !== heading).map(n => n.text ?? '');
    // What may be drawn is the lesson's own subject plus whatever this step's heading names. A word
    // that happens to sit in the body can choose among those; it can never pull in an object from
    // another domain, which is how a water drop became the emblem of Egyptian civilisation.
    const allowed = new Set([...family, ...glyphCandidates(headingSources)]);
    // The heading picks first; the body can only choose among what the heading and the subject allow.
    const candidates = [...new Set([...glyphCandidates(headingSources), ...glyphCandidates(bodySources)])]
      .filter(g => allowed.has(g));
    const sequence = [...headingSources, ...bodySources].some(t => /\u2190|ثم.+ثم|يستمر|لا يتوقف|بلا توقف|دوره|دورة/.test(t));
    // Each drawing in a step gets its own object: two pictures in one step are never the same one.
    const pick = (): string => {
      if (sequence && !used.has(glyphObject('cycle'))) return 'cycle';
      const free = candidates.find(g => !used.has(glyphObject(g)));
      if (free) return free;
      return family.find(g => !used.has(glyphObject(g))) ?? '';
    };
    const chosen: string[] = [];
    const nodes = step.nodes.flatMap(n => {
      if (!isDrawNode(n)) return [n];
      const glyph = pick();
      if (!glyph) return [];
      used.add(glyphObject(glyph));
      chosen.push(glyph);
      return [{ ...n, name: glyph, keyword: glyph }];
    });
    if (!chosen.length) {
      fixes.push(`${where}: nothing in this step's heading or subject to draw, text only.`);
      return { ...step, nodes: withoutDrawings(step.nodes) };
    }
    fixes.push(`${where}: drawing from this step's heading (${chosen.join(', ')}).`);
    return { ...step, nodes };
  });
  return { ...lesson, steps };
}

export function layoutLesson(lesson: WhiteboardLesson, opts: LayoutOptions = {}): LayoutReport {
  const fixes: string[] = [];
  const problems: string[] = [];
  let carry: Box[] = [];
  const source = opts.generated ? assignStepGlyphs(lesson, fixes) : lesson;
  const laid = source.steps.map((s, i) => {
    const rtl = (s.lang ?? lesson.lang) === 'ar';
    const r = layoutStep(s, i, rtl, fixes, problems, s.continues ? carry : [], opts);
    carry = r.boxes;
    return r.step;
  });
  // One picture per lesson: a step that redraws an earlier step's picture draws nothing instead.
  // Only the pictures the writer drew itself: a glyph drawing carries a name and has its own
  // one-object-per-lesson rule already.
  const signature = (nodes: WhiteboardNode[]) => nodes
    .filter(n => INK_TYPES.has(n.type) && !n.name)
    .map(n => (n.d ?? `${n.type}:${n.x},${n.y},${n.w ?? ''},${n.h ?? ''},${n.x2 ?? ''},${n.y2 ?? ''}`).replace(/\s+/g, ' ').trim())
    .sort()
    .join('|');
  const drawn = new Set<string>();
  const rawSignatures = lesson.steps.map(st => signature(st.nodes));
  const steps = laid.map((s, i) => {
    const sig = rawSignatures[i] || signature(s.nodes);
    if (!sig) return s;
    if (drawn.has(sig)) {
      fixes.push(`step ${i + 1}: repeats an earlier step's drawing, so this step draws nothing.`);
      return { ...s, nodes: s.nodes.filter(n => !INK_TYPES.has(n.type)) };
    }
    drawn.add(sig);
    return s;
  });
  // Keep the writer's numbers on every node, so a later read can lay out from content instead of
  // from this function's own output.
  if (opts.stamp === false) return { lesson: { ...lesson, steps }, fixes, problems };
  const stamped = steps.map((s, i) => ({
    ...s,
    nodes: s.nodes.map(n => {
      if (n.raw) return n;
      const src = source.steps[i]?.nodes.find(x => x.id === n.id);
      return { ...n, raw: { x: src?.x ?? n.x, y: src?.y ?? n.y, w: src?.w, h: src?.h, x2: src?.x2, y2: src?.y2, fontSize: src?.fontSize } };
    }),
  }));
  return { lesson: { ...lesson, steps: stamped }, fixes, problems };
}
