import { describe, expect, it } from 'vitest';
import {
  AI_ATTEMPT_OPERATION,
  clipText,
  failureLabel,
  formatAgo,
  formatLatency,
  formatPercent,
  formatUntil,
  isAttemptLog,
  modelState,
  normalizeSnapshot,
  parseHttpStatus,
  probeStateClasses,
  probeStateLabel,
  providerErrorDetail,
  secondsUntil,
  tierLabel,
} from './aiModelMonitoring';

const model = (over: Record<string, any> = {}) => ({
  provider: 'xkiro',
  model: 'cohere/command-a-plus',
  configured: true,
  attempts: 10,
  successes: 9,
  failures: 1,
  successRate: 0.9,
  ...over,
});

describe('isAttemptLog', () => {
  it('separates one provider attempt from a whole request', () => {
    expect(isAttemptLog({ operation: AI_ATTEMPT_OPERATION })).toBe(true);
    expect(isAttemptLog({ operation: 'lesson-generate' })).toBe(false);
    expect(isAttemptLog(null)).toBe(false);
  });
});

describe('parseHttpStatus', () => {
  it('reads the status out of a recorded cause', () => {
    expect(parseHttpStatus('HTTP 429: quota exceeded')).toBe(429);
    expect(parseHttpStatus('HTTP 503: upstream down')).toBe(503);
    expect(parseHttpStatus('timed out')).toBeNull();
    expect(parseHttpStatus(undefined)).toBeNull();
  });
});

describe('modelState', () => {
  const now = Date.parse('2026-12-08T12:00:00Z');
  it('calls a provider that just refused work cooling down, whatever its history says', () => {
    expect(modelState(model(), { xkiro: now + 60_000 }, now)).toBe('cooling');
    expect(modelState(model(), { xkiro: now - 1 }, now)).toBe('ok');
  });
  it('separates a missing key from a quiet model', () => {
    expect(modelState(model({ configured: false }), {}, now)).toBe('no-key');
    expect(modelState(model({ attempts: 0, successes: 0, failures: 0, successRate: null }), {}, now)).toBe('idle');
  });
  it('marks a model that only fails, and one that mostly fails', () => {
    expect(modelState(model({ attempts: 4, successes: 0, failures: 4, successRate: 0 }), {}, now)).toBe('failing');
    expect(modelState(model({ attempts: 10, successes: 4, failures: 6, successRate: 0.4 }), {}, now)).toBe('degraded');
  });
  it('does not call a model degraded on one unlucky request', () => {
    expect(modelState(model({ attempts: 1, successes: 0, failures: 1, successRate: 0 }), {}, now)).toBe('failing');
    expect(modelState(model({ attempts: 2, successes: 1, failures: 1, successRate: 0.5 }), {}, now)).toBe('ok');
  });
});

describe('formatting', () => {
  it('keeps latency readable at both scales', () => {
    expect(formatLatency(340)).toBe('340ms');
    expect(formatLatency(1250)).toBe('1.3s');
    expect(formatLatency(null)).toBe('—');
  });
  it('renders a rate and a time in the reader language', () => {
    expect(formatPercent(0.833)).toBe('83%');
    expect(formatPercent(null)).toBe('—');
    const now = Date.parse('2026-12-08T12:00:00Z');
    expect(formatAgo('2026-12-08T11:56:00Z', now, true)).toBe('قبل 4 د');
    expect(formatAgo('2026-12-08T11:56:00Z', now, false)).toBe('4m ago');
    expect(formatAgo(null, now, true)).toBe('—');
  });
  it('never renders a negative countdown', () => {
    expect(secondsUntil(1000, 5000)).toBe(0);
    expect(secondsUntil(9000, 5000)).toBe(4);
    expect(secondsUntil(null, 5000)).toBe(0);
  });
  it('names a cause in both languages', () => {
    expect(failureLabel('rate_limit', true)).toContain('429');
    expect(failureLabel('auth', false)).toBe('Key rejected');
    expect(failureLabel('something-new', false)).toBe('Unclassified error');
    expect(tierLabel('free', true)).toBe('مجاني');
  });
});

