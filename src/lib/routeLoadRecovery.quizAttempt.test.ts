// @vitest-environment jsdom
// The attempt guard seen from the outside: the decision is read from the page the member is actually
// on, and the reload it refuses to start is a navigation of this window. Both are observed here
// instead of performed.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

let replace = vi.fn();

function setLocation(hash: string) {
  replace = vi.fn();
  Object.defineProperty(window, 'location', {
    configurable: true,
    writable: true,
    value: {
      href: `http://localhost/${hash}`,
      hash,
      search: '',
      pathname: '/',
      replace,
    },
  });
}

beforeEach(() => {
  vi.resetModules();
  vi.stubGlobal(
    'fetch',
    vi.fn(async () => new Response(JSON.stringify({ buildId: 'build-b' }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    })),
  );
});

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('recoverRouteLoad on a page with a quiz attempt open', () => {
  it('gives up instead of navigating away, so the answers stay on screen', async () => {
    setLocation('#/quiz/abc123');
    const { recoverRouteLoad } = await import('./routeLoadRecovery');

    // The last import attempt, which is the point where a page with nothing in progress reloads.
    expect(await recoverRouteLoad(2)).toBe('give-up');
    expect(replace).not.toHaveBeenCalled();
  });

  it('still reloads the same failure on a page with no attempt open', async () => {
    setLocation('#/dashboard');
    const { recoverRouteLoad } = await import('./routeLoadRecovery');

    expect(await recoverRouteLoad(2)).toBe('hard-reload');
    expect(replace).toHaveBeenCalledTimes(1);
    // And it lands back on the route it was on.
    expect(String(replace.mock.calls[0][0])).toContain('#/dashboard');
  });
});
