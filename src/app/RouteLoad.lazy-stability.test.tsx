// @vitest-environment jsdom
import React from 'react';
import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { lazyWithRetry, resetLazyRoutes } from './RouteLoad';

afterEach(() => {
  cleanup();
  resetLazyRoutes();
});

/** A loader that takes real time, so React commits the fallback before the chunk arrives. */
function slowLoader(ms: number, content: React.ReactNode) {
  return vi.fn(async () => {
    await new Promise((resolve) => setTimeout(resolve, ms));
    return { default: () => <>{content}</> };
  });
}

// The route component is built once, the way AppRoutes builds it at module scope, not inside the
// component that renders it.
function renderRoute(Route: React.ComponentType) {
  return render(
    <React.Suspense fallback={<p>loading</p>}>
      <Route />
    </React.Suspense>,
  );
}

describe('a lazy route component', () => {
  // The bug: the lazy was created inside the component that renders it, memoized per mount. A
  // `React.lazy` suspends on its first render, so the mount that suspended never committed, React
  // threw its memo away, and the retry built a new lazy that suspended again. Whether that settled
  // or looped came down to a race: if the chunk resolved before the wrapper remounted, the lazy
  // settled and the route committed; if it did not, every retry started a brand new lazy and the
  // route could never commit, so the Suspense boundary showed its skeleton for the life of the tab.
  // The delay below is what puts this test on the losing side of that race.
  it('commits once a slow chunk arrives instead of suspending forever', async () => {
    const Route = lazyWithRetry(slowLoader(50, <p>the landing page is here</p>), 'landing-commit');

    renderRoute(Route);

    expect(await screen.findByText('the landing page is here')).toBeTruthy();
    expect(screen.queryByText('loading')).toBeNull();
  });

  it('does not import the route again just because it remounted', async () => {
    const loader = slowLoader(10, <p>cached route</p>);
    const Route = lazyWithRetry(loader, 'landing-stable');

    const first = renderRoute(Route);
    expect(await screen.findByText('cached route')).toBeTruthy();
    const callsAfterFirstMount = loader.mock.calls.length;

    first.unmount();
    renderRoute(Route);

    expect(await screen.findByText('cached route')).toBeTruthy();
    expect(loader.mock.calls.length).toBe(callsAfterFirstMount);
  });

  it('asks the server again after resetLazyRoutes, which is what the retry button needs', async () => {
    const loader = slowLoader(50, <p>fresh import</p>);
    const Route = lazyWithRetry(loader, 'landing-reset');

    const first = renderRoute(Route);
    expect(await screen.findByText('fresh import')).toBeTruthy();
    const callsAfterFirstMount = loader.mock.calls.length;

    first.unmount();
    resetLazyRoutes();
    renderRoute(Route);

    expect(await screen.findByText('fresh import')).toBeTruthy();
    expect(loader.mock.calls.length).toBeGreaterThan(callsAfterFirstMount);
  });
});
