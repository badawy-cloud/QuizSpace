import type { Env } from './platform';
import { classifyProviderFailure } from './services/aiModelTelemetry';
import { PROBE_PROVIDERS, probeProvider, providerHasCredentials } from './services/providerProbe';

/**
 * The slice of the Durable Object runtime this class touches. The repo does not depend on
 * @cloudflare/workers-types, so the global DurableObjectState type is not in scope here.
 */
type DurableObjectStorageLike = {
  get<T>(key: string): Promise<T | undefined>;
  put<T>(key: string, value: T): Promise<void>;
  delete(key: string): Promise<boolean>;
  getAlarm(): Promise<number | null>;
  setAlarm(scheduledTime: number): Promise<void>;
};
type DurableObjectState = { storage: DurableObjectStorageLike };

/**
 * Shared provider health, held in a Durable Object instead of the worker isolate.
 *
 * The isolate cooldown in providerChain forgets everything when the isolate is recycled, so a spent provider gets
 * tried again on the next request and the student pays for it in latency. This object outlives every isolate: the
 * chain asks it who is parked before each attempt, the object's own alarm re-probes parked providers until they
 * answer, and a probe that succeeds puts the provider back in its normal place in the order.
 */
export const HEALTHY_PROBE_INTERVAL_MS = 30 * 60_000;
export const PARKED_PROBE_BASE_MS = 5 * 60_000;
export const PARKED_PROBE_MAX_MS = 30 * 60_000;
export const UNCONFIGURED_PROBE_INTERVAL_MS = 60 * 60_000;
/**
 * How many failures in a row park a provider even when the failure is not a spent quota.
 *
 * A 5xx is usually a moment, which is why one of them must not park anything. But xKiro answered HTTP 521 on 276
 * consecutive attempts while its state still read "up", so it stayed first in every chain and every request paid for
 * it before reaching a provider that could answer. Three in a row is not a moment; the parked cadence re-probes it,
 * and one good answer puts it straight back in its normal place.
 */
export const PARK_AFTER_FAILURES = 3;
const MIN_ALARM_DELAY_MS = 30_000;

export type ProviderStatus = 'up' | 'parked' | 'unconfigured' | 'unknown';

export type ProviderProbeState = {
  provider: string;
  status: ProviderStatus;
  lastCheckedAt: string | null;
  latencyMs: number | null;
  error: { code: number | null; category: string; message: string; at: string } | null;
  nextProbeAt: string | null;
  consecutiveFailures: number;
  successes: number;
  failures: number;
};

export type ProviderHealthMap = Record<string, ProviderProbeState>;

export type AttemptOutcome = {
  ok: boolean;
  latencyMs?: number;
  error?: { status?: number | null; message?: string; category?: string; retryAfterMs?: number };
};

/** A parked provider is retried soon, then less often, so a dead quota is not hammered and a live one returns fast. */
export function nextProbeDelay(status: ProviderStatus, consecutiveFailures: number, retryAfterMs?: number): number {
  if (status === 'unconfigured') return UNCONFIGURED_PROBE_INTERVAL_MS;
  if (status !== 'parked') return HEALTHY_PROBE_INTERVAL_MS;
  if (typeof retryAfterMs === 'number' && retryAfterMs > 0) {
    return Math.min(Math.max(retryAfterMs, PARKED_PROBE_BASE_MS / 5), PARKED_PROBE_MAX_MS);
  }
  const steps = Math.max(0, Math.min(consecutiveFailures - 1, 4));
  return Math.min(PARKED_PROBE_BASE_MS * 2 ** steps, PARKED_PROBE_MAX_MS);
}

function emptyState(provider: string, configured: boolean, now: number): ProviderProbeState {
  return {
    provider,
    status: configured ? 'unknown' : 'unconfigured',
    lastCheckedAt: null,
    latencyMs: null,
    error: null,
    nextProbeAt: new Date(now + (configured ? MIN_ALARM_DELAY_MS : UNCONFIGURED_PROBE_INTERVAL_MS)).toISOString(),
    consecutiveFailures: 0,
    successes: 0,
    failures: 0,
  };
}

