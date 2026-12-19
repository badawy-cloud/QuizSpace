// @vitest-environment jsdom
import React from 'react';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('canvas-confetti', () => ({ default: () => {} }));
vi.mock('gsap', () => {
  const chain: any = new Proxy(() => chain, { get: () => chain });
  return { default: chain, gsap: chain };
});
vi.mock('../../lib/sound', () => ({ playNotificationSound: () => {} }));

const cache = vi.hoisted(() => ({ value: null as null | Record<string, unknown> }));

const server = vi.hoisted(() => ({
  fetchSecretWordProgress: vi.fn(),
  clearSecretWordStage: vi.fn(),
  acknowledgeSecretWordAd: vi.fn(),
  cachedSecretWordProgress: () => cache.value,
  rememberSecretWordProgress: (progress: Record<string, unknown> | null) => {
    if (progress) cache.value = progress;
  },
  prefetchSecretWordProgress: (...args: unknown[]) => server.fetchSecretWordProgress(...args),
}));

vi.mock('../../lib/secretWordProgress', () => server);
vi.mock('../../lib/ads/rewardedAd', () => ({
  resolveAdProvider: () => ({ id: 'stub', isConfigured: () => false, showRewardedAd: async () => 'no_provider' }),
  showStageBreakAd: async () => 'no_provider',
}));

import { SecretWordGame } from './SecretWordGame';

const PROGRESS = {
  cleared: [
    { stage: 1, stars: 3, clearedAt: null },
    { stage: 2, stars: 2, clearedAt: null },
    { stage: 3, stars: 3, clearedAt: null },
    { stage: 4, stars: 3, clearedAt: null },
    { stage: 5, stars: 2, clearedAt: null },
    { stage: 6, stars: 3, clearedAt: null },
  ],
  highestCleared: 6,
  nextStage: 7,
  stagesSinceAd: 2,
  totalStars: 16,
};

describe('the ladder read guards the card', () => {
  beforeEach(() => {
    cache.value = null;
    server.fetchSecretWordProgress.mockReset();
    server.clearSecretWordStage.mockReset();
    server.acknowledgeSecretWordAd.mockReset();
  });
  afterEach(() => cleanup());

  it('never paints the fallback ladder while the read is in flight', async () => {
    server.fetchSecretWordProgress.mockReturnValue(new Promise(() => {}));
    render(<SecretWordGame userId="player-1" />);

    expect(screen.getByTestId('sw-ladder-loading')).toBeTruthy();
    expect(screen.getByTestId('sw-stage-line-pending')).toBeTruthy();
    expect(screen.getByTestId('sw-ladder-body').className).toContain('hidden');
    // The stage-1 fallback is a real stage with a real number: it must not appear.
    expect(screen.getByTestId('sw-stage-line').textContent).not.toContain('المرحلة');
    expect(document.body.textContent).not.toContain('خلّصت');
  });

  it('paints the ladder the page already read before the refresh answers', async () => {
    cache.value = PROGRESS;
    server.fetchSecretWordProgress.mockReturnValue(new Promise(() => {}));
    render(<SecretWordGame userId="player-1" />);

    // No skeleton and no fallback: the card opens on the member's real stage at once.
    expect(screen.queryByTestId('sw-ladder-loading')).toBeNull();
    expect(screen.getByTestId('secret-word-game').dataset.stage).toBe('7');
    expect(screen.getByTestId('sw-stage-line').textContent).toContain('المرحلة 7');
    expect(screen.getByTestId('sw-cleared').textContent).toContain('6 من 30');
  });

  it('says the read failed and offers a retry instead of showing stage one', async () => {
    server.fetchSecretWordProgress.mockResolvedValueOnce(null).mockResolvedValueOnce(PROGRESS);
    render(<SecretWordGame userId="player-1" />);

    await waitFor(() => expect(screen.getByTestId('sw-ladder-failed')).toBeTruthy());
    // The footer must not print a count it did not read: «خلصت 0 من 30» reads as wiped progress.
    expect(screen.getByTestId('sw-cleared').textContent).toContain('—');
    expect(screen.getByTestId('sw-cleared').textContent).not.toContain('0 من');
    expect(screen.getByTestId('sw-ladder-failed-text').textContent).toContain('مقدرناش نقرا تقدمك');
    expect(screen.getByTestId('sw-ladder-body').className).toContain('hidden');

    fireEvent.click(screen.getByTestId('sw-ladder-retry'));

    await waitFor(() => expect(screen.getByTestId('secret-word-game').dataset.stage).toBe('7'));
    expect(screen.getByTestId('sw-ladder-body').className).not.toContain('hidden');
    expect(screen.getByTestId('sw-stage-line').textContent).toContain('المرحلة 7');
  });
});
