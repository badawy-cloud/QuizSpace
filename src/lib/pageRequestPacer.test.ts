import { describe, expect, it } from 'vitest';
import { MIN_REQUEST_INTERVAL_MS, PageRequestPacer } from './pageRequestPacer';

function harness() {
  let clock = 1_000_000;
  const waits: number[] = [];
  const pacer = new PageRequestPacer({
    now: () => clock,
    sleep: async (ms) => { waits.push(ms); clock += ms; },
  });
  return { pacer, waits, advance: (ms: number) => { clock += ms; } };
}

describe('pacing page requests by the worker limit', () => {
  it('waits 7.5 seconds between requests, which is the window divided by the limit', () => {
    expect(MIN_REQUEST_INTERVAL_MS).toBe(7500);
    const { pacer, waits } = harness();
    return (async () => {
      await pacer.beforeRequest();
      await pacer.beforeRequest();
      await pacer.beforeRequest();
      expect(waits).toEqual([7500, 7500]);
    })();
  });

  it('keeps eleven pages inside the limiter', async () => {
    const { pacer } = harness();
    const started = Date.now();
    for (let i = 0; i < 11; i += 1) await pacer.beforeRequest();
    // Eleven requests at 7.5 s apart span 75 s, which is 8 slots per minute rather than 11.
    expect(pacer.estimatedDurationMs(11)).toBe(75000);
    expect(Date.now() - started).toBeLessThan(1000);
  });

  it('holds a full window after a 429 instead of retrying into it', async () => {
    const { pacer, waits } = harness();
    await pacer.beforeRequest();
    pacer.onRateLimited();
    await pacer.beforeRequest();
    expect(pacer.refusals).toBe(1);
    expect(waits[waits.length - 1]).toBe(60000);
  });

  it('counts every refusal so the card can name the pages', async () => {
    const { pacer } = harness();
    pacer.onRateLimited();
    pacer.onRateLimited();
    expect(pacer.refusals).toBe(2);
  });
});
