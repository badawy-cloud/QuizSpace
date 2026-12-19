/**
 * The checks behind the drawing rules the owner set: the board must be lively, but a shape that
 * carries nothing the step says, or a shape an earlier step already showed, is not a drawing. A
 * location step is checked for the three elements that make it readable as a map (the river running
 * north, the delta, the sea as its own line with the sea named), and a map that cannot carry them
 * becomes a text step instead of a border with nothing to identify it.
 *
 * These are checks on what a step contains, never keyword-to-glyph matching: nothing here invents a
 * drawing, it only sends a step back once or removes what it cannot justify.
 */

const DRAWING_TYPES = new Set(['path', 'line', 'curve', 'ellipse', 'rectangle']);

export interface NodeLike {
  type?: string;
  d?: string;
  x?: number;
  y?: number;
  x2?: number;
  y2?: number;
  cx?: number;
  cy?: number;
  align?: string;
  w?: number;
  h?: number;
  text?: string;
}

export interface StepLike {
  title?: string;
  narration?: string;
  intent?: string;
  nodes?: NodeLike[];
}

const numbers = (d: string): number[] => (d.match(/-?\d+(?:\.\d+)?/g) ?? []).map(Number);
const points = (d: string): [number, number][] => {
  const n = numbers(d);
  const out: [number, number][] = [];
  for (let i = 0; i + 1 < n.length; i += 2) out.push([n[i], n[i + 1]]);
  return out;
};

/** A straight run across the drawing: the sea is drawn as a line, so it has to be one. */
export function hasHorizontalRun(node: NodeLike, minSpan = 240): boolean {
  if (node.type === 'line') return Math.abs((node.y2 ?? 0) - (node.y ?? 0)) <= 8 && Math.abs((node.x2 ?? 0) - (node.x ?? 0)) >= minSpan;
  if (node.type !== 'path' || !node.d) return false;
  const pts = points(node.d);
  for (let i = 1; i < pts.length; i++) {
    const [x0, y0] = pts[i - 1];
    const [x1, y1] = pts[i];
    if (Math.abs(y1 - y0) <= 8 && Math.abs(x1 - x0) >= minSpan) return true;
  }
  return false;
}

/** How far a drawing reaches top to bottom: a river runs, so it has vertical extent. */
export function verticalExtent(node: NodeLike): number {
  if (node.type === 'path' && node.d) {
    const ys = points(node.d).map(([, y]) => y);
    if (ys.length < 2) return 0;
    return Math.max(...ys) - Math.min(...ys);
  }
  if (node.type === 'ellipse' || node.type === 'rectangle') return node.h ?? 0;
  if (node.type === 'line' || node.type === 'curve') return Math.abs((node.y2 ?? 0) - (node.y ?? 0));
  return 0;
}

/** A step about where something is, in either language, and not a step that merely mentions a river. */
export function isLocationStep(step: StepLike): boolean {
  const words = `${step.title ?? ''} ${step.narration ?? ''}`;
  const cue = /موقع|أين تقع|تقع|خريطة|\bmap\b|\blocated\b|\blocation\b|\bwhere\b/i.test(words);
  const geo = /مصر|النيل|نهر|بحر|دلتا|دلتا|\bnile\b|\bsea\b|\bdelta\b|\begypt\b/i.test(words);
  return cue && geo;
}

/** The three things a map step must carry as nodes, each checked on the step itself. */
export function missingMapElements(step: StepLike): string[] {
  const nodes = step.nodes ?? [];
  const drawings = nodes.filter(n => DRAWING_TYPES.has(n.type ?? ''));
  const texts = nodes.filter(n => n.type === 'text' && (n.text ?? '').trim()).map(n => n.text!.trim());
  const missing: string[] = [];
  if (!drawings.some(n => verticalExtent(n) >= 200)) missing.push('the Nile running from south to north');
  if (!drawings.some(n => hasHorizontalRun(n, 240))) missing.push('the sea as its own straight line above the coast');
  if (!texts.some(t => /بحر|متوسط|\bsea\b|mediterran/i.test(t))) missing.push('the sea named in a text on the board');
  return missing;
}

