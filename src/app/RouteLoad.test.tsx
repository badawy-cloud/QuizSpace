// @vitest-environment jsdom
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { LazyRouteErrorBoundary, lazyWithRetry } from './RouteLoad';

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function RouteScreen({ loader, label }: { loader: () => Promise<{ default: React.ComponentType<any> }>; label: string }) {
  const Route = React.useMemo(() => lazyWithRetry(loader, label), [loader, label]);
  return (
    <LazyRouteErrorBoundary lang="ar">
      <React.Suspense fallback={<p>loading</p>}>
        <Route />
      </React.Suspense>
    </LazyRouteErrorBoundary>
  );
}

describe('a route chunk that fails to load', () => {
  it('asks again inside the loader instead of showing an error card', async () => {
    const loader = vi.fn()
      .mockRejectedValueOnce(new TypeError('Failed to fetch dynamically imported module: /assets/ExtraFeatures-old.js'))
      .mockResolvedValue({ default: () => <p>explore is here</p> });

    render(<RouteScreen loader={loader} label="explore" />);

    expect(await screen.findByText('explore is here')).toBeTruthy();
    expect(screen.queryByText('تعذر فتح هذه الصفحة')).toBeNull();
    expect(loader.mock.calls.length).toBeGreaterThanOrEqual(2);
  });

  it('never shows the raw JavaScript message or points at the support page', async () => {
    const loader = vi.fn().mockResolvedValue({ default: () => { throw new Error("Cannot read properties of undefined (reading 'ExploreSection')"); } });

    render(<RouteScreen loader={loader} label="explore" />);

    expect(await screen.findByText('حدث خطأ غير متوقع في هذه الصفحة')).toBeTruthy();
    const text = document.body.textContent || '';
    expect(text).not.toContain('Cannot read properties of undefined');
    expect(text).not.toContain('صفحة الدعم');
    expect(text).not.toContain('support page');
    // A real way to reach someone, that does not depend on this app rendering anything.
    expect(document.querySelector('a[href="https://wa.me/201018995002"]')).toBeTruthy();
    expect(document.querySelector('a[href="mailto:yousefbadawy5002@gmail.com"], a[href^="mailto:"]')).toBeTruthy();
  });
});

describe('the retry button', () => {
  it('re-runs a page that crashed instead of re-throwing the cached error', async () => {
    let blocked = true;
    function Fragile() {
      if (blocked) throw new Error("Cannot read properties of undefined (reading 'quizzes')");
      return <p>the page is back</p>;
    }

    render(
      <LazyRouteErrorBoundary lang="ar">
        <Fragile />
      </LazyRouteErrorBoundary>,
    );

    expect(await screen.findByText('حدث خطأ غير متوقع في هذه الصفحة')).toBeTruthy();
    blocked = false;
    fireEvent.click(screen.getByRole('button', { name: 'إعادة المحاولة' }));

    expect(await screen.findByText('the page is back')).toBeTruthy();
  });

  it('imports a route chunk again after it failed', async () => {
    let failing = true;
    const loader = vi.fn(async () => {
      if (failing) throw new Error('BOOTSTRAP_REQUEST_TIMEOUT');
      return { default: () => <p>support is here</p> };
    });

    render(<RouteScreen loader={loader} label="support" />);

    expect(await screen.findByText('حدث خطأ غير متوقع في هذه الصفحة')).toBeTruthy();
    const callsBefore = loader.mock.calls.length;
    failing = false;
    fireEvent.click(screen.getByRole('button', { name: 'إعادة المحاولة' }));

    // React caches a rejected lazy forever; a fresh mount is what makes this a real second import.
    expect(await screen.findByText('support is here')).toBeTruthy();
    expect(loader.mock.calls.length).toBeGreaterThan(callsBefore);
  });
});