export function initialState(env: Env, now = Date.now()): ProviderHealthMap {
  const map: ProviderHealthMap = {};
  for (const provider of PROBE_PROVIDERS) map[provider] = emptyState(provider, providerHasCredentials(env, provider), now);
  return map;
}

/**
 * Folds one observation - a probe result or a real attempt reported by the chain - into the shared state.
 * A spent quota or a rejected key parks a provider at once; a 5xx or an empty completion is treated as a moment and
 * merely brought forward for the next probe, until the same provider has failed PARK_AFTER_FAILURES times in a row.
 */
export function applyOutcome(
  previous: ProviderProbeState | undefined,
  outcome: AttemptOutcome,
  now = Date.now(),
): ProviderProbeState {
  const base = previous || emptyState(outcome.ok ? 'unknown' : 'unknown', true, now);
  const at = new Date(now).toISOString();
  if (outcome.ok) {
    return {
      ...base,
      status: 'up',
      lastCheckedAt: at,
      latencyMs: typeof outcome.latencyMs === 'number' ? Math.max(0, Math.round(outcome.latencyMs)) : base.latencyMs,
      error: null,
      consecutiveFailures: 0,
      successes: base.successes + 1,
      nextProbeAt: new Date(now + HEALTHY_PROBE_INTERVAL_MS).toISOString(),
    };
  }

  const failure = outcome.error || {};
  const category = failure.category || classifyProviderFailure(
    Object.assign(new Error(failure.message || 'probe failed'), { status: failure.status ?? undefined }),
    failure.status ?? undefined,
  ).category;
  const consecutiveFailures = base.consecutiveFailures + 1;
  const parks = category === 'rate_limit' || category === 'auth' || consecutiveFailures >= PARK_AFTER_FAILURES;
  const status: ProviderStatus = parks ? 'parked' : (base.status === 'up' ? 'up' : 'unknown');
  return {
    ...base,
    status,
    lastCheckedAt: at,
    latencyMs: typeof outcome.latencyMs === 'number' ? Math.max(0, Math.round(outcome.latencyMs)) : null,
    error: {
      code: typeof failure.status === 'number' ? failure.status : null,
      category,
      message: String(failure.message || '').slice(0, 400),
      at,
    },
    consecutiveFailures,
    failures: base.failures + 1,
    // A provider that just failed is looked at again on the parked cadence even when the failure is not worth
    // parking for: a 5xx or an empty completion is a moment, but it should not wait a full healthy interval.
    nextProbeAt: new Date(now + nextProbeDelay('parked', consecutiveFailures, failure.retryAfterMs)).toISOString(),
  };
}

/** The next moment this object needs to wake, or null when nothing is configured. */
/**
 * A capability slice (NIM's vision half, reported as `nim:vision`) is state the chain writes, not a provider with a
 * probe of its own. It must never be probed and never schedule an alarm, or the object would wake for a probe it
 * cannot make.
 */
export function isCapabilitySlice(provider: string): boolean {
  return provider.includes(':');
}

export function nextAlarmAt(map: ProviderHealthMap, now = Date.now()): number | null {
  let earliest: number | null = null;
  for (const [provider, state] of Object.entries(map)) {
    if (state.status === 'unconfigured') continue;
    if (isCapabilitySlice(provider)) continue;
    const at = state.nextProbeAt ? Date.parse(state.nextProbeAt) : NaN;
    const candidate = Number.isFinite(at) ? at : now + MIN_ALARM_DELAY_MS;
    if (earliest === null || candidate < earliest) earliest = candidate;
  }
  return earliest === null ? null : Math.max(earliest, now + MIN_ALARM_DELAY_MS);
}

export function providersToProbe(map: ProviderHealthMap, now = Date.now(), force = false): string[] {
  // The map's key is the provider's name; a state written by a report carries 'unknown' in its own field, so the key
  // is what decides whether this is a provider or a capability slice.
  return Object.entries(map)
    .filter(([provider]) => !isCapabilitySlice(provider))
    .filter(([, state]) => state.status !== 'unconfigured')
    .filter(([, state]) => force || !state.nextProbeAt || Date.parse(state.nextProbeAt) <= now)
    .map(([provider]) => provider);
}