/** The same drawing twice says nothing new: the board is the only thing that changes between steps. */
export function drawingSignature(nodes: NodeLike[] | undefined): string[] {
  return (nodes ?? [])
    .filter(n => DRAWING_TYPES.has(n.type ?? ''))
    .map(n => {
      if (n.type === 'path' && n.d) {
        return `path:${numbers(n.d).map(v => Math.round(v / 12) * 12).join(',')}`;
      }
      const box = `${Math.round((n.w ?? 0) / 16)}x${Math.round((n.h ?? 0) / 16)}`;
      return `${n.type}:${box}`;
    });
}

/**
 * A drawing read as the strokes it is made of: how many, how long each one is relative to the whole,
 * and which way it runs. A river with a delta fan has the same strokes at any scale and anywhere on
 * the board, which is why comparing coordinates never caught the summary step redrawing step one.
 */
const strokeShape = (d: string | undefined): { count: number; items: { len: number; angle: number }[] } => {
  const parts = (d ?? '').match(/[Mm][^Mm]*/g) ?? [];
  const items: { len: number; angle: number }[] = [];
  for (const part of parts) {
    const pts = points(part);
    if (pts.length < 2) continue;
    let len = 0;
    for (let i = 1; i < pts.length; i++) len += Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]);
    if (len < 20) continue;
    const [x0, y0] = pts[0];
    const [x1, y1] = pts[pts.length - 1];
    let angle = (Math.atan2(y1 - y0, x1 - x0) * 180) / Math.PI;
    if (angle < 0) angle += 180;
    items.push({ len, angle });
  }
  const total = items.reduce((a, b) => a + b.len, 0) || 1;
  return { count: items.length, items: items.map(i => ({ len: i.len / total, angle: i.angle })) };
};

/**
 * A drawing that is most of an earlier step's drawing is the same drawing: the summary that redrew
 * the map without its sea is the same shape minus a line, and comparing whole nodes never caught it.
 */
export function repeatsEarlierDrawing(node: NodeLike, earlierSteps: StepLike[] = []): boolean {
  if (node.type !== 'path' || !node.d) return false;
  // The same coordinates are the same drawing, whatever it is made of.
  const onGrid = (d: string): string[] => points(d).map(([x, y]) => `${Math.round(x / 12) * 12},${Math.round(y / 12) * 12}`);
  const mineGrid = onGrid(node.d);
  for (const step of earlierSteps) {
    for (const other of step.nodes ?? []) {
      if (other.type !== 'path' || !other.d) continue;
      const theirs = new Set(onGrid(other.d));
      if (mineGrid.length >= 6 && mineGrid.filter(k => theirs.has(k)).length / mineGrid.length >= 0.8) return true;
    }
  }
  const mine = strokeShape(node.d);
  if (mine.count < 3) return false;
  for (const step of earlierSteps) {
    for (const other of step.nodes ?? []) {
      if (other.type !== 'path' || !other.d) continue;
      const theirs = strokeShape(other.d);
      if (theirs.count < 3 || Math.abs(theirs.count - mine.count) > 1) continue;
      const a = [...mine.items].sort((p, q) => p.angle - q.angle);
      const b = [...theirs.items].sort((p, q) => p.angle - q.angle);
      const n = Math.min(a.length, b.length);
      let same = 0;
      for (let i = 0; i < n; i++) {
        const dAngle = Math.abs(a[i].angle - b[i].angle);
        const angleOk = dAngle <= 25 || dAngle >= 155;
        const lenOk = Math.abs(a[i].len - b[i].len) <= 0.15;
        if (angleOk && lenOk) same++;
      }
      if (same / Math.max(a.length, b.length) >= 0.75) return true;
    }
  }
  return false;
}

export interface StripResult {
  /** The step without the drawings that carried nothing. */
  step: StepLike;
  /** Why each removed drawing went, in the order it was removed. */
  removed: string[];
}

