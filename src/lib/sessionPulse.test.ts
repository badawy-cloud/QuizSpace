import { describe, expect, it } from 'vitest';
import { PULSE_ACTIVE_MS, PULSE_DEEP_IDLE_MS, PULSE_IDLE_MS, pulseDelayFor } from './sessionPulse';

// Two independent 30 s polls on a visible page cost 240 requests an hour for a member who is not
// touching anything. Neither check is the enforcement: the database refuses a suspended account,
// and a maintenance-mode read only decides what the next screen says. The cadence follows the person.

describe('the session heartbeat slows down when the tab is quiet', () => {
  const t0 = 5_000_000;

  it('stays at 30 seconds while the person is interacting', () => {
    expect(pulseDelayFor(t0 + 10_000, t0)).toBe(PULSE_ACTIVE_MS);
    expect(pulseDelayFor(t0 + 59_999, t0)).toBe(PULSE_ACTIVE_MS);
  });

  it('drops to 2 minutes after a minute of quiet', () => {
    expect(pulseDelayFor(t0 + 60_000, t0)).toBe(PULSE_IDLE_MS);
    expect(pulseDelayFor(t0 + 299_999, t0)).toBe(PULSE_IDLE_MS);
  });

  it('drops to 5 minutes after five minutes of quiet', () => {
    expect(pulseDelayFor(t0 + 300_000, t0)).toBe(PULSE_DEEP_IDLE_MS);
    expect(pulseDelayFor(t0 + 3_600_000, t0)).toBe(PULSE_DEEP_IDLE_MS);
  });

  it('never returns a cadence faster than the active one', () => {
    for (const quiet of [0, 1, 60_000, 300_000, 10_000_000]) {
      expect(pulseDelayFor(t0 + quiet, t0)).toBeGreaterThanOrEqual(PULSE_ACTIVE_MS);
    }
  });
});
