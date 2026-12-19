import { describe, expect, it } from 'vitest';
import { DAILY_SLOT_BOOTSTRAP_ATTEMPTS, dailySlotBootstrapAction, shouldRecoverStalledDailyQuizRefresh } from './dailyQuizRecovery';

describe('daily quiz stalled-refresh recovery', () => {
  it('reclaims a reserved slot only when it has no payload or generation timestamp', () => {
    expect(shouldRecoverStalledDailyQuizRefresh({
      refreshing: true,
      quizPayload: null,
      refreshedAt: null,
    })).toBe(true);
  });

  it('does not interrupt an active or already prepared quiz', () => {
    expect(shouldRecoverStalledDailyQuizRefresh({
      refreshing: true,
      quizPayload: null,
      refreshedAt: '2026-08-15T00:00:00.000Z',
    })).toBe(false);
    expect(shouldRecoverStalledDailyQuizRefresh({
      refreshing: true,
      quizPayload: { id: 'daily-student-1-42-02' },
      refreshedAt: null,
    })).toBe(false);
  });
});

describe('daily quiz first-visit slot bootstrap', () => {
  it('claims instead of reporting a failure when the account has no slot row yet', () => {
    expect(dailySlotBootstrapAction({ hasSlot: false, emptyResult: true, attempts: 0 })).toBe('claim');
    expect(dailySlotBootstrapAction({ hasSlot: false, emptyResult: true, attempts: 1 })).toBe('claim');
  });

  it('gives up after the bounded attempts so a broken backend is not hammered', () => {
    expect(dailySlotBootstrapAction({ hasSlot: false, emptyResult: true, attempts: DAILY_SLOT_BOOTSTRAP_ATTEMPTS })).toBe('error');
  });

  it('reports a failed read as an error and never claims on it', () => {
    expect(dailySlotBootstrapAction({ hasSlot: false, emptyResult: false, attempts: 0 })).toBe('error');
  });

  it('uses a slot the moment the row exists', () => {
    expect(dailySlotBootstrapAction({ hasSlot: true, emptyResult: false, attempts: 3 })).toBe('use-slot');
  });
});