/**
 * Removes a drawing that carries nothing the step says: a single bare shape with nothing named on it
 * (the blank ellipse), or a drawing an earlier step already showed. When no drawing is left the step
 * is a text step, which is the honest result.
 */
export function stripUnjustifiedDrawings(step: StepLike, earlierSteps: StepLike[] = []): StripResult {
  const nodes = step.nodes ?? [];
  const drawings = nodes.filter(n => DRAWING_TYPES.has(n.type ?? ''));
  if (!drawings.length) return { step, removed: [] };
  const earlier = new Set(earlierSteps.flatMap(s => drawingSignature(s.nodes)));
  const removed: string[] = [];
  const keep = new Set<NodeLike>();
  for (const node of drawings) {
    const sig = drawingSignature([node])[0];
    if (earlier.has(sig)) { removed.push(`a drawing this lesson already showed (${node.type})`); continue; }
    if (repeatsEarlierDrawing(node, earlierSteps)) { removed.push('a drawing most of which an earlier step already showed'); continue; }
    keep.add(node);
  }
  const survivors = drawings.filter(n => keep.has(n));
  // One bare primitive is decoration, not an explanation: nothing in the step names it.
  if (survivors.length === 1 && (survivors[0].type === 'ellipse' || survivors[0].type === 'rectangle')) {
    removed.push(`a single ${survivors[0].type} with nothing named on it`);
    keep.delete(survivors[0]);
  }
  if (!removed.length) return { step, removed: [] };
  const kept = nodes.filter(n => !DRAWING_TYPES.has(n.type ?? '') || keep.has(n));
  return { step: { ...step, nodes: kept }, removed };
}

/** A map step that cannot carry its three elements is a text step, not a border with no sea. */
export function asTextStep(step: StepLike): StepLike {
  const nodes = (step.nodes ?? []).filter(n => !DRAWING_TYPES.has(n.type ?? ''));
  return { ...step, nodes };
}

/** A closed outline in a location step is an invented border: the real coastline is not a shape we can draw. */
export function isClosedOutline(node: NodeLike): boolean {
  return node.type === 'path' && /z/i.test(node.d ?? '');
}

/** Keeps the open strokes of a path and drops any closed subpath, so a border cannot take the sea and the river with it. */
export function openStrokes(d: string): string {
  return (d.match(/[Mm][^Mm]*/g) ?? [])
    .filter(seg => !/z/i.test(seg))
    .map(seg => seg.trim())
    .join(' ')
    .trim();
}

/** Drops a closed border from a map step, keeping the river, the delta and the sea that share its path. */
export function dropClosedBorders(step: StepLike): StripResult {
  const nodes = step.nodes ?? [];
  const removed: string[] = [];
  const kept: NodeLike[] = [];
  for (const node of nodes) {
    if (!isClosedOutline(node)) {
      kept.push(node);
      continue;
    }
    removed.push('a closed outline of the country, which is an invented border');
    const open = openStrokes(node.d ?? '');
    if (open) kept.push({ ...node, d: open });
  }
  if (!removed.length) return { step, removed: [] };
  return { step: { ...step, nodes: kept }, removed };
}

/** A summary step, either by intent or by its own heading. */
export function isSummaryStep(step: StepLike): boolean {
  if ((step.intent ?? '') === 'summary') return true;
  return /خلاصة|ملخص|\bsummary\b|\brecap\b/i.test(`${step.title ?? ''} ${step.narration ?? ''}`);
}

/**
 * A summary recaps words. A drawing there either repeats a step already shown or carries a shape
 * nothing in the caption names (the colonnade that read as a temple under a caption about silt), so a
 * summary is drawn only when it is a map, and otherwise it is a text step.
 */
export function summaryAsText(step: StepLike): StripResult {
  if (!isSummaryStep(step) || isLocationStep(step)) return { step, removed: [] };
  const drawings = (step.nodes ?? []).filter(n => DRAWING_TYPES.has(n.type ?? ''));
  if (!drawings.length) return { step, removed: [] };
  return { step: asTextStep(step), removed: ['a summary drawing that names nothing in its own caption'] };
}

