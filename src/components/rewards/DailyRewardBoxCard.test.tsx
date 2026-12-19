// @vitest-environment jsdom
import React, { forwardRef, useImperativeHandle, useState } from 'react';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// The home box pays once a day across three rarities. What has to hold: the odds it
// prints are the database's, the prize it shows is the draw's answer, a spent box
// refuses without asking the server, and reduced motion gets the prize and no show.

const claimDailyRewardBox = vi.fn();
const getDailyRewardBoxStatus = vi.fn();
const getDailyRewardBoxOdds = vi.fn();
const syncRewardEntitlements = vi.fn();
const confetti = vi.fn();
const onBalanceChange = vi.fn();

vi.mock('../../lib/db', () => ({
  claimDailyRewardBox: (...args: unknown[]) => claimDailyRewardBox(...args),
  getDailyRewardBoxStatus: (...args: unknown[]) => getDailyRewardBoxStatus(...args),
  getDailyRewardBoxOdds: (...args: unknown[]) => getDailyRewardBoxOdds(...args),
  syncRewardEntitlements: (...args: unknown[]) => syncRewardEntitlements(...args),
}));

vi.mock('canvas-confetti', () => ({ default: (...args: unknown[]) => confetti(...args) }));

vi.mock('gsap', () => ({
  default: {
    to: (_target: unknown, options: { onComplete?: () => void }) => {
      options.onComplete?.();
    },
    set: () => {},
  },
}));

vi.mock('./QuizGiftBox', () => ({
  QuizGiftBox: forwardRef(function FakeGiftBox(props: Record<string, unknown>, ref) {
    const [shown, setShown] = useState(false);
    useImperativeHandle(ref, () => ({
      open: () => {
        (props.onReveal as (() => void) | undefined)?.();
        setShown(true);
      },
      reset: () => {},
    }));
    const open = Boolean(props.open);
    return <div data-testid="gift-box">{open || shown ? (props.children as React.ReactNode) : null}</div>;
  }),
}));

import { DailyRewardBoxCard } from './DailyRewardBoxCard';

const odds = {
  rarities: [
    { rarity: 'ordinary' as const, percent: 70 },
    { rarity: 'gold' as const, percent: 25 },
    { rarity: 'diamond' as const, percent: 5 },
  ],
  prizes: [],
};

const status = (over: Record<string, unknown> = {}) => ({
  claimedToday: false,
  streak: 2,
  nextAvailableAt: new Date(Date.now() + 3_600_000).toISOString(),
  rarity: null,
  prize: null,
  ...over,
});

