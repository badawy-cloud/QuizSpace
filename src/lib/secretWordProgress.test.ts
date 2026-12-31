import { beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({ rpc: vi.fn(), invalidate: vi.fn() }));

vi.mock('./supabaseClient', () => ({ supabase: { rpc: mocks.rpc }, isSupabaseConfigured: true }));
vi.mock('./db', () => ({ invalidateProfileStats: mocks.invalidate }));

import {
  acknowledgeSecretWordAd,
  clearSecretWordStage,
  fetchSecretWordProgress,
  readProgress,
} from './secretWordProgress';

const PROGRESS = {
  cleared: [
    { stage: 1, stars: 3, cleared_at: '2026-12-11T10:00:00Z' },
    { stage: 2, stars: 2, cleared_at: '2026-12-11T10:04:00Z' },
  ],
  highest_cleared: 2,
  next_stage: 3,
  stages_since_ad: 2,
  total_stars: 11,
};

describe('a member\'s place in the ladder', () => {
  beforeEach(() => {
    mocks.rpc.mockReset();
    mocks.invalidate.mockReset();
  });

  it('reads the cleared stages, the next one and the ad countdown from the account', async () => {
    mocks.rpc.mockResolvedValue({ data: PROGRESS, error: null });
    const progress = await fetchSecretWordProgress();
    expect(mocks.rpc).toHaveBeenCalledWith('secret_word_progress');
    expect(progress).toMatchObject({ highestCleared: 2, nextStage: 3, stagesSinceAd: 2, totalStars: 11 });
    expect(progress?.cleared.map((entry) => entry.stage)).toEqual([1, 2]);
  });

  it('sends the stage, the score and the stars, and reads back what the database paid', async () => {
    mocks.rpc.mockResolvedValue({
      data: { ok: true, stage: 3, already_cleared: false, coins_awarded: 62, xp_awarded: 99, stars_awarded: 3, progress: PROGRESS },
      error: null,
    });
    const outcome = await clearSecretWordStage(3, 248.4, 0, 0);
    expect(mocks.rpc).toHaveBeenCalledWith('secret_word_clear_stage', {
      p_stage: 3,
      p_score: 248,
      p_hints: 0,
      p_wrong: 0,
      p_client_event_key: expect.stringMatching(/^off-/),
    });
    expect(outcome).toMatchObject({ ok: true, coinsAwarded: 62, xpAwarded: 99, starsAwarded: 3 });
    expect(outcome.progress?.nextStage).toBe(3);
    // The clear moved the balance, so the cached profile is dropped.
    expect(mocks.invalidate).toHaveBeenCalled();
  });

  it('reports a locked stage as a refusal, never as a prize', async () => {
    mocks.rpc.mockResolvedValue({ data: { ok: false, reason: 'locked' }, error: null });
    const outcome = await clearSecretWordStage(9, 300, 0, 0);
    expect(outcome.ok).toBe(false);
    expect(outcome.reason).toBe('locked');
    expect(outcome.coinsAwarded).toBe(0);
    expect(mocks.invalidate).not.toHaveBeenCalled();
  });

  it('treats a missing function or a lost answer as unavailable, and claims nothing', async () => {
    mocks.rpc.mockResolvedValue({ data: null, error: { code: 'PGRST202', message: 'missing' } });
    const outcome = await clearSecretWordStage(1, 200, 0, 0);
    expect(outcome).toMatchObject({ ok: false, reason: 'unavailable', coinsAwarded: 0 });
  });

  it('sends how the stage was played, not a star count to trust', async () => {
    mocks.rpc.mockResolvedValue({ data: { ok: true, stage: 4, already_cleared: false, coins_awarded: 10, xp_awarded: 15, stars_awarded: 1, progress: PROGRESS }, error: null });
    await clearSecretWordStage(4, 120, 1, 2);
    expect(mocks.rpc).toHaveBeenCalledWith('secret_word_clear_stage', {
      p_stage: 4,
      p_score: 120,
      p_hints: 1,
      p_wrong: 2,
      p_client_event_key: expect.stringMatching(/^off-/),
    });
  });

  it('presents the same key on a retry and reads the original result back', async () => {
    mocks.rpc.mockResolvedValue({
      data: { ok: true, stage: 3, already_cleared: true, duplicate: true, coins_awarded: 62, xp_awarded: 99, stars_awarded: 3, progress: PROGRESS },
      error: null,
    });
    const outcome = await clearSecretWordStage(3, 248, 0, 0, { clientEventKey: 'off-clear-1' });
    expect(mocks.rpc).toHaveBeenCalledWith('secret_word_clear_stage', {
      p_stage: 3,
      p_score: 248,
      p_hints: 0,
      p_wrong: 0,
      p_client_event_key: 'off-clear-1',
    });
    expect(outcome).toMatchObject({ ok: true, duplicate: true, coinsAwarded: 62, starsAwarded: 3 });
  });

  it('moves the ad cursor and returns the fresh countdown', async () => {
    mocks.rpc.mockResolvedValue({ data: { ...PROGRESS, stages_since_ad: 0 }, error: null });
    const progress = await acknowledgeSecretWordAd(2);
    expect(mocks.rpc).toHaveBeenCalledWith('secret_word_ack_ad', { p_stage: 2 });
    expect(progress?.stagesSinceAd).toBe(0);
  });

  it('fills in the highest cleared and the next stage when the payload leaves them out', () => {
    const progress = readProgress({ cleared: [{ stage: 4, stars: 1 }] });
    expect(progress).toMatchObject({ highestCleared: 4, nextStage: 5 });
  });
});