describe('normalizeSnapshot', () => {
  it('survives a partial payload without inventing numbers', () => {
    const snapshot = normalizeSnapshot({
      generatedAt: '2026-12-08T12:00:00Z',
      windowHours: 24,
      coolingDown: { groq: 1700000000000 },
      models: [{ key: 'groq/openai/gpt-oss-120b', provider: 'groq', model: 'openai/gpt-oss-120b', attempts: 3, successes: 2, failures: 1, successRate: 0.66 }],
      failures: [{ provider: 'groq', model: 'openai/gpt-oss-120b', category: 'rate_limit', httpStatus: 429, message: 'HTTP 429: quota', count: 1, lastSeenAt: '2026-12-08T11:00:00Z' }],
      attempts: [{ provider: 'groq', model: 'openai/gpt-oss-120b', status: 'success', latencyMs: 700, createdAt: '2026-12-08T11:59:00Z' }],
      totals: { attempts: 3, successes: 2, failures: 1 },
    });
    expect(snapshot.models[0]).toMatchObject({ key: 'groq/openai/gpt-oss-120b', attempts: 3 });
    expect(snapshot.failures[0]).toMatchObject({ httpStatus: 429, count: 1 });
    expect(snapshot.attempts[0]).toMatchObject({ status: 'success', latencyMs: 700 });
    expect(snapshot.coolingDown.groq).toBe(1700000000000);
  });

  it('returns empty collections for junk instead of throwing', () => {
    const snapshot = normalizeSnapshot(null);
    expect(snapshot.models).toEqual([]);
    expect(snapshot.failures).toEqual([]);
    expect(snapshot.attempts).toEqual([]);
    expect(snapshot.totals).toEqual({ attempts: 0, successes: 0, failures: 0 });
  });
});

describe('provider probe state', () => {
  it('keeps the probe rows the worker sends', () => {
    const snapshot = normalizeSnapshot({
      probes: [
        { provider: 'groq', status: 'up', lastCheckedAt: '2026-12-08T12:00:00Z', latencyMs: 210, consecutiveFailures: 0, nextProbeAt: '2026-12-08T12:30:00Z', error: null },
        { provider: 'xkiro', status: 'parked', lastCheckedAt: '2026-12-08T11:58:00Z', latencyMs: 272, consecutiveFailures: 3, nextProbeAt: '2026-12-08T12:03:00Z', error: { code: 429, category: 'rate_limit', message: 'quota' } },
      ],
    });
    expect(snapshot.probes).toHaveLength(2);
    expect(snapshot.probes[1]).toMatchObject({ provider: 'xkiro', status: 'parked', consecutiveFailures: 3 });
    expect(normalizeSnapshot({}).probes).toEqual([]);
  });

  it('labels up, parked and unknown in both languages', () => {
    expect(probeStateLabel('up', true)).not.toBe(probeStateLabel('parked', true));
    expect(probeStateLabel('parked', false)).toMatch(/park/i);
    expect(probeStateLabel(undefined, false)).toBe(probeStateLabel('nonsense', false));
  });

  it('colours parked differently from up', () => {
    expect(probeStateClasses('parked')).not.toBe(probeStateClasses('up'));
  });

  it('counts down to the next probe', () => {
    const now = Date.parse('2026-12-08T12:00:00Z');
    expect(formatUntil('2026-12-08T12:05:00Z', now, false)).toBe('in 5m');
    expect(formatUntil('2026-12-08T12:00:00Z', now, false)).toBe('now');
    expect(formatUntil(null, now, false)).toBe('—');
  });
});

describe('providerErrorDetail', () => {
  it('unwraps the provider JSON so the row carries the provider own words and code', () => {
    const detail = providerErrorDetail(
      'HTTP 429: {"error":{"code":"1305","message":"The service may be temporarily overloaded, please try again later"}}',
    );
    expect(detail).toEqual({
      code: '1305',
      text: 'The service may be temporarily overloaded, please try again later',
    });
  });

  it('keeps the provider code when the wrapped message is the only thing left', () => {
    const detail = providerErrorDetail(
      'HTTP 429: {"error":{"message":"Free token quota exceeded.","code":"free_token_quota_exceeded"}}',
    );
    expect(detail?.code).toBe('free_token_quota_exceeded');
    expect(detail?.text).toBe('Free token quota exceeded.');
  });

  it('leaves a plain provider message alone when there is no JSON', () => {
    expect(providerErrorDetail('HTTP 502: upstream connect error')).toEqual({
      code: null,
      text: 'upstream connect error',
    });
  });

  it('returns null when the provider said nothing usable, so the caller can fall back to the label', () => {
    expect(providerErrorDetail(null)).toBeNull();
    expect(providerErrorDetail('   ')).toBeNull();
  });
});

describe('clipText', () => {
  it('clips a long reason and marks it, while short text passes through', () => {
    const clipped = clipText('x'.repeat(200));
    expect(clipped).toHaveLength(96);
    expect(clipped.endsWith('\u2026')).toBe(true);
    expect(clipText('short reason')).toBe('short reason');
  });
});
