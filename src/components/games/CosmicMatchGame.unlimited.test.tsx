// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';

// Level games are unlimited (Youssef, 2026-12-13): playable and paying all
// the time. This replaces the old allowance-tile test — there is no attempts
// number to read, verify or run out of, and every win claims its reward.

const { claimGamePlay, fetchGameAllowance, awardGameStars } = vi.hoisted(() => ({
  claimGamePlay: vi.fn(),
  fetchGameAllowance: vi.fn(),
  awardGameStars: vi.fn(),
}));

vi.mock('../../lib/miniGamesServer', () => ({
  claimGamePlay,
  fetchGameAllowance,
  // The exact refusal copy is pinned in miniGamesServer.test.ts; here a
  // sentinel proves the note is shown without re-typing the words.
  playRefusalNote: (reason: string | null) => (reason ? `NOTE:${reason}` : null),
}));

vi.mock('../../lib/db', () => ({ awardGameStars }));

vi.mock('../../lib/miniGamesEngine', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../../lib/miniGamesEngine')>();
  // A fixed deck, pairs side by side, so a win is twelve known taps.
  const deck = actual.MEMORY_CARD_PAIRS.flatMap((pair) => [
    { id: `${pair.pairId}-a`, pairId: pair.pairId, label: pair.label, icon: pair.icon, matched: false },
    { id: `${pair.pairId}-b`, pairId: pair.pairId, label: pair.label, icon: pair.icon, matched: false },
  ]);
  return { ...actual, generateMemoryCards: () => deck.map((card) => ({ ...card })) };
});

import { CosmicMatchGame } from './CosmicMatchGame';

afterEach(() => {
  cleanup();
  claimGamePlay.mockReset();
  fetchGameAllowance.mockReset();
  awardGameStars.mockReset();
});

function winBoard() {
  const board = screen.getByTestId('cm-board');
  for (let index = 0; index < 12; index += 1) {
    fireEvent.click(board.children[index]);
  }
}

describe('الذاكرة الفضائية plays and pays without a daily cap', () => {
  it('shows no attempts tile, asks for no allowance, and claims every win', async () => {
    claimGamePlay
      .mockResolvedValueOnce({
        ok: true, reason: null, coinsAwarded: 100, xpAwarded: 160,
        allowance: { remainingPlays: 2, maxDailyPlays: 3, canPlay: true },
      })
      // The lifted server's unlimited shape: remaining/max at -1, the real
      // count in playsToday, and the star key follows it.
      .mockResolvedValueOnce({
        ok: true, reason: null, coinsAwarded: 100, xpAwarded: 160,
        allowance: { unlimited: true, remainingPlays: -1, maxDailyPlays: -1, playsToday: 2, canPlay: true },
      })
      // A server that has not applied the lifting migration yet refuses the
      // coins; the run still ends, the note shows, and stars still land.
      .mockResolvedValueOnce({
        ok: false, reason: 'daily_limit', coinsAwarded: 0, xpAwarded: 0,
        allowance: { remainingPlays: 0, maxDailyPlays: 3, canPlay: false },
      });
    awardGameStars.mockResolvedValue({ starsAwarded: 3, totalStars: 3 });

    const { container } = render(<CosmicMatchGame userId="unlimited-player" />);

    expect(container.textContent).not.toContain('محاولات');
    expect(container.textContent).not.toContain('جارٍ التحقق');
    expect(screen.queryByTestId('cm-allowance-unread')).toBeNull();
    expect(screen.queryByTestId('cm-attempts')).toBeNull();
    expect(fetchGameAllowance).not.toHaveBeenCalled();

    const start = screen.getByTestId('qs-start-button');
    expect((start as HTMLButtonElement).disabled).toBe(false);
    fireEvent.click(start);

    for (let win = 1; win <= 3; win += 1) {
      winBoard();
      await waitFor(() => expect(claimGamePlay).toHaveBeenCalledTimes(win));
      await waitFor(() => expect(awardGameStars).toHaveBeenCalledTimes(win));
      // Stars keyed by play count, advancing every win, cap or no cap.
      expect(awardGameStars.mock.calls[win - 1][0]).toBe('cosmic_match');
      expect(awardGameStars.mock.calls[win - 1][1]).toBe(win);
      expect(container.textContent).not.toContain('محاولات');
      if (win < 3) {
        fireEvent.click(screen.getByText('العب مرة أخرى'));
      }
    }

    expect(claimGamePlay.mock.calls.every((call) => call[0] === 'cosmic_match')).toBe(true);
    expect(screen.getByText('NOTE:daily_limit')).toBeTruthy();
    // Even after the refusal, playing again stays open.
    expect((screen.getByText('العب مرة أخرى') as HTMLButtonElement).disabled).toBe(false);
  }, 20000);
});
