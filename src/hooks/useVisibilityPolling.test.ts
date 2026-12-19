// @vitest-environment jsdom
import { act, cleanup, renderHook } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { useVisibilityPolling } from './useVisibilityPolling';

// The guarantee the suspension check now depends on: while the tab is hidden the poll does not run
// at all, and the moment the tab becomes visible it runs straight away, not on the next interval.
// If that second half ever stopped being true, a suspended account would get up to 30 seconds of use
// every time it came back to the foreground, which is the thing this change must not cause.

function setHidden(hidden: boolean) {
  Object.defineProperty(document, 'hidden', { configurable: true, get: () => hidden });
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => (hidden ? 'hidden' : 'visible') });
}

describe('useVisibilityPolling', () => {
  beforeEach(() => {
    setHidden(false);
    vi.useFakeTimers();
  });

  afterEach(() => {
    cleanup();
    vi.useRealTimers();
    setHidden(false);
  });

  it('runs once on mount and then on the interval while visible', async () => {
    const callback = vi.fn(async () => undefined);

    renderHook(() => useVisibilityPolling(callback, 30_000));
    await act(async () => { await Promise.resolve(); });
    expect(callback).toHaveBeenCalledTimes(1);

    await act(async () => { vi.advanceTimersByTime(30_000); await Promise.resolve(); });
    expect(callback).toHaveBeenCalledTimes(2);
  });

  it('does not run at all while the tab is hidden', async () => {
    setHidden(true);
    const callback = vi.fn(async () => undefined);

    renderHook(() => useVisibilityPolling(callback, 30_000));
    await act(async () => { await Promise.resolve(); });
    await act(async () => { vi.advanceTimersByTime(120_000); await Promise.resolve(); });

    expect(callback).toHaveBeenCalledTimes(0);
  });

  it('runs immediately when the tab becomes visible again', async () => {
    setHidden(true);
    const callback = vi.fn(async () => undefined);

    renderHook(() => useVisibilityPolling(callback, 30_000));
    await act(async () => { await Promise.resolve(); });
    expect(callback).toHaveBeenCalledTimes(0);

    setHidden(false);
    await act(async () => {
      document.dispatchEvent(new Event('visibilitychange'));
      await Promise.resolve();
    });

    // No timer advance: the check has to land on the visibility change itself.
    expect(callback).toHaveBeenCalledTimes(1);
  });
});
