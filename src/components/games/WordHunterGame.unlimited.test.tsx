// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';

// Level games are unlimited (Youssef, 2026-12-13): صياد الكلمات shows no
// «محاولات اليوم» stat, reads no allowance, and its start button is never
// gated by one.

const { claimGamePlay, fetchGameAllowance, getGameProgress } = vi.hoisted(() => ({
  claimGamePlay: vi.fn(),
  fetchGameAllowance: vi.fn(),
  getGameProgress: vi.fn(),
}));

vi.mock('../../lib/miniGamesServer', () => ({
  claimGamePlay,
  fetchGameAllowance,
  playRefusalNote: () => null,
}));

vi.mock('../../lib/db', () => ({
  awardGameStars: vi.fn(),
  getGameProgress,
}));

import { WordHunterGame } from './WordHunterGame';

afterEach(() => {
  cleanup();
  claimGamePlay.mockReset();
  fetchGameAllowance.mockReset();
  getGameProgress.mockReset();
  window.localStorage.clear();
});

describe('صياد الكلمات starts without a daily cap', () => {
  it('shows no attempts stat and starts on the press', async () => {
    getGameProgress.mockResolvedValue({ clearedLevels: 2, stars: 5 });

    const { container } = render(<WordHunterGame userId="unlimited-player" />);

    expect(container.textContent).not.toContain('محاولات');
    expect(fetchGameAllowance).not.toHaveBeenCalled();

    const start = screen.getByTestId('qs-start-button');
    expect((start as HTMLButtonElement).disabled).toBe(false);
    fireEvent.click(start);

    expect(screen.getByTestId('wh-tiles')).toBeTruthy();
    expect(container.textContent).not.toContain('محاولات');
  });
});
