import { describe, expect, it } from 'vitest';
import { SURFACES, surfaceVars } from './secretWordSurface';
import { WORD_SURFACE, type WordTheme } from './secretWordColors';
import { contrastRatio } from './colorContrast';

// The dark board is a sheet lying in the dark room, not a hole in it: it has to
// be visible against the page, its letters have to read on it, and every surface
// the game paints, the slots, the tray, the clue, the stage list and the victory
// panel, has to hold the same floors as the paper board does.

const THEMES: WordTheme[] = ['light', 'dark'];

describe('the game surfaces', () => {
  it('holds the text floors on the cards, in both themes', () => {
    for (const theme of THEMES) {
      const s = SURFACES[theme];
      expect(contrastRatio(s.text, s.card), `${theme} body text`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.muted, s.card), `${theme} secondary text`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.faint, s.card), `${theme} quiet text`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.text, s.canvas), `${theme} text on the page`).toBeGreaterThanOrEqual(4.5);
    }
  });

  it('lifts the board off the page instead of sinking it in', () => {
    for (const theme of THEMES) {
      const s = SURFACES[theme];
      // The sheet always shows its edge. In the light theme the sheet is white on
      // a pale page, so the edge and the shadow carry the lift; in the dark theme
      // the sheet itself has to stand off the page, or it reads as a hole.
      const sheetAgainstPage = contrastRatio(s.sheet, s.canvas);
      expect(sheetAgainstPage, `${theme} board against the page`).toBeGreaterThanOrEqual(
        theme === 'dark' ? 1.25 : 1.03,
      );
      expect(contrastRatio(s.sheetEdge, s.sheet), `${theme} board edge`).toBeGreaterThanOrEqual(1.15);
      // The letters on the board are the palette's own letter colour.
      expect(contrastRatio(WORD_SURFACE[theme].letter, s.sheet), `${theme} letters on the board`).toBeGreaterThanOrEqual(4.5);
    }
  });

  it('keeps the password slots, the tray and the spare cells readable', () => {
    for (const theme of THEMES) {
      const s = SURFACES[theme];
      expect(contrastRatio(s.slotFilledText, s.slotFilledBg), `${theme} filled slot`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.slotWrongText, s.slotWrongBg), `${theme} wrong slot`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.trayText, s.trayBg), `${theme} tray letter`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.spareText, s.spareBg), `${theme} spare cell`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.toastText, s.toastBg), `${theme} toast`).toBeGreaterThanOrEqual(4.5);
      // An empty slot is a placeholder, so it only has to be visible.
      expect(contrastRatio(s.slotEmptyText, s.slotEmptyBg), `${theme} empty slot`).toBeGreaterThanOrEqual(3);
    }
  });

  it('keeps the stage accent readable as text and as a button, in both themes', () => {
    for (const theme of THEMES) {
      const s = SURFACES[theme];
      expect(contrastRatio(s.accent, s.card), `${theme} accent on a card`).toBeGreaterThanOrEqual(3);
      expect(contrastRatio(s.onAccent, s.accent), `${theme} text on the accent`).toBeGreaterThanOrEqual(4.5);
      expect(contrastRatio(s.star, s.canvas), `${theme} stars`).toBeGreaterThanOrEqual(3);
      expect(contrastRatio(s.coin, s.card), `${theme} coins`).toBeGreaterThanOrEqual(4.5);
    }
  });

  it('hands the component one variable per token', () => {
    const vars = surfaceVars('dark');
    expect(vars['--sw-card']).toBe(SURFACES.dark.card);
    expect(vars['--sw-sheet-edge']).toBe(SURFACES.dark.sheetEdge);
    expect(vars['--sw-slot-wrong-bg']).toBe(SURFACES.dark.slotWrongBg);
    expect(Object.keys(vars)).toHaveLength(Object.keys(SURFACES.dark).length);
  });
});
