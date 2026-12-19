import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

// The box's reveal was destroyed on the live site: the claim refreshes the profile, the refresh
// swaps the shell for the loading or error screen, and the reveal went with the shell. These are
// the contracts that keep it alive and make the cards come out of the box.
const read = (path: string) => readFileSync(join(process.cwd(), path), 'utf8');

describe('the daily box reveal', () => {
  it('is mounted by the app above the bootstrap switch, not by the corner widget', () => {
    const app = read('src/App.tsx');
    expect(app).toContain("import { DailyBoxReveal } from './components/rewards/DailyBoxReveal';");
    expect(app).toContain('{boxReveal && (');
    const widget = read('src/components/rewards/DailyBoxWidget.tsx');
    expect(widget).not.toContain('<DailyBoxReveal');
  });

  it('outranks the bootstrap loader, so a profile refresh cannot paint over it', () => {
    const reveal = read('src/components/rewards/DailyBoxReveal.tsx');
    expect(reveal).toContain('z-[10000]');
  });

  it('keeps the item name to one truncated line, so a long name cannot be cut in half', () => {
    const reveal = read('src/components/rewards/DailyBoxReveal.tsx');
    // The card is 116x150 and the row is rotated up to 11 degrees. A two-line label fell off the
    // bottom edge and cut glyphs in half, which reads as a broken card rather than a short one.
    expect(reveal).toContain('data-testid="box-gift-card-label"');
    expect(reveal).toMatch(/className="w-full truncate text-center/);
    expect(reveal).not.toContain('line-clamp-2 text-center');
  });

  it('brings the cards out of the box in 3D, staggered, instead of dropping them in a row', () => {
    const reveal = read('src/components/rewards/DailyBoxReveal.tsx');
    expect(reveal).toContain('data-testid="box-gift-card-slot"');
    expect(reveal).toMatch(/z: -300/);
    expect(reveal).toMatch(/rotateY: 46/);
    expect(reveal).toMatch(/scale: 0\.32/);
    expect(reveal).toContain('back.out');
    expect(reveal).toMatch(/index \* 0\.14/);
  });

  it('keeps the schedule off the dim while the cards are out, and keeps the close hint', () => {
    const reveal = read('src/components/rewards/DailyBoxReveal.tsx');
    expect(reveal).not.toContain("(phase === 'refused' || phase === 'opening') && countdown");
    expect(reveal).toContain("{phase === 'refused' && countdown && (");
    expect(reveal).toContain('Tap anywhere to close');
  });
});
