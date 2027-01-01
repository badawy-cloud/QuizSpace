// @vitest-environment jsdom
import React, { forwardRef, useImperativeHandle, useState } from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// The daily chest room used to draw its box with a three.js model of Kenney's survival chest. It
// now uses React Bits' Gift Box, painted in the site palette, and this is what has to stay true
// through that swap: the claim is asked for once, the box only opens on the answer the database
// gave, the reward shows the server's numbers, and a refused claim leaves the box shut.
//
// Two paths are covered, because the room has two: the real box (WebGL available, scene chunk
// loads) and the drawn fallback that has to hold the stage when WebGL is refused.

const claimDailyRewardBox = vi.fn();
const confetti = vi.fn();
const opened = vi.fn();
const receivedProps = vi.fn();
// Whether the box finishes its opening and calls back, or hangs like a box on a phone that is
// drawing too few frames to get through the timeline.
let revealOnOpen = true;

vi.mock('../../lib/db', () => ({
  claimDailyRewardBox: (...args: unknown[]) => claimDailyRewardBox(...args),
}));

// The claim's shape, as the database returns it: the prize is the draw's answer, not the room's.
const boxClaim = (over: {
  claimed?: boolean;
  points?: number;
  coins?: number;
  rarity?: 'ordinary' | 'gold' | 'diamond';
  label?: string;
  itemName?: string | null;
  durationDays?: number | null;
}) => ({
  claimed: over.claimed ?? true,
  streak: 4,
  rarity: over.rarity ?? ('ordinary' as const),
  prize:
    over.claimed === false
      ? null
      : {
          id: 'test-prize',
          type: 'points' as const,
          points: over.points ?? 0,
          coins: over.coins ?? 0,
          itemName: over.itemName ?? null,
          durationDays: over.durationDays ?? null,
          label: over.label ?? 'جائزة اختبار',
        },
});

vi.mock('canvas-confetti', () => ({ default: (...args: unknown[]) => confetti(...args) }));

// The shake is a real gsap timeline in the app; here it must not hold the test for half a second.
vi.mock('gsap', () => ({
  default: {
    to: (_target: unknown, options: { onComplete?: () => void }) => {
      options.onComplete?.();
    },
  },
}));

// Mirrors the published component: the content stays hidden until the opening finishes, so a box
// that never gets through its timeline really does keep the reward off screen.
vi.mock('../reactbits/GiftBox/GiftBox', () => ({
  default: forwardRef(function FakeGiftBox(props: Record<string, unknown>, ref) {
    receivedProps(props);
    const [shown, setShown] = useState(false);
    useImperativeHandle(ref, () => ({
      open: () => {
        opened();
        if (!revealOnOpen) return;
        (props.onReveal as (() => void) | undefined)?.();
        setShown(true);
      },
      reset: () => {},
    }));
    return <div data-testid="gift-box">{shown ? (props.children as React.ReactNode) : null}</div>;
  }),
}));

import { MysteryChestRoom } from './MysteryChestRoom';
import { GIFT_BOX_PALETTE, GIFT_BOX_SCENE_WAIT_MS } from './QuizGiftBox';

function renderRoom(props: Partial<React.ComponentProps<typeof MysteryChestRoom>> = {}) {
  return render(
    <MysteryChestRoom
      isDailyClaimed={false}
      onBackToLobby={() => {}}
      onRewardClaimed={() => {}}
      streakDays={4}
      {...props}
    />,
  );
}

