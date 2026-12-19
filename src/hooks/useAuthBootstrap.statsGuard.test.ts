import { describe, expect, it } from 'vitest';

/**
 * The stats read belongs to the account, not to the auth event.
 *
 * A cold load fires several auth events for the same signed-in account, and every one of them ran
 * the whole bootstrap again, including the heavy stats read and the profile save that clears the
 * cache for that user. Five events for one user must cost one read. A different id is a real
 * identity change, so it still reads.
 */

import { shouldReadProfileStats } from './useAuthBootstrap';

describe('shouldReadProfileStats', () => {
  it('reads once for the first event and never again for the same user', () => {
    let lastRead: string | null = null;
    const reads = ['user-1', 'user-1', 'user-1', 'user-1', 'user-1'].filter((id) => {
      const should = shouldReadProfileStats(lastRead, id);
      if (should) lastRead = id;
      return should;
    });

    expect(reads).toHaveLength(1);
  });

  it('reads again when the signed-in account changes', () => {
    expect(shouldReadProfileStats('user-1', 'user-2')).toBe(true);
  });

  it('does not read for a signed-out event', () => {
    expect(shouldReadProfileStats('user-1', null)).toBe(false);
    expect(shouldReadProfileStats(null, undefined)).toBe(false);
  });
});

describe('sign-out inside one page load', () => {
  it('reads again when the same account signs back in', () => {
    let lastRead: string | null = null;
    const reads: string[] = [];
    const event = (id: string | null) => {
      if (!id) {
        // What the signed-out branch of the bootstrap does: the ref goes back to null, so the
        // account that comes back is not treated as already read.
        lastRead = null;
        return;
      }
      if (shouldReadProfileStats(lastRead, id)) {
        lastRead = id;
        reads.push(id);
      }
    };

    event('user-1');
    event('user-1');
    event(null);
    event('user-1');

    expect(reads).toEqual(['user-1', 'user-1']);
  });
});