/** The box the writer is told to draw inside. */
export const DRAW_BOX = { left: 40, right: 470, top: 170, bottom: 640 } as const;

const INK = new Set(['path', 'line', 'curve', 'ellipse', 'rectangle']);

/** The four corners of a drawing node, so a stroke outside its rectangle can be found. */
export function inkBounds(node: NodeLike): { x0: number; y0: number; x1: number; y1: number } {
  const xs: number[] = [];
  const ys: number[] = [];
  if (node.d) {
    const n = numbers(node.d);
    for (let i = 0; i + 1 < n.length; i += 2) {
      xs.push(n[i]);
      ys.push(n[i + 1]);
    }
  }
  for (const [x, y] of [[node.x, node.y], [node.x2, node.y2], [node.cx, node.cy]] as [number | undefined, number | undefined][]) {
    if (x !== undefined) xs.push(x);
    if (y !== undefined) ys.push(y);
  }
  if (node.x !== undefined && node.w !== undefined) xs.push(node.x + node.w);
  if (node.y !== undefined && node.h !== undefined) ys.push(node.y + node.h);
  if (!xs.length || !ys.length) return { x0: 0, y0: 0, x1: 0, y1: 0 };
  return { x0: Math.min(...xs), y0: Math.min(...ys), x1: Math.max(...xs), y1: Math.max(...ys) };
}

/**
 * A drawing that leaves the rectangle the writer was given is the same failure as a board with no
 * arrow: the lesson comes back missing the thing it was teaching. It goes back once instead of being
 * dropped silently by the renderer.
 */
export function drawingsOutsideBox(step: StepLike, tolerance = 16): boolean {
  return (step.nodes ?? []).some(node => {
    if (!INK.has(node.type ?? '')) return false;
    const b = inkBounds(node);
    return b.x0 < DRAW_BOX.left - tolerance || b.x1 > DRAW_BOX.right + tolerance || b.y0 < DRAW_BOX.top - tolerance || b.y1 > DRAW_BOX.bottom + tolerance;
  });
}

/** One stroke as a polyline, split at every M so an arrowhead's two short strokes are their own. */
function subpaths(d: string): [number, number][][] {
  const parts = d.match(/[Mm][^Mm]*/g) ?? [];
  return parts.map(part => points(part)).filter(pts => pts.length >= 2);
}

const length = (pts: [number, number][]): number => {
  let total = 0;
  for (let i = 1; i < pts.length; i++) total += Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1]);
  return total;
};

interface Stroke {
  pts: [number, number][];
  len: number;
  a: [number, number];
  b: [number, number];
  id: string;
}

/** Every stroke in a drawing, whichever primitive carries it. */
function strokesOf(nodes: NodeLike[] | undefined): Stroke[] {
  const out: Stroke[] = [];
  (nodes ?? []).forEach((node, ni) => {
    if (node.type === 'path' && node.d) {
      subpaths(node.d).forEach((pts, si) => out.push({ pts, len: length(pts), a: pts[0], b: pts[pts.length - 1], id: `${ni}:${si}` }));
    } else if (node.type === 'line') {
      const pts: [number, number][] = [[node.x ?? 0, node.y ?? 0], [node.x2 ?? 0, node.y2 ?? 0]];
      out.push({ pts, len: length(pts), a: pts[0], b: pts[1], id: `${ni}:0` });
    } else if (node.type === 'curve') {
      const pts: [number, number][] = [[node.x ?? 0, node.y ?? 0], [node.cx ?? 0, node.cy ?? 0], [node.x2 ?? 0, node.y2 ?? 0]];
      out.push({ pts, len: length(pts), a: pts[0], b: pts[2], id: `${ni}:0` });
    }
  });
  return out;
}

const within = (p: [number, number], q: [number, number], d: number) => Math.hypot(p[0] - q[0], p[1] - q[1]) <= d;