beforeEach(() => {
  claimDailyRewardBox.mockReset();
  getDailyRewardBoxStatus.mockReset();
  getDailyRewardBoxOdds.mockReset();
  syncRewardEntitlements.mockReset();
  confetti.mockReset();
  onBalanceChange.mockReset();
  getDailyRewardBoxOdds.mockResolvedValue(odds);
  getDailyRewardBoxStatus.mockResolvedValue(status());
  vi.stubGlobal('matchMedia', (query: string) => ({
    matches: false,
    media: query,
    addEventListener: () => {},
    removeEventListener: () => {},
  }));
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe('the home box', () => {
  it('clears what has expired before it reads the state', async () => {
    render(<DailyRewardBoxCard userId="user-1" />);
    await waitFor(() => expect(getDailyRewardBoxStatus).toHaveBeenCalled());
    expect(syncRewardEntitlements).toHaveBeenCalledTimes(1);
  });

  it('prints the odds the database computed, not a number of its own', async () => {
    render(<DailyRewardBoxCard userId="user-1" />);

    await waitFor(() => expect(screen.getByTestId('box-odds-ordinary').textContent).toContain('70%'));
    expect(screen.getByTestId('box-odds-gold').textContent).toContain('25%');
    expect(screen.getByTestId('box-odds-diamond').textContent).toContain('5%');
    expect(getDailyRewardBoxOdds).toHaveBeenCalledTimes(1);
  });

  it('renders nothing for a visitor who is not signed in', () => {
    const { container } = render(<DailyRewardBoxCard userId={null} />);
    expect(container.querySelector('[data-testid="daily-reward-box"]')).toBeNull();
    expect(getDailyRewardBoxOdds).not.toHaveBeenCalled();
  });

  it('shows the prize the draw returned, with its rarity, and refreshes the balance', async () => {
    claimDailyRewardBox.mockResolvedValue({
      claimed: true,
      streak: 3,
      rarity: 'gold',
      prize: { id: 'coins_300', type: 'coins', points: 0, coins: 300, label: 'كيس عملات: 300' },
      nextAvailableAt: new Date(Date.now() + 3_600_000).toISOString(),
    });

    render(<DailyRewardBoxCard userId="user-1" onBalanceChange={onBalanceChange} />);
    await waitFor(() => expect(screen.getByTestId('home-box-odds')).toBeTruthy());

    fireEvent.click(screen.getByText('افتح الصندوق'));

    await waitFor(() => expect(screen.getByTestId('home-box-label').textContent).toContain('كيس عملات: 300'));
    expect(screen.getByTestId('home-box-rarity').textContent).toContain('ذهبي');
    expect(onBalanceChange).toHaveBeenCalledTimes(1);
    // Gold is a burst, so the reveal fired with particles.
    expect(confetti).toHaveBeenCalled();
    // The box turns into a countdown once the day is spent.
    expect(screen.getByTestId('home-box-countdown')).toBeTruthy();
  });

  it('refuses a spent box with the three turns and never asks the server', async () => {
    getDailyRewardBoxStatus.mockResolvedValue(status({ claimedToday: true }));

    render(<DailyRewardBoxCard userId="user-1" />);
    await waitFor(() => expect(screen.getByTestId('home-box-countdown')).toBeTruthy());

    fireEvent.click(screen.getByTestId('home-box-countdown'));

    await waitFor(() => expect(screen.getByTestId('home-box-notice')).toBeTruthy());
    expect(screen.getByTestId('home-box-notice').textContent).toContain('استلمت جائزة النهارده');
    expect(claimDailyRewardBox).not.toHaveBeenCalled();
  });

  it('refuses a claim the server rejects, and still shows the countdown', async () => {
    claimDailyRewardBox.mockResolvedValue({ claimed: false, streak: 3, prize: null });

    render(<DailyRewardBoxCard userId="user-1" />);
    await waitFor(() => expect(screen.getByTestId('home-box-odds')).toBeTruthy());

    fireEvent.click(screen.getByText('افتح الصندوق'));

    await waitFor(() => expect(screen.getByTestId('home-box-notice')).toBeTruthy());
    expect(screen.queryByTestId('home-box-prize')).toBeNull();
    expect(screen.getByTestId('home-box-countdown')).toBeTruthy();
  });

  it('keeps the prize and drops the show when the visitor asked for reduced motion', async () => {
    vi.stubGlobal('matchMedia', (query: string) => ({
      matches: true,
      media: query,
      addEventListener: () => {},
      removeEventListener: () => {},
    }));
    claimDailyRewardBox.mockResolvedValue({
      claimed: true,
      streak: 7,
      rarity: 'diamond',
      prize: { id: 'points_1500', type: 'points', points: 1500, coins: 0, label: 'نقاط: 1500' },
    });

    render(<DailyRewardBoxCard userId="user-1" onBalanceChange={onBalanceChange} />);
    await waitFor(() => expect(screen.getByTestId('home-box-odds')).toBeTruthy());

    fireEvent.click(screen.getByText('افتح الصندوق'));

    await waitFor(() => expect(screen.getByTestId('home-box-label').textContent).toContain('1500'));
    expect(confetti).not.toHaveBeenCalled();
  });

  it('tells the member nothing was recorded when the server cannot be reached', async () => {
    claimDailyRewardBox.mockRejectedValue(new Error('offline'));

    render(<DailyRewardBoxCard userId="user-1" />);
    await waitFor(() => expect(screen.getByTestId('home-box-odds')).toBeTruthy());

    fireEvent.click(screen.getByText('افتح الصندوق'));

    await waitFor(() => expect(screen.getByTestId('home-box-notice').textContent).toContain('تعذّر الوصول'));
    expect(screen.queryByTestId('home-box-prize')).toBeNull();
  });
});
