import { describe, expect, it } from 'vitest';
import type { Env } from './platform';
import {
  HEALTHY_PROBE_INTERVAL_MS,
  PARKED_PROBE_BASE_MS,
  PARKED_PROBE_MAX_MS,
  UNCONFIGURED_PROBE_INTERVAL_MS,
  applyOutcome,
  PARK_AFTER_FAILURES,
  initialState,
  nextAlarmAt,
  nextProbeDelay,
  providersToProbe,
} from './providerHealth';

const now = Date.parse('2026-12-08T12:00:00Z');

describe('nextProbeDelay', () => {
  it('checks a healthy provider rarely and a parked one soon', () => {
    expect(nextProbeDelay('up', 0)).toBe(HEALTHY_PROBE_INTERVAL_MS);
    expect(nextProbeDelay('parked', 1)).toBe(PARKED_PROBE_BASE_MS);
  });
  it('backs off while a parked provider keeps failing, up to the cap', () => {
    expect(nextProbeDelay('parked', 2)).toBe(2 * PARKED_PROBE_BASE_MS);
    expect(nextProbeDelay('parked', 3)).toBe(4 * PARKED_PROBE_BASE_MS);
    expect(nextProbeDelay('parked', 9)).toBe(PARKED_PROBE_MAX_MS);
  });
  it('honours a retry-after the provider sent', () => {
    expect(nextProbeDelay('parked', 1, 90_000)).toBe(90_000);
    expect(nextProbeDelay('parked', 1, 45 * 60_000)).toBe(PARKED_PROBE_MAX_MS);
  });
  it('barely looks at a provider with no key', () => {
    expect(nextProbeDelay('unconfigured', 0)).toBe(UNCONFIGURED_PROBE_INTERVAL_MS);
  });
});

describe('applyOutcome', () => {
  it('marks a provider up on success and pushes its next probe out', () => {
    const state = applyOutcome(undefined, { ok: true, latencyMs: 412.7 }, now);
    expect(state).toMatchObject({ status: 'up', latencyMs: 413, error: null, consecutiveFailures: 0, successes: 1 });
    expect(state.nextProbeAt).toBe(new Date(now + HEALTHY_PROBE_INTERVAL_MS).toISOString());
  });

  it('parks a provider that answers 429, keeping the code and the provider text', () => {
    const state = applyOutcome(undefined, {
      ok: false,
      latencyMs: 272,
      error: { status: 429, message: "You've reached today's free-model token quota." },
    }, now);
    expect(state.status).toBe('parked');
    expect(state.error).toMatchObject({ code: 429, category: 'rate_limit' });
    expect(state.error?.message).toContain('free-model token quota');
    expect(Date.parse(String(state.nextProbeAt))).toBe(now + PARKED_PROBE_BASE_MS);
  });

  it('parks a provider whose key was rejected', () => {
    expect(applyOutcome(undefined, { ok: false, error: { status: 401, message: 'Invalid API Key' } }, now).status).toBe('parked');
  });

  it('does not park on a 5xx or an empty completion, but looks again soon', () => {
    const upstream = applyOutcome(undefined, { ok: false, error: { status: 503, message: 'upstream down' } }, now);
    expect(upstream.status).toBe('unknown');
    expect(Date.parse(String(upstream.nextProbeAt))).toBe(now + PARKED_PROBE_BASE_MS);
    const empty = applyOutcome({ ...upstream, status: 'up' }, { ok: false, error: { message: 'returned an empty response' } }, now);
    expect(empty.status).toBe('up');
  });

  it('parks a provider that keeps answering 5xx, so it stops leading every chain', () => {
    const now = Date.parse('2026-12-11T08:00:00Z');
    let state = applyOutcome(undefined, { ok: false, error: { status: 521, message: 'error code: 521' } }, now);
    state = applyOutcome(state, { ok: false, error: { status: 521, message: 'error code: 521' } }, now);
    expect(state.status).not.toBe('parked');
    state = applyOutcome(state, { ok: false, error: { status: 521, message: 'error code: 521' } }, now);
    expect(state.status).toBe('parked');
    expect(state.consecutiveFailures).toBe(PARK_AFTER_FAILURES);
  });

  it('clears the parked state when the same provider answers again', () => {
    const parked = applyOutcome(undefined, { ok: false, error: { status: 429, message: 'quota' } }, now);
    const recovered = applyOutcome(parked, { ok: true, latencyMs: 300 }, now + 60_000);
    expect(recovered).toMatchObject({ status: 'up', error: null, consecutiveFailures: 0, failures: 1, successes: 1 });
  });
});

describe('initialState and scheduling', () => {
  const env = { XKIRO_API_KEY: 'k', GROQ_API_KEY: 'g' } as unknown as Env;

  it('seeds every provider, marking the ones with no key', () => {
    const map = initialState(env, now);
    expect(map.xkiro.status).toBe('unknown');
    expect(map.groq.status).toBe('unknown');
    expect(map.inception.status).toBe('unconfigured');
    expect(map.zai.status).toBe('unconfigured');
  });

  it('probes what is due and never the unconfigured ones', () => {
    const map = initialState(env, now);
    map.xkiro.nextProbeAt = new Date(now - 1_000).toISOString();
    map.groq.nextProbeAt = new Date(now + 60_000).toISOString();
    expect(providersToProbe(map, now)).toEqual(['xkiro']);
    expect(providersToProbe(map, now, true).sort()).toEqual(['groq', 'xkiro']);
  });

  it('wakes at the earliest next probe, never sooner than the minimum delay', () => {
    const map = initialState(env, now);
    map.xkiro.nextProbeAt = new Date(now + 5 * 60_000).toISOString();
    map.groq.nextProbeAt = new Date(now + 60_000).toISOString();
    expect(nextAlarmAt(map, now)).toBe(now + 60_000);
    // The alarm is never set closer than the minimum delay from the moment it is scheduled.
    expect(nextAlarmAt(map, now + 59_000)).toBe(now + 89_000);
    expect(nextAlarmAt(initialState({} as Env, now), now)).toBeNull();
  });
});
