import { existsSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const index = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const css = readFileSync(new URL('./index.css', import.meta.url), 'utf8');
const fonts = readFileSync(new URL('./webFonts.css', import.meta.url), 'utf8');

describe('web font delivery', () => {
  it('serves each web subset from the local build without a blocking external stylesheet', () => {
    expect(`${index}\n${css}`).not.toContain('fonts.googleapis.com');
    expect(index).not.toContain('fonts.gstatic.com');
    expect(css).toContain('@import "./webFonts.css";');
    const assets = new Set([...fonts.matchAll(/url\((\/fonts\/web\/[^)]+\.woff2)\)/g)].map(m => m[1]));
    expect(assets.size).toBeGreaterThan(0);
    for (const asset of assets) expect(existsSync(new URL(`../public${asset}`, import.meta.url)), asset).toBe(true);
    expect(fonts).toContain('font-display:swap');
    expect(fonts).toContain('unicode-range:');
  });

  it('leaves the whiteboard handwriting and headings on their original files', () => {
    expect(css).toContain('/fonts/Molhim-Bold.ttf');
    expect(css).toContain('/fonts/ArefRuqaa-Regular.ttf');
    expect(css).toContain('/fonts/ArefRuqaa-Bold.ttf');
    expect(fonts).not.toMatch(/Molhim|Aref Ruqaa/);
  });
});