const STORAGE_KEY = 'providers';

export class ProviderHealth {
  state: DurableObjectState;
  env: Env;

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
  }

  async load(): Promise<ProviderHealthMap> {
    const stored = await this.state.storage.get<ProviderHealthMap>(STORAGE_KEY);
    if (stored && Object.keys(stored).length) return stored;
    const seeded = initialState(this.env);
    await this.state.storage.put(STORAGE_KEY, seeded);
    return seeded;
  }

  async save(map: ProviderHealthMap) {
    await this.state.storage.put(STORAGE_KEY, map);
    const next = nextAlarmAt(map);
    if (next) await this.state.storage.setAlarm(next);
  }

  /** Probes everything that is due, in parallel, then stores the result and schedules the next wake. */
  async probeDue(force = false): Promise<ProviderHealthMap> {
    const map = await this.load();
    const now = Date.now();
    const due = providersToProbe(map, now, force);
    try {
      await Promise.all(due.map(async provider => {
        const result = await probeProvider(this.env, provider);
        map[provider] = applyOutcome(map[provider], {
          ok: result.ok,
          latencyMs: result.latencyMs,
          error: result.ok ? undefined : { status: result.status, message: result.message, retryAfterMs: result.retryAfterMs },
        }, Date.now());
      }));
    } catch (error) {
      // Keep the reason the run died, then re-arm: a probe that throws once must not leave the object silent forever
      // with every parked provider stuck behind a probe that will never come.
      const message = error instanceof Error ? error.message : String(error);
      await this.state.storage.put('lastProbeError', message);
      console.error('provider probe run failed', message);
      const retryAt = Date.now() + PARKED_PROBE_BASE_MS;
      for (const key of Object.keys(map)) map[key] = { ...map[key], nextProbeAt: new Date(retryAt).toISOString() };
      await this.state.storage.put(STORAGE_KEY, map);
      await this.state.storage.setAlarm(retryAt);
      throw error;
    }
    await this.state.storage.delete('lastProbeError');
    await this.save(map);
    return map;
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const json = (data: unknown, status = 200) => new Response(JSON.stringify(data), {
      status,
      headers: { 'Content-Type': 'application/json' },
    });

    if (url.pathname.endsWith('/state')) {
      const map = await this.load();
      const armed = await this.state.storage.getAlarm();
      // Re-arm when the alarm is missing or already overdue: an object that lost its alarm must find it again
      // without waiting for a person to open the admin page.
      if (nextAlarmAt(map) !== null && (armed === null || armed <= Date.now() - 60_000)) {
        const next = nextAlarmAt(map);
        if (next) await this.state.storage.setAlarm(next);
      }
      return json({ providers: map, checkedAt: new Date().toISOString() });
    }

    if (url.pathname.endsWith('/probe')) {
      const map = await this.probeDue(true);
      return json({ providers: map, probedAt: new Date().toISOString() });
    }

    if (url.pathname.endsWith('/report')) {
      let body: any = null;
      try { body = await request.json(); } catch { return json({ error: 'invalid body' }, 400); }
      const reports = Array.isArray(body?.reports) ? body.reports : [body];
      const map = await this.load();
      let last = '';
      for (const entry of reports) {
        const provider = typeof entry?.provider === 'string' ? entry.provider : '';
        if (!provider) continue;
        last = provider;
        map[provider] = {
          ...applyOutcome(map[provider], {
            ok: Boolean(entry.ok),
            latencyMs: typeof entry.latencyMs === 'number' ? entry.latencyMs : undefined,
            error: entry.ok ? undefined : (entry.error || { message: 'attempt failed' }),
          }),
          provider,
        };
      }
      if (!last) return json({ error: 'provider required' }, 400);
      await this.save(map);
      return json({ ok: true, provider: last, status: map[last].status, nextProbeAt: map[last].nextProbeAt });
    }

    return json({ error: 'not found' }, 404);
  }

  async alarm(): Promise<void> {
    try {
      await this.probeDue(false);
    } catch {
      // probeDue stored the reason and re-armed; nothing else to do until that next moment.
    }
  }
}
