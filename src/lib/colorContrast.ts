/**
 * Colour maths for the game's tests: contrast, compositing, hue and lightness.
 *
 * Not used by the game itself. The palette and the surfaces are checked against
 * the floors a reader needs, and these are the measurements those checks use.
 */

export interface Rgba {
  r: number;
  g: number;
  b: number;
  a: number;
}

/** Reads `#rrggbb`, `rgb(r g b)` or `hsl(h s% l%)`, with an optional alpha. */
export function parseColor(value: string): Rgba {
  const text = value.trim();
  const hex = text.match(/^#([0-9a-f]{6})$/i);
  if (hex) {
    const n = parseInt(hex[1], 16);
    return { r: (n >> 16) & 255, g: (n >> 8) & 255, b: n & 255, a: 1 };
  }
  const rgb = text.match(/^rgba?\(\s*([\d.]+)[\s,]+([\d.]+)[\s,]+([\d.]+)\s*(?:[,/]\s*([\d.]+)\s*)?\)$/i);
  if (rgb) {
    return { r: Number(rgb[1]), g: Number(rgb[2]), b: Number(rgb[3]), a: rgb[4] === undefined ? 1 : Number(rgb[4]) };
  }
  const hsl = text.match(/^hsla?\(\s*([\d.]+)[\s,]+([\d.]+)%[\s,]+([\d.]+)%\s*(?:[,/]\s*([\d.]+)\s*)?\)$/i);
  if (!hsl) throw new Error(`unreadable colour: ${value}`);
  const h = Number(hsl[1]) / 360;
  const s = Number(hsl[2]) / 100;
  const l = Number(hsl[3]) / 100;
  const a = hsl[4] === undefined ? 1 : Number(hsl[4]);
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  const channel = (t: number) => {
    const tt = ((t % 1) + 1) % 1;
    if (tt < 1 / 6) return p + (q - p) * 6 * tt;
    if (tt < 1 / 2) return q;
    if (tt < 2 / 3) return p + (q - p) * (2 / 3 - tt) * 6;
    return p;
  };
  return {
    r: Math.round(channel(h + 1 / 3) * 255),
    g: Math.round(channel(h) * 255),
    b: Math.round(channel(h - 1 / 3) * 255),
    a,
  };
}

/** What a translucent colour looks like laid over another. */
export function compositeOver(top: string, bottom: string): string {
  const t = parseColor(top);
  const b = parseColor(bottom);
  const mix = (x: number, y: number) => Math.round(x * t.a + y * (1 - t.a));
  return `rgb(${mix(t.r, b.r)} ${mix(t.g, b.g)} ${mix(t.b, b.b)})`;
}

/** Relative luminance, WCAG's own definition. */
export function luminance(value: string): number {
  const { r, g, b } = parseColor(value);
  const channel = (raw: number) => {
    const c = raw / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
}

/** Contrast ratio between two colours, from 1 to 21. */
export function contrastRatio(a: string, b: string): number {
  const la = luminance(a);
  const lb = luminance(b);
  const [light, dark] = la >= lb ? [la, lb] : [lb, la];
  return (light + 0.05) / (dark + 0.05);
}

/** Hue in degrees, read off a colour that carries one. */
export function hueOf(value: string): number {
  const hsl = value.trim().match(/^hsla?\(\s*([\d.]+)/i);
  if (hsl) return Number(hsl[1]);
  const { r, g, b } = parseColor(value);
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  if (max === min) return 0;
  const delta = max - min;
  const hue =
    max === r ? ((g - b) / delta) % 6 : max === g ? (b - r) / delta + 2 : (r - g) / delta + 4;
  return Math.round(((hue * 60) + 360) % 360);
}

/** Lightness in percent, read off a colour that carries one. */
export function lightnessOf(value: string): number {
  const hsl = value.trim().match(/^hsla?\(\s*[\d.]+\s+[\d.]+%\s+([\d.]+)%/i);
  if (hsl) return Number(hsl[1]);
  const { r, g, b } = parseColor(value);
  return ((Math.max(r, g, b) / 255 + Math.min(r, g, b) / 255) / 2) * 100;
}
