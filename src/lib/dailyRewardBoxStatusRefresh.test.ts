import { describe, expect, it } from 'vitest';
import { shouldScheduleDailyRewardBoxStatusRefresh } from './dailyRewardBoxStatusRefresh';

describe('daily reward-box status refresh timing', () => {
  it('does not schedule another status read when a box is ready or lacks a server boundary', () => {
    expect(shouldScheduleDailyRewardBoxStatusRefresh(false, 1_000)).toBe(false);
    expect(shouldScheduleDailyRewardBoxStatusRefresh(true, null)).toBe(false);
  });

  it('schedules one future read only for a locked box', () => {
    expect(shouldScheduleDailyRewardBoxStatusRefresh(true, 1_000)).toBe(true);
  });
});
