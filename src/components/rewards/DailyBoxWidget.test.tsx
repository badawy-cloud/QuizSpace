// @vitest-environment jsdom
import React from 'react';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// The box floats over the app now, as the box itself. What has to hold: it is one small button
// in the corner, it says whether the box can be opened without any text when it can, it carries
// the countdown when it cannot, and tapping it sends that same box up into the reveal, which is
// the thing that closes.

const getDailyRewardBoxStatus = vi.fn();

vi.mock('../../lib/db', () => ({
  getDailyRewardBoxStatus: (...args: unknown[]) => getDailyRewardBoxStatus(...args),
}));

// The box is the real component in the app; here it only has to record what the corner asks of it.
const boxCalls = vi.hoisted(() => ({ turns: [] as number[] }));

vi.mock('./QuizGiftBox', () => ({
  QuizGiftBox: React.forwardRef(function FakeGiftBox(props: Record<string, unknown>, ref) {
    React.useImperativeHandle(
      ref,
      () => ({
        open: () => {},
        reset: () => {},
        turn: (degrees: number) => boxCalls.turns.push(degrees),
      }),
      [],
    );
    // The still is what the corner shows before the scene is up, so the stub keeps it.
    return <div data-testid="gift-box-stub" data-deferred={String(props.deferScene)}>{props.still as React.ReactNode}</div>;
  }),
}));

vi.mock('./DailyBoxReveal', () => ({
  DailyBoxReveal: ({ locked, onClose }: { locked: boolean; onClose: () => void }) => (
    <div data-testid="daily-box-reveal-stub" data-locked={String(locked)}>
      <button type="button" data-testid="daily-box-reveal-stub-close" onClick={onClose}>
        close
      </button>
    </div>
  ),
}));

import { DailyBoxWidget, compactCountdown } from './DailyBoxWidget';
import { shouldScheduleDailyRewardBoxStatusRefresh } from '../../lib/dailyRewardBoxStatusRefresh';

const ready = { claimedToday: false, nextAvailableAt: null };
const locked = { claimedToday: true, nextAvailableAt: new Date(Date.now() + 3 * 3_600_000 + 25 * 60_000).toISOString() };

