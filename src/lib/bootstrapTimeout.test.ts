import { describe, expect, it } from 'vitest';
import { BOOTSTRAP_TIMEOUT_MS, isBootstrapTimeout, withBootstrapTimeout } from './bootstrapTimeout';

describe('withBootstrapTimeout', () => {
  it('passes the answer through when it arrives in time', async () => {
    await expect(withBootstrapTimeout(Promise.resolve('session'), 50, 'get-session')).resolves.toBe('session');
  });

  it('ends the wait when the answer never comes, instead of waiting forever', async () => {
    const never = new Promise<string>(() => undefined);
    let error: unknown;
    try {
      await withBootstrapTimeout(never, 20, 'get-session');
    } catch (caught) {
      error = caught;
    }
    expect((error as Error).message).toBe('BOOTSTRAP_TIMEOUT:get-session');
    expect(isBootstrapTimeout(error)).toBe(true);
  });

  it('keeps the real failure when the request fails on its own', async () => {
    await expect(withBootstrapTimeout(Promise.reject(new Error('network down')), 50)).rejects.toThrow('network down');
  });

  it('leaves room for the slowest healthy boot, so the deadline is not a new bug', () => {
    // Healthy cold boots measure 10-20 s; one automated read saw nothing until after 30 s.
    expect(BOOTSTRAP_TIMEOUT_MS).toBeGreaterThan(30_000);
    expect(BOOTSTRAP_TIMEOUT_MS).toBeLessThanOrEqual(120_000);
  });
});
