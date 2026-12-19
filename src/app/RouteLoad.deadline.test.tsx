// @vitest-environment jsdom
import React from 'react';
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { LazyRouteErrorBoundary, lazyWithRetry, resetLazyRoutes } from './RouteLoad';
import RouteLoadingFallback from '../components/RouteLoadingFallback';
import { CHUNK_LOAD_DEADLINE_MS } from '../lib/lazyChunk';

// A signed-out visitor, the way AppRoutes renders a route: the boundary around a Suspense whose
// fallback is the loading state. No session, no user, no data - the shell exactly as someone who is
// not signed in gets it. Whatever a route does, this has to end somewhere a person can act on.
function Harness({
  routeKey,
  loader,
}: {
  routeKey: string;
  loader: () => Promise<{ default: React.ComponentType }>;
}) {
  const [nonce, setNonce] = React.useState(0);
  const Route = React.useMemo(() => lazyWithRetry(loader, routeKey), [loader, routeKey]);
  return (
    <LazyRouteErrorBoundary lang="ar">
      <React.Suspense
        fallback={
          <RouteLoadingFallback
            lang="ar"
            onRetry={() => {
              resetLazyRoutes();
              setNonce((n) => n + 1);
            }}
          />
        }
      >
        <div key={nonce}>
          <Route />
        </div>
      </React.Suspense>
    </LazyRouteErrorBoundary>
  );
}

const skeleton = () => document.querySelector('section[aria-busy="true"]');
const slowNotice = () => screen.queryByText('الصفحة بتاخد وقت أطول من المعتاد، ولسه بنحمّلها. لو مش ظهرت، جرّب تحمّلها تاني.');
const errorCard = () => screen.queryByText('تعذر فتح هذه الصفحة');

const advance = async (ms: number) => {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(ms);
  });
};

beforeEach(() => {
  vi.useFakeTimers();
});

afterEach(() => {
  cleanup();
  resetLazyRoutes();
  vi.useRealTimers();
});

describe('a signed-out visitor whose route chunk never arrives', () => {
  // The complaint: the page keeps loading and never shows anything. Explore was measured at 59 s on
  // its skeleton on a cold browser, and nothing had thrown, so nothing caught it.
  it('offers an honest line and a way out at 12 s, without killing the load', async () => {
    const loader = vi.fn(() => new Promise<{ default: React.ComponentType }>(() => undefined));

    render(<Harness routeKey="signed-out-slow-notice" loader={loader} />);
    expect(skeleton()).toBeTruthy();
    expect(slowNotice()).toBeNull();

    await advance(12_001);

    // Still loading, still the skeleton - but now with a line a person can read and a button.
    expect(skeleton()).toBeTruthy();
    expect(slowNotice()).toBeTruthy();
    expect(screen.getByRole('button', { name: 'إعادة المحاولة' })).toBeTruthy();
    // Nothing failed, so the error card must not be shown over a load that is still running.
    expect(errorCard()).toBeNull();
  });

  it('re-fetches the code when the button is pressed instead of re-rendering the skeleton', async () => {
    const loader = vi.fn(() => new Promise<{ default: React.ComponentType }>(() => undefined));

    render(<Harness routeKey="signed-out-retry-refetch" loader={loader} />);
    await advance(12_001);
    expect(loader).toHaveBeenCalledTimes(1);

    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'إعادة المحاولة' }));
    });

    // A real second request for the route's code, not a fresh render of the same stuck skeleton.
    expect(loader).toHaveBeenCalledTimes(2);
  });

  it('ends on the error card when nothing has arrived after two minutes', async () => {
    const loader = vi.fn(() => new Promise<{ default: React.ComponentType }>(() => undefined));

    render(<Harness routeKey="signed-out-backstop" loader={loader} />);
    await advance(CHUNK_LOAD_DEADLINE_MS + 100);

    expect(skeleton()).toBeNull();
    expect(errorCard()).toBeTruthy();
    expect(screen.getByRole('button', { name: 'إعادة التحميل' })).toBeTruthy();
  });

  it('does not take the slow honest load down with it', async () => {
    // 10.5 s was measured on the live site, cold and signed out, and it settled. A visitor who waits
    // that long gets the page, not a notice and not a card.
    const loader = () => new Promise<{ default: React.ComponentType }>((resolve) => {
      setTimeout(() => resolve({ default: () => <p>مركز المساعدة</p> }), 10_500);
    });

    render(<Harness routeKey="signed-out-slow-honest" loader={loader} />);
    await advance(10_500);

    expect(screen.getByText('مركز المساعدة')).toBeTruthy();
    expect(skeleton()).toBeNull();
    expect(slowNotice()).toBeNull();
    expect(errorCard()).toBeNull();
  });

  it('renders a route that loads at once', async () => {
    const loader = async () => ({ default: () => <p>الاختبارات</p> });

    render(<Harness routeKey="signed-out-fast" loader={loader} />);
    await advance(1);

    expect(screen.getByText('الاختبارات')).toBeTruthy();
    expect(skeleton()).toBeNull();
    expect(slowNotice()).toBeNull();
  });
});