beforeEach(() => {
  claimDailyRewardBox.mockReset();
  confetti.mockReset();
  opened.mockReset();
  receivedProps.mockReset();
  revealOnOpen = true;
});

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe('the chest room opens the site gift box instead of the old model', () => {
  beforeEach(() => {
    // jsdom has no WebGL; this room only reaches the gift box when the browser can render it.
    vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue({
      getExtension: () => ({ loseContext: () => {} }),
    } as unknown as RenderingContext);
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('claims once, opens the box on the answer, and shows the reward the database returned', async () => {
    claimDailyRewardBox.mockResolvedValue(boxClaim({ claimed: true, points: 12, coins: 7 }));
    renderRoom();

    expect(screen.queryByTestId('chest-model')).toBeNull();

    fireEvent.click(screen.getByText('افتح الصندوق الآن!'));

    await waitFor(() => expect(screen.getByText(/\+12 نقطة/)).toBeTruthy());
    expect(claimDailyRewardBox).toHaveBeenCalledTimes(1);
    await waitFor(() => expect(opened).toHaveBeenCalledTimes(1));
    expect(screen.getByText(/\+7 عملة/)).toBeTruthy();
    // The burst belongs to the reveal, so it fires when the gift is on screen, not before it. The
    // text and the report land in the same commit, so this waits for the call instead of reading
    // the mock in the gap between the render and its effects.
    await waitFor(() => expect(confetti).toHaveBeenCalledTimes(1));
  });

  it('paints the box in the site palette, not the React Bits default', async () => {
    claimDailyRewardBox.mockResolvedValue(boxClaim({ claimed: true, points: 1, coins: 1 }));
    renderRoom();

    // The scene chunk is a dynamic import, so the box mounts a tick after the room does.
    await waitFor(() => expect(receivedProps).toHaveBeenCalled());
    const props = receivedProps.mock.calls[0][0] as Record<string, unknown>;
    expect(props.boxColor).toBe(GIFT_BOX_PALETTE.box);
    expect(props.ribbonColor).toBe(GIFT_BOX_PALETTE.ribbon);
    expect(props.boxColor).toBe('#007472');
    expect(props.ribbonColor).toBe('#EE8361');
    expect(props.theme).toBe('dark');
  });

  it('shows the reward at the cap when the box never finishes opening', async () => {
    revealOnOpen = false;
    claimDailyRewardBox.mockResolvedValue(boxClaim({ claimed: true, points: 21, coins: 4 }));
    vi.useFakeTimers();
    try {
      renderRoom();
      fireEvent.click(screen.getByText('افتح الصندوق الآن!'));

      // The claim has been paid, and the box has not called back: nothing on screen yet.
      await act(async () => {
        await Promise.resolve();
      });
      expect(claimDailyRewardBox).toHaveBeenCalledTimes(1);
      expect(screen.queryByText(/\+21 نقطة/)).toBeNull();

      await act(async () => {
        // A scene that never draws is covered by the outer wait now, not the reveal cap: the cap
        // is measured from the first drawn frame, and there is no frame here.
        vi.advanceTimersByTime(GIFT_BOX_SCENE_WAIT_MS + 100);
      });

      expect(screen.getByText(/\+21 نقطة/)).toBeTruthy();
      expect(screen.getByText(/\+4 عملة/)).toBeTruthy();
      // The cap reports the reveal itself, so the celebration happens once and is not skipped.
      expect(confetti).toHaveBeenCalledTimes(1);
      await act(async () => {
        vi.advanceTimersByTime(60_000);
      });
      expect(confetti).toHaveBeenCalledTimes(1);
    } finally {
      vi.useRealTimers();
    }
  });

  it('leaves the box shut and shows nothing to celebrate when the claim is refused', async () => {
    claimDailyRewardBox.mockResolvedValue(boxClaim({ claimed: false }));
    renderRoom();

    fireEvent.click(screen.getByText('افتح الصندوق الآن!'));

    await waitFor(() => expect(screen.getAllByText(/اتفتح خلاص/).length).toBeGreaterThan(0));
    expect(opened).not.toHaveBeenCalled();
    expect(confetti).not.toHaveBeenCalled();
    expect(screen.queryByText(/نقطة/)).toBeNull();
  });
});

describe('with WebGL refused the room still has a box and still pays out', () => {
  beforeEach(() => {
    // jsdom refuses every canvas context, which is the weak-phone case the fallback exists for.
    vi.spyOn(HTMLCanvasElement.prototype, 'getContext').mockReturnValue(null);
  });

  afterEach(() => {
    vi.restoreAllMocks();
  });

  it('holds the stage with the drawn chest instead of going blank', () => {
    renderRoom();
    expect(screen.getByTestId('gift-box-still')).toBeTruthy();
    expect(screen.queryByTestId('chest-model')).toBeNull();
  });

  it('shows the reward and celebrates even though no box could be drawn', async () => {
    claimDailyRewardBox.mockResolvedValue(boxClaim({ claimed: true, points: 30, coins: 3 }));
    renderRoom();

    fireEvent.click(screen.getByText('افتح الصندوق الآن!'));

    await waitFor(() => expect(screen.getByText(/\+30 نقطة/)).toBeTruthy());
    expect(claimDailyRewardBox).toHaveBeenCalledTimes(1);
    // The cap must not swallow this path's report: it fires here, and it fires once.
    await waitFor(() => expect(confetti).toHaveBeenCalledTimes(1));
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 60));
    });
    expect(confetti).toHaveBeenCalledTimes(1);
  });

  it('does not download three.js for a day that was already claimed', () => {
    claimDailyRewardBox.mockResolvedValue(boxClaim({ claimed: false }));
    renderRoom({ isDailyClaimed: true, claimedReward: { points: 9, coins: 2 } });

    expect(screen.getByText(/\+9 نقطة/)).toBeTruthy();
    expect(screen.queryByTestId('gift-box')).toBeNull();
  });
});
