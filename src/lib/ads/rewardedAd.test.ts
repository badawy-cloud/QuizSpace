import { describe, expect, it } from 'vitest';
import { resolveAdProvider, showStageBreakAd, stubAdProvider, type RewardedAdProvider } from './rewardedAd';

// With no ad account there is no provider, and that must never block or break a
// stage break: the stub answers "no provider" and play carries on.

describe('the ad seam', () => {
  it('reports that nothing is configured, and resolves instead of waiting', async () => {
    expect(stubAdProvider.isConfigured()).toBe(false);
    await expect(showStageBreakAd(stubAdProvider)).resolves.toBe('no_provider');
    await expect(showStageBreakAd(resolveAdProvider())).resolves.toBe('no_provider');
  });

  it('treats a provider that throws as no ad, not as a failure the game sees', async () => {
    const broken: RewardedAdProvider = {
      id: 'broken',
      isConfigured: () => true,
      showRewardedAd: async () => {
        throw new Error('no fill');
      },
    };
    await expect(showStageBreakAd(broken)).resolves.toBe('failed');
  });

  it('passes through what a working provider reports', async () => {
    const working: RewardedAdProvider = {
      id: 'test',
      isConfigured: () => true,
      showRewardedAd: async () => 'shown',
    };
    await expect(showStageBreakAd(working)).resolves.toBe('shown');
  });
});