describe('the daily box widget', () => {
  beforeEach(() => {
    getDailyRewardBoxStatus.mockReset();
    boxCalls.turns.length = 0;
  });
  afterEach(() => cleanup());

  it('renders nothing without a member, so the auth screens never show it', () => {
    getDailyRewardBoxStatus.mockResolvedValue(ready);
    const { container } = render(<DailyBoxWidget userId={null} />);
    expect(container.querySelector('[data-testid="daily-box-widget"]')).toBeNull();
  });

  it('reads the box once for an unclaimed member and does not schedule the already-past now boundary repeatedly', async () => {
    getDailyRewardBoxStatus.mockResolvedValue(ready);
    const timeout = vi.spyOn(window, 'setTimeout');
    render(<DailyBoxWidget userId="user-1" />);

    await screen.findByTestId('daily-box-widget');
    await waitFor(() => expect(getDailyRewardBoxStatus).toHaveBeenCalledTimes(1));
    // The normal one-second countdown timer may be scheduled; the status refresh itself must
    // not be, because the unopened slot reports its boundary as now.
    expect(timeout).toHaveBeenCalled();
    expect(getDailyRewardBoxStatus).toHaveBeenCalledTimes(1);
  });

  it('does not read status without a signed-in member', () => {
    getDailyRewardBoxStatus.mockResolvedValue(ready);
    render(<DailyBoxWidget userId={null} />);
    expect(getDailyRewardBoxStatus).not.toHaveBeenCalled();
  });

  it('refreshes once at the locked status boundary and never schedules for a ready status', () => {
    expect(shouldScheduleDailyRewardBoxStatusRefresh(false, Date.now())).toBe(false);
    expect(shouldScheduleDailyRewardBoxStatusRefresh(true, null)).toBe(false);
    expect(shouldScheduleDailyRewardBoxStatusRefresh(true, Date.now() + 60_000)).toBe(true);
  });

  it('is one small fixed button in the corner, drawn as the box, ready and wordless when it can open', async () => {
    getDailyRewardBoxStatus.mockResolvedValue(ready);
    render(<DailyBoxWidget userId="user-1" />);

    const button = await screen.findByTestId('daily-box-widget');
    expect(button.getAttribute('data-state')).toBe('ready');
    expect(button.className).toContain('fixed');
    expect(button.className).toContain('right-2');
    expect(button.className).toMatch(/h-1[456]\b/);
    expect(button.textContent).toBe('');
    expect(button.getAttribute('aria-label')).toContain('صندوق الجوائز اليومي');
    // The button is the box: the still of the real model, not an icon in a circle.
    expect(button.querySelector('img')?.getAttribute('src')).toBe('/box/daily-box.webp');
  });

  it.each(['hover', 'focus', 'tap'] as const)('holds the scene until %s without taking away the still', async intent => {
    getDailyRewardBoxStatus.mockResolvedValue(ready);
    render(<DailyBoxWidget userId="user-1" />);
    const button = await screen.findByTestId('daily-box-widget');
    expect(screen.getByTestId('gift-box-stub').dataset.deferred).toBe('true');
    expect(button.querySelector('img')?.getAttribute('src')).toBe('/box/daily-box.webp');
    if (intent === 'hover') fireEvent.mouseEnter(button);
    if (intent === 'focus') fireEvent.focus(button);
    if (intent === 'tap') fireEvent.click(button);
    expect(screen.getByTestId('gift-box-stub').dataset.deferred).toBe('false');
  });

  it('dims and shows the countdown in its smallest readable form when the box is spent', async () => {
    getDailyRewardBoxStatus.mockResolvedValue(locked);
    render(<DailyBoxWidget userId="user-1" />);

    const button = await screen.findByTestId('daily-box-widget');
    await waitFor(() => expect(button.getAttribute('data-state')).toBe('locked'));
    const countdown = screen.getByTestId('daily-box-widget-countdown');
    await waitFor(() => expect(countdown.textContent).toMatch(/^\d+:\d{2}$/));
    expect(button.getAttribute('aria-label')).toContain(countdown.textContent!);
  });

  it('hands the box position to the app instead of mounting the reveal itself', async () => {
    getDailyRewardBoxStatus.mockResolvedValue(ready);
    const onOpenReveal = vi.fn();
    const { rerender } = render(<DailyBoxWidget userId="user-1" onOpenReveal={onOpenReveal} />);

    const button = await screen.findByTestId('daily-box-widget');
    expect(button.getAttribute('aria-expanded')).toBe('false');

    fireEvent.click(button);
    expect(onOpenReveal).toHaveBeenCalledTimes(1);
    const payload = onOpenReveal.mock.calls[0][0] as { anchor: { cx: number; cy: number; width: number }; locked: boolean };
    expect(payload.locked).toBe(false);
    expect(typeof payload.anchor.cx).toBe('number');
    expect(payload.anchor.width).toBeGreaterThan(0);
    // The reveal is not a child of this button any more: it has to outlive the shell that holds it.
    expect(screen.queryByTestId('daily-box-reveal-stub')).toBeNull();

    rerender(<DailyBoxWidget userId="user-1" onOpenReveal={onOpenReveal} revealOpen />);
    expect(screen.getByTestId('daily-box-widget').getAttribute('aria-expanded')).toBe('true');
    rerender(<DailyBoxWidget userId="user-1" onOpenReveal={onOpenReveal} revealOpen={false} />);
    expect(screen.getByTestId('daily-box-widget').getAttribute('aria-expanded')).toBe('false');
  });

  it('answers a spent box in the corner and never opens the reveal', async () => {
    getDailyRewardBoxStatus.mockResolvedValue(locked);
    const onOpenReveal = vi.fn();
    render(<DailyBoxWidget userId="user-1" onOpenReveal={onOpenReveal} />);

    const button = await screen.findByTestId('daily-box-widget');
    await waitFor(() => expect(button.getAttribute('data-state')).toBe('locked'));
    fireEvent.click(button);
    // The refusal is the box turning in place: no overlay, no claim, nothing to dismiss.
    expect(onOpenReveal).not.toHaveBeenCalled();
    expect(button.getAttribute('aria-expanded')).toBe('false');
    // A quarter turn, and it must actually reach the box: the handle is the only route to it.
    expect(boxCalls.turns).toEqual([90]);
  });
});

describe('the compact countdown', () => {
  it('drops the seconds once there are hours left', () => {
    expect(compactCountdown(3 * 3_600_000 + 25 * 60_000, 0)).toBe('3:25');
  });

  it('keeps minutes and seconds under the last hour', () => {
    expect(compactCountdown(9 * 60_000 + 5_000, 0)).toBe('9:05');
  });

  it('never goes negative', () => {
    expect(compactCountdown(0, 60_000)).toBe('0:00');
  });
});