export interface ArrowLike {
  /** The point the head points at. */
  tip: [number, number];
  /** The other end of the shaft. */
  tail: [number, number];
  strokes: string[];
}

/**
 * Every arrow in a drawing: two short strokes meeting at the end of a longer one. Geometry, not a
 * keyword, because the writer has to actually draw the connection.
 */
export function arrowsIn(nodes: NodeLike[] | undefined): ArrowLike[] {
  // The writer draws an arrow with paths, with lines, or with curves: all three carry a head.
  const strokes = strokesOf(nodes);
  const short = strokes.filter(s => s.len >= 8 && s.len <= 80);
  const long = strokes.filter(s => s.len >= 55);
  const found: ArrowLike[] = [];
  const seen = new Set<string>();
  for (let i = 0; i < short.length; i++) {
    for (let j = i + 1; j < short.length; j++) {
      const one = short[i];
      const two = short[j];
      const tips: [number, number][] = [];
      for (const p of [one.a, one.b]) for (const q of [two.a, two.b]) if (within(p, q, 14)) tips.push(p);
      for (const tip of tips) {
        // The head sits on the end of a longer stroke: that is what makes it an arrow and not a corner.
        const shaft = long.find(l => within(l.a, tip, 26) || within(l.b, tip, 26));
        if (!shaft) continue;
        const key = `${one.id}|${two.id}|${shaft.id}`;
        if (seen.has(key)) continue;
        seen.add(key);
        found.push({ tip, tail: within(shaft.a, tip, 26) ? shaft.b : shaft.a, strokes: [one.id, two.id, shaft.id] });
      }
    }
  }
  return found;
}

export function hasArrowhead(nodes: NodeLike[] | undefined): boolean {
  return arrowsIn(nodes).length > 0;
}

/** A label as a box, generously widened, so an arrow aimed at the words still counts as reaching them. */
function labelBox(node: NodeLike): { x0: number; y0: number; x1: number; y1: number } | null {
  if (node.type !== 'text' || !(node.text ?? '').trim() || node.x === undefined) return null;
  const w = node.w && node.w > 0 ? node.w : Math.max(40, (node.text ?? '').length * 8);
  const h = node.h && node.h > 0 ? node.h : 28;
  const y = node.y ?? 0;
  return { x0: node.x - w, y0: y - h, x1: node.x + w, y1: y + h };
}

const reachesBox = (p: [number, number], b: { x0: number; y0: number; x1: number; y1: number }, d: number) => {
  const dx = Math.max(b.x0 - p[0], 0, p[0] - b.x1);
  const dy = Math.max(b.y0 - p[1], 0, p[1] - b.y1);
  return Math.hypot(dx, dy) <= d;
};

/**
 * An arrow that joins nothing is not a process board: two arrowheads floating beside the words carry
 * nothing the step says. Both ends of at least one arrow have to reach other ink, or a label, on the
 * same board.
 */
export function arrowsConnectParts(step: StepLike, tolerance = 34): boolean {
  const nodes = step.nodes ?? [];
  const arrows = arrowsIn(nodes);
  if (!arrows.length) return false;
  const used = new Set(arrows.flatMap(a => a.strokes));
  // A shape the arrow can point at: other ink, or the corners of a closed shape.
  const anchors = strokesOf(nodes).filter(s => !used.has(s.id)).map(s => s.pts);
  for (const node of nodes) {
    if (node.type !== 'ellipse' && node.type !== 'rectangle') continue;
    const x = node.x ?? node.cx ?? 0;
    const y = node.y ?? node.cy ?? 0;
    const w = node.w ?? 0;
    const h = node.h ?? 0;
    anchors.push([[x, y], [x + w, y], [x, y + h], [x + w, y + h], [x + w / 2, y + h / 2]]);
  }
  const boxes = nodes.map(labelBox).filter((b): b is { x0: number; y0: number; x1: number; y1: number } => !!b);
  const reaches = (p: [number, number]) =>
    anchors.some(pts => pts.some(q => within(p, q, tolerance))) || boxes.some(b => reachesBox(p, b, tolerance));
  return arrows.some(a => reaches(a.tip) && reaches(a.tail));
}

