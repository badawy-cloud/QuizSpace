/**
 * The seam an ad provider plugs into.
 *
 * The owner has not given an ad account yet, so the only provider here is a
 * stub: it reports that no provider is configured and the game carries on
 * instantly. A real provider is one object implementing this interface, chosen
 * in `resolveAdProvider`, and nothing else in the game changes.
 *
 * Two rules hold whichever provider is installed:
 *  - an ad never blocks play: every path resolves, and a provider that throws
 *    or hangs is treated as "no ad";
 *  - an ad pays nothing: it is pacing between stages, not a currency.
 */

export type AdOutcome =
  /** The provider played a full ad. */
  | 'shown'
  /** No provider is configured, so nothing played and play continues. */
  | 'no_provider'
  /** The provider started but the member closed it early. */
  | 'skipped'
  /** The provider errored or timed out. Play continues either way. */
  | 'failed';

export interface RewardedAdProvider {
  /** A stable id, for logging which provider played. */
  id: string;
  /** Whether this provider can actually play an ad right now. */
  isConfigured(): boolean;
  /** Plays one ad and resolves with what happened. Must never throw. */
  showRewardedAd(): Promise<AdOutcome>;
}

/** The provider in place until the owner has an ad account. */
export const stubAdProvider: RewardedAdProvider = {
  id: 'stub',
  isConfigured: () => false,
  showRewardedAd: async () => 'no_provider',
};

/** How long an ad may take before the game stops waiting for it. */
export const AD_TIMEOUT_MS = 45000;

/** The provider this build uses. Swap this one line when an account arrives. */
export function resolveAdProvider(): RewardedAdProvider {
  return stubAdProvider;
}

/**
 * Plays one ad between stages. Resolves with an outcome, never rejects, and
 * gives up after `AD_TIMEOUT_MS` so a stuck provider cannot hold the game.
 */
export async function showStageBreakAd(provider: RewardedAdProvider = resolveAdProvider()): Promise<AdOutcome> {
  try {
    if (!provider.isConfigured()) return 'no_provider';
    const played = await Promise.race<AdOutcome>([
      provider.showRewardedAd().catch(() => 'failed' as AdOutcome),
      new Promise<AdOutcome>((resolve) => setTimeout(() => resolve('failed'), AD_TIMEOUT_MS)),
    ]);
    return played;
  } catch {
    return 'failed';
  }
}
