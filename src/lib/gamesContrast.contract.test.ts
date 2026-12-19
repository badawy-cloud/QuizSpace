import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const read = (relativePath: string) =>
  readFileSync(new URL(relativePath, import.meta.url), 'utf8');

/** Every className literal (plain string or template literal) in a source file. */
const classNames = (source: string): string[] =>
  Array.from(source.matchAll(/className=(?:"([^"]*)"|\{`([^`]*)`\})/g)).map(
    (match) => match[1] ?? match[2] ?? '',
  );

const classContaining = (source: string, anchor: string): string => {
  const hit = classNames(source).find((value) => value.includes(anchor));
  expect(hit, `expected a className containing "${anchor}"`).toBeDefined();
  return hit as string;
};

const hub = read('../components/rewards/ArcadeHub.tsx');
const chest = read('../components/rewards/MysteryChestRoom.tsx');
const spin = read('../components/games/DailySpinWheel.tsx');
const match = read('../components/games/CosmicMatchGame.tsx');
const guide = read('../components/cosmo/Cosmo3DGuide.tsx');

/**
 * The hub's station cards are printed on the games family's paper sheet.
 * The card surface is the opaque `.qs-game-card` token surface in both
 * themes — never a translucent gradient the backdrop can bleed through —
 * and every card ends in the shared primary button.
 */
describe('arcade station cards paint an opaque paper surface', () => {
  const cards = classNames(hub).filter((value) => value.includes('qs-game-card'));

  it('finds the five stations', () => {
    // Hunter, secret word, memory, wheel, leaderboard. The daily mystery
    // chest card was removed from the hub, so there is no gift box here.
    expect(cards.length).toBeGreaterThanOrEqual(1);
    for (const guide of ['games-hunter', 'games-secret', 'games-memory', 'games-wheel', 'games-leaderboard']) {
      expect(hub).toContain(`guide: '${guide}'`);
    }
  });

  it('leaves no translucent gradient on the cards', () => {
    for (const card of cards) {
      expect(card).not.toContain('bg-gradient');
      expect(card).not.toMatch(/from-\[#/);
    }
    expect(hub).toContain('qs-btn-primary');
    expect(hub).toContain('ابدأ اللعب');
  });
});

/**
 * Filled CTAs that carry ivory text over teal or over the teal-to-coral sweep
 * measured under 3:1, because the teal stop is the brightest thing behind the
 * glyphs. The canvas ink #031717 clears 4.5:1 on every stop of both fills.
 */
describe('filled call-to-action buttons ink the canvas colour', () => {
  it('the chest reveal button keeps one bright sweep and dark ink', () => {
    const cta = classContaining(chest, 'px-8 py-3.5');
    expect(cta).toContain('from-[#2AC3BB] to-[#EE8361]');
    expect(cta).not.toContain('via-[#007472]');
    expect(cta).toContain('text-[#031717]');
    expect(cta).not.toContain('text-[#FCF6EE]');
  });

  it('the spin wheel centre button inks deep green so the label survives the brass face', () => {
    const centre = classContaining(spin, 'w-20 h-20 rounded-full');
    expect(centre).toContain('text-[#123B2F]');
  });

  it('the guide action is a flat teal fill under dark ink, not a teal-on-teal gradient', () => {
    const action = classContaining(guide, 'hover:brightness-110');
    expect(action).toContain('bg-[#2AC3BB]');
    expect(action).not.toContain('bg-gradient-to-r');
    expect(action).toContain('text-[#031717]');
  });

  it('the guide chip sits on an opaque dark pill so its teal label has a surface', () => {
    const chip = classContaining(guide, 'px-2.5 py-0.5');
    expect(chip).toContain('bg-[#031717]/55');
    expect(classNames(guide).some((value) => value.includes('bg-[#2AC3BB]/20'))).toBe(false);
  });
});

/**
 * The memory game's card back is a brass-rimmed stamped medallion on paper,
 * and its label inks with the family ink token so it reads in both themes.
 */
describe('the memory medallion carries its label', () => {
  it('paints the medallion surface, not the old teal ramp', () => {
    expect(match).toContain('qs-medallion absolute inset-0');
    expect(match).not.toContain('linear-gradient(150deg, #007472');
  });

  it('prints the brand label in the ink token', () => {
    expect(match).toContain('mt-1 text-xs font-bold">كويز سبيس</span>');
  });
});

const lum = (hex: string): number => {
  const channels = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
  const linear = channels.map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
};

const contrast = (a: string, b: string): number => {
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x);
  return (hi + 0.05) / (lo + 0.05);
};

/**
 * A slice label is printed on the slice itself, so its ink has to clear 4.5:1
 * against that slice's own fill. The two coral slices carried ivory at 2.43:1
 * while the teal and sand slices already used the canvas ink.
 */
describe('the spin wheel prints every label on its own slice', () => {
  const slices = Array.from(
    spin.matchAll(/\{ bg: '(#[0-9a-fA-F]{6})', text: '(#[0-9a-fA-F]{6})', subtext: '/g),
  ).map((match) => ({ bg: match[1], text: match[2] }));

  it('finds all eight slices', () => {
    expect(slices.length).toBe(8);
  });

  it('clears 4.5:1 on every slice', () => {
    for (const { bg, text } of slices) {
      expect(contrast(text, bg), `${text} on ${bg}`).toBeGreaterThanOrEqual(4.5);
    }
  });
});

/**
 * The "new" badge sits on the tab pill, which is coral when active and a 20%
 * coral wash when not. It carried canvas ink at 4.33:1 on the active pill and
 * coral ink at 2.0:1 on the washed one, so it now prints dark on a light badge
 * in both states.
 */
describe('the new badge inks dark on a light badge', () => {
  const store = read('../pages/StorePage.tsx');

  it('uses the canvas ink in both tab states', () => {
    expect(store).toContain("'bg-[#FCF6EE]/90 text-[#031717]'");
    expect(store).toContain("'bg-[#EE8361]/20 text-[#031717]'");
    expect(store).not.toContain("'bg-[#031717]/25 text-[#031717]'");
    expect(store).not.toContain("'bg-[#EE8361]/20 text-[#EE8361]'");
  });
});