/** A drawing that is nothing but arrows joining nothing comes off the board: the step keeps its words. */
export function stripOrphanArrows(step: StepLike): StripResult {
  const nodes = step.nodes ?? [];
  if (!nodes.some(n => DRAWING_TYPES.has(n.type ?? ''))) return { step, removed: [] };
  const arrows = arrowsIn(nodes);
  if (!arrows.length || arrowsConnectParts(step)) return { step, removed: [] };
  const used = new Set(arrows.flatMap(a => a.strokes));
  // A shape with a stray arrow keeps its shape; only an arrow-only drawing is removed whole.
  if (strokesOf(nodes).some(s => !used.has(s.id))) return { step, removed: [] };
  return { step: asTextStep(step), removed: ['arrows that join nothing on the board'] };
}

const SEQUENCE = /ثم|بعدها|بعد ذلك|بعد أن|يؤدي|تؤدي|يسبب|تسبب|بسبب|فيصير|فتصير|يتحول|فتتحول|يعود|تعود|مرحلة|مراحل|دورة|يليه|ينتج|تنتج|يتكثف|يتبخر|يتصعد|يتسرب|يسقط|يذوب|يتجمد|يرتفع|ينزل|\bthen\b|\bleads to\b|\bcauses\b|\bcycle\b|\bstage\b|\bprocess\b/i;

/** A board whose own words describe a sequence or a cycle, so the drawing has to connect its parts. */
export function isProcessStep(step: StepLike): boolean {
  if (isSummaryStep(step) || isLocationStep(step)) return false;
  return SEQUENCE.test(`${step.title ?? ''} ${step.narration ?? ''}`);
}

/** The labels a board carries besides its heading. */
export function labelCount(step: StepLike): number {
  return (step.nodes ?? []).filter(n => n.type === 'text' && (n.align ?? 'start') !== 'center' && (n.text ?? '').trim().length > 1).length;
}

/** A process or cycle board with two or more labels and no arrowhead never joined cause to effect. */
export function needsArrow(step: StepLike): boolean {
  if (!isProcessStep(step)) return false;
  if (labelCount(step) < 2) return false;
  // A head on a stroke is not enough: the arrow has to join two things on the board.
  if (!hasArrowhead(step.nodes)) return true;
  return !arrowsConnectParts(step);
}

/**
 * A word the writer split in two on the board («يف يض» for «يفيض») reads as a typo to every student.
 * A split is only rejoined when joining the two pieces makes a word the step itself uses in its title
 * or narration: the lesson is then the evidence for the rejoin, and a correct short word is never
 * touched. Anything else is left exactly as it came.
 */
const ARABIC_PAIR = /[\u0621-\u064A]{1,3}\s+[\u0621-\u064A]{1,3}(?=\s|$)/g;
const stripTashkeel = (s: string): string => s.replace(/[\u064B-\u0652]/g, '');

export function rejoinSplitWords(step: StepLike): { step: StepLike; fixed: string[] } {
  const words = stripTashkeel(`${step.title ?? ''} ${step.narration ?? ''}`).match(/[\u0621-\u064A]+/g) ?? [];
  const known = new Set(words);
  if (!known.size) return { step, fixed: [] };
  const fixed: string[] = [];
  const nodes = (step.nodes ?? []).map(node => {
    if (node.type !== 'text' || !node.text) return node;
    const before = node.text;
    const text = before.replace(ARABIC_PAIR, whole => {
      const parts = whole.split(/\s+/);
      const joined = parts[0] + parts[1];
      if (!known.has(joined) || known.has(parts[0]) || known.has(parts[1])) return whole;
      return joined;
    });
    if (text === before) return node;
    fixed.push(before + ' -> ' + text);
    return { ...node, text };
  });
  return fixed.length ? { step: { ...step, nodes }, fixed } : { step, fixed: [] };
}
