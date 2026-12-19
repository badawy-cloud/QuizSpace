import { describe, expect, it, vi } from 'vitest';
import { createSingleFlight } from './singleFlight';

// The failure case is the one that mattered live: on an untouched arcade page the app made 34
// profile reads in 32 seconds, because a failed read was dropped instead of shared and every
// caller retried on its own. One underlying request per burst is the bar.

describe('one failing read is one request, not one per caller', () => {
  it('answers ten concurrent callers from a single failing request', async () => {
    let calls = 0;
    let clock = 1_000;
    const flight = createSingleFlight<string>({
      ttlMs: 8_000,
      failureBackoffMs: 3_000,
      now: () => clock,
    });
    const run = () => {
      calls += 1;
      return Promise.reject(new Error('network'));
    };

    const results = await Promise.allSettled(
      Array.from({ length: 10 }, () => flight.get('u1', run)),
    );

    expect(results.every((r) => r.status === 'rejected')).toBe(true);
    expect(calls).toBe(1);
  });

  it('refuses new reads inside the backoff and allows one after it', async () => {
    let calls = 0;
    let clock = 1_000;
    const flight = createSingleFlight<string>({
      ttlMs: 8_000,
      failureBackoffMs: 3_000,
      now: () => clock,
    });
    const fail = () => {
      calls += 1;
      return Promise.reject(new Error('network'));
    };

    await flight.get('u1', fail).catch(() => undefined);
    expect(calls).toBe(1);

    clock += 2_000; // still inside the 3 s backoff
    await Promise.allSettled([flight.get('u1', fail), flight.get('u1', fail), flight.get('u1', fail)]);
    expect(calls).toBe(1);

    clock += 1_500; // past it: exactly one new read for the next burst
    await Promise.allSettled([flight.get('u1', fail), flight.get('u1', fail)]);
    expect(calls).toBe(2);
  });

  it('still reuses a success for the TTL and reads again after it', async () => {
    let calls = 0;
    let clock = 1_000;
    const flight = createSingleFlight<string>({
      ttlMs: 8_000,
      failureBackoffMs: 3_000,
      now: () => clock,
    });
    const run = () => {
      calls += 1;
      return Promise.resolve(`v${calls}`);
    };

    expect(await flight.get('u1', run)).toBe('v1');
    clock += 7_000;
    expect(await flight.get('u1', run)).toBe('v1');
    expect(calls).toBe(1);

    clock += 2_000;
    expect(await flight.get('u1', run)).toBe('v2');
    expect(calls).toBe(2);
  });

  it('a write can drop the entry so the next read is real', async () => {
    let calls = 0;
    const flight = createSingleFlight<string>({ ttlMs: 8_000, failureBackoffMs: 3_000 });
    const run = () => {
      calls += 1;
      return Promise.resolve(`v${calls}`);
    };
    await flight.get('u1', run);
    flight.delete('u1');
    expect(await flight.get('u1', run)).toBe('v2');
    expect(calls).toBe(2);
  });

  it('what the old shape did, for the record: ten callers, ten requests', async () => {
    // The behaviour that produced 34 reads in 32 s: a failed entry is dropped, so each caller
    // that arrives afterwards starts its own request.
    let calls = 0;
    const oldStyle = (() => {
      let entry: { promise: Promise<string> } | null = null;
      return () => {
        if (entry) return entry.promise;
        calls += 1;
        const promise = Promise.reject(new Error('network')).catch((error) => {
          entry = null; // "the next caller retries"
          throw error;
        });
        entry = { promise };
        return promise;
      };
    })();

    for (let i = 0; i < 10; i += 1) {
      await Promise.allSettled([oldStyle()]);
    }
    expect(calls).toBe(10);
  });
});
