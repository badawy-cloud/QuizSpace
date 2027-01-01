// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({ rpc: vi.fn() }));

vi.mock('./supabaseClient', () => ({
  isSupabaseConfigured: true,
  supabase: { rpc: mocks.rpc },
}));

import {
  claimGamePlay,
  startGameSession,
  fetchGameAllowance,
  isUnlimitedLevelGame,
  playRefusalNote,
  UNLIMITED_LEVEL_GAMES,
} from './miniGamesServer';

describe('mini game plays are the server\'s', () => {
  beforeEach(() => {
    mocks.rpc.mockReset();
    window.localStorage.clear();
  });

  it('sends only the score and reads back what the database paid', async () => {
    mocks.rpc.mockResolvedValue({
      data: {
        ok: true,
        score: 400,
        coins_awarded: 100,
        xp_awarded: 160,
        coins: 110,
        points: 1176,
        level: 3,
        xp: 11420,
        allowance: { unlimited: true, remainingPlays: -1, maxDailyPlays: -1, playsToday: 4, canPlay: true },
      },
      error: null,
    });

    const outcome = await claimGamePlay('secret_word', 400.4);

    expect(mocks.rpc).toHaveBeenCalledWith('claim_mini_game_play', {
      p_game: 'secret_word',
      p_score: 400,
      p_client_event_key: expect.stringMatching(/^off-/),
      p_session_id: null,
    });
    expect(outcome).toMatchObject({
      ok: true,
      coinsAwarded: 100,
      xpAwarded: 160,
      coins: 110,
      xp: 11420,
      allowance: { unlimited: true, remainingPlays: -1, maxDailyPlays: -1, playsToday: 4, canPlay: true },
    });
  });

  it('reports a pre-migration daily-limit refusal without presenting a cap as the rule', async () => {
    mocks.rpc.mockResolvedValue({
      data: { ok: false, reason: 'daily_limit', allowance: { remainingPlays: 0, maxDailyPlays: 3, canPlay: false } },
      error: null,
    });

    const outcome = await claimGamePlay('cosmic_match', 500);

    expect(outcome.ok).toBe(false);
    expect(outcome.reason).toBe('daily_limit');
    expect(outcome.coinsAwarded).toBe(0);
    expect(outcome.allowance?.remainingPlays).toBe(0);
    // Level games are unlimited: the note says the payout could not be made
    // and play stays open, never «خلصت محاولات النهارده».
    const note = playRefusalNote(outcome.reason);
    expect(note).toBe('تعذر صرف مكافأة الجولة دي دلوقتي، وتقدر تلعب تاني على طول.');
    expect(note).not.toContain('محاولات');
  });

  it('keeps every level game unlimited and the one-shot wheel out of the set', () => {
    for (const game of ['secret_word', 'cosmic_match', 'word_hunter', 'missing_letters', 'sequence_challenge']) {
      expect(isUnlimitedLevelGame(game)).toBe(true);
    }
    expect(isUnlimitedLevelGame('spin_wheel')).toBe(false);
    expect(UNLIMITED_LEVEL_GAMES.has('spin_wheel')).toBe(false);
  });

  it('a failed call queues the run under the same idempotency key', async () => {
    // First send dies on the road; the outbox retry must present the
    // very key the first attempt used, so if that attempt had in fact
    // landed and paid, the server answers duplicate instead of paying
    // the run twice.
    mocks.rpc
      .mockResolvedValueOnce({ data: null, error: { message: 'boom', code: '500' } })
      .mockResolvedValue({
        data: { ok: true, duplicate: true, coins_awarded: 25, xp_awarded: 40, coins: 125, points: 0, level: 1, xp: 0, allowance: null },
        error: null,
      });

    const outcome = await claimGamePlay('secret_word', 100);

    expect(outcome.ok).toBe(false);
    expect(outcome.reason).toBe('queued_offline');
    expect(outcome.coins).toBe(0);
    // The enqueue-triggered flush retries in the background.
    await vi.waitFor(() => expect(mocks.rpc).toHaveBeenCalledTimes(2));
    const firstKey = mocks.rpc.mock.calls[0][1].p_client_event_key;
    const retryKey = mocks.rpc.mock.calls[1][1].p_client_event_key;
    expect(firstKey).toMatch(/^off-/);
    expect(retryKey).toBe(firstKey);
  });

  it('never asks the server for a level game allowance', async () => {
    await expect(fetchGameAllowance('cosmic_match')).resolves.toBeNull();
    await expect(fetchGameAllowance('word_hunter')).resolves.toBeNull();
    await expect(fetchGameAllowance('secret_word')).resolves.toBeNull();
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it('still reads the allowance for a one-shot game out of the server map', async () => {
    mocks.rpc.mockResolvedValue({
      data: { spin_wheel: { remainingPlays: 1, maxDailyPlays: 1, canPlay: true } },
      error: null,
    });

    await expect(fetchGameAllowance('spin_wheel')).resolves.toEqual({
      remainingPlays: 1,
      maxDailyPlays: 1,
      canPlay: true,
    });
  });
  it('starts a server session at run start and sends it with the claim', async () => {
    mocks.rpc
      .mockResolvedValueOnce({
        data: { ok: true, session_id: '11111111-2222-3333-4444-555555555555' },
        error: null,
      })
      .mockResolvedValueOnce({
        data: { ok: true, coins_awarded: 25, xp_awarded: 40, coins: 125, points: 0, level: 1, xp: 0, allowance: null },
        error: null,
      });

    await startGameSession('cosmic_match');
    const outcome = await claimGamePlay('cosmic_match', 100);

    expect(mocks.rpc).toHaveBeenNthCalledWith(1, 'start_mini_game_session', {
      p_game: 'cosmic_match',
    });
    expect(mocks.rpc).toHaveBeenNthCalledWith(2, 'claim_mini_game_play', {
      p_game: 'cosmic_match',
      p_score: 100,
      p_client_event_key: expect.stringMatching(/^off-/),
      p_session_id: '11111111-2222-3333-4444-555555555555',
    });
    expect(outcome.ok).toBe(true);
  });

  it('maps a no-session refusal to honest Arabic copy', async () => {
    mocks.rpc.mockResolvedValue({
      data: { ok: false, reason: 'no_session', allowance: null },
      error: null,
    });

    const outcome = await claimGamePlay('word_hunter', 1600);

    expect(outcome.ok).toBe(false);
    expect(outcome.reason).toBe('no_session');
    expect(playRefusalNote(outcome.reason)).toContain('النت شغال');
  });
});
