import { describe, expect, it } from 'vitest';
import { SECRET_WORD_THEMES, themeById, themeForLevel, themesReleasedBy } from './gameLevels';
import { answersFor } from '../lib/secretWordGrid';

describe('level table', () => {
  it('keeps a row hidden until its Monday', () => {
    const released = themesReleasedBy(SECRET_WORD_THEMES, '2026-12-09').map((t) => t.id);
    expect(released).not.toContain('space');
    expect(themesReleasedBy(SECRET_WORD_THEMES, '2026-12-14').map((t) => t.id)).toContain('space');
  });

  it('cycles levels through what is released, and picks up a new row by itself', () => {
    const before = new Set(
      Array.from({ length: 8 }, (_, i) => themeForLevel(SECRET_WORD_THEMES, i, '2026-12-09').id),
    );
    const after = new Set(
      Array.from({ length: 8 }, (_, i) => themeForLevel(SECRET_WORD_THEMES, i, '2026-12-14').id),
    );
    expect(before.size).toBe(themesReleasedBy(SECRET_WORD_THEMES, '2026-12-09').length);
    expect(after.has('space')).toBe(true);
    expect(after.size).toBe(before.size + 1);
  });

  it('gives every row the fields a level needs', () => {
    for (const theme of SECRET_WORD_THEMES) {
      expect(theme.palette.blobs).toHaveLength(3);
      expect(theme.releaseWeek).toMatch(/^\d{4}-\d{2}-\d{2}$/);
      expect(theme.words?.length ?? 0).toBeGreaterThan(6);
      expect(theme.secrets?.length ?? 0).toBeGreaterThan(0);
      // كلمة السر asks for words out of the same row, each with its own clue.
      expect(answersFor(theme).length).toBeGreaterThanOrEqual(10);
    }
  });

  it('gives the engine the row the level runs on', () => {
    const theme = themeById(SECRET_WORD_THEMES, 'animals');
    expect(theme).toBeTruthy();
    expect(themeForLevel(SECRET_WORD_THEMES, 1, '2026-12-09').id).toBe(theme!.id);
  });
});
