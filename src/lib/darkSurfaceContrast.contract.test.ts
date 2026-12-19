import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const readSource = (relativePath: string) =>
  readFileSync(new URL(relativePath, import.meta.url), 'utf8');

const css = readSource('../index.css');
const OPT_OUT = ':not(:where(.qs-dark-surface, .qs-dark-surface *))';

/**
 * The light-theme readability rules re-ink light text utilities dark so they stay
 * readable on the page's own light surfaces. They pick "is this dark?" by looking
 * for background utility classes on an ancestor, which the arcade hub's inline
 * gradient backdrop and the chest room's stage do not carry, so their light text
 * was being inked #0f172a on a dark panel. Panels that are dark in both themes now
 * mark themselves .qs-dark-surface and the whole subtree opts out.
 */
const splitTopLevel = (selectorList: string): string[] => {
  const parts: string[] = [];
  let depth = 0;
  let current = '';
  for (const ch of selectorList) {
    if (ch === '(' || ch === '[') depth += 1;
    else if (ch === ')' || ch === ']') depth -= 1;
    if (ch === ',' && depth === 0) {
      parts.push(current);
      current = '';
    } else {
      current += ch;
    }
  }
  parts.push(current);
  return parts.map((part) => part.trim()).filter(Boolean);
};

/** Selector text of the rule that starts at `prefix`, from the prefix up to its opening brace. */
const selectorOfRule = (prefix: string): string => {
  const start = css.indexOf(prefix);
  expect(start, `rule starting "${prefix}" should exist`).toBeGreaterThanOrEqual(0);
  const brace = css.indexOf('{', start);
  expect(brace).toBeGreaterThan(start);
  return css.slice(start, brace);
};

describe('dark surfaces keep their own light text in light mode', () => {
  const genericRules = [
    'html:not(.dark) [class*="text-white"]:not(',
    'html:not(.dark) [class*="text-white/80"]',
    'html:not(.dark) [class~="text-slate-500"]',
  ];

  it('every branch of the generic light-page ink rules opts out of dark surfaces', () => {
    for (const prefix of genericRules) {
      const branches = splitTopLevel(selectorOfRule(prefix));
      expect(branches.length, `${prefix} should have several branches`).toBeGreaterThan(1);
      for (const branch of branches) {
        expect(branch, `branch "${branch.slice(0, 70)}..." must opt out of dark surfaces`).toContain(OPT_OUT);
      }
    }
  });

  it('marks the panels that are dark in both themes', () => {
    // The arcade hub is no longer dark in both themes: it is printed on the
    // games family's paper sheet and re-inks with the theme, so it needs no
    // opt-out. The chest room and the Cosmo guide still do.
    const surfaces = [
      ['../components/rewards/MysteryChestRoom.tsx', 'max-w-4xl px-4 py-8 flex flex-col items-center'],
      ['../components/cosmo/Cosmo3DGuide.tsx', 'rounded-3xl border border-[#2AC3BB]/40 bg-gradient-to-r'],
    ] as const;

    for (const [path, marker] of surfaces) {
      const source = readSource(path);
      const line = source.split('\n').find((row) => row.includes(marker));
      expect(line, `${path} should still carry "${marker}"`).toBeTruthy();
      expect(line, `${path} should mark itself as a dark surface`).toContain('qs-dark-surface');
    }
  });
});
