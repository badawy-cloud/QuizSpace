import type { Env } from '../platform';
import type { AttemptOutcome, ProviderHealthMap } from '../providerHealth';

/**
 * The chain's view of shared provider health. One short-lived cache per isolate keeps the cost of asking at almost
 * nothing, while the state itself lives in the Durable Object so an isolate restart cannot forget a parked provider.
 */
const CACHE_MS = 10_000;
let cache: { at: number; providers: ProviderHealthMap } | null = null;
const pending = new Set<Promise<unknown>>();

function healthStub(env: Env) {
  const namespace = env.PROVIDER_HEALTH;
  if (!namespace) return null;
  try {
    return namespace.get(namespace.idFromName('providers'));
  } catch {
    return null;
  }
}

export async function readProviderHealth(env: Env, options: { fresh?: boolean } = {}): Promise<ProviderHealthMap> {
  const stub = healthStub(env);
  if (!stub) return {};
  if (!options.fresh && cache && Date.now() - cache.at < CACHE_MS) return cache.providers;
  try {
    const response = await stub.fetch('https://provider-health/state');
    const body = await response.json() as { providers?: ProviderHealthMap };
    cache = { at: Date.now(), providers: body?.providers || {} };
    return cache.providers;
  } catch (error) {
    console.error('Provider health read failed', error);
    return cache?.providers || {};
  }
}

/** Batched + deduped: latest outcome per provider, one DO write per flush.
 * Per-attempt reports (x2 keys) burned the subrequest ceiling mid-generation. */
const reportBuffer = new Map<string, AttemptOutcome>();
let reportEnv: Env | null = null;
let reportTimer: ReturnType<typeof setTimeout> | null = null;

export function reportProviderOutcome(env: Env, provider: string, outcome: AttemptOutcome): void {
  if (!healthStub(env)) return;
  reportBuffer.set(provider, outcome);
  reportEnv = env;
  if (!reportTimer) {
    reportTimer = setTimeout(() => { reportTimer = null; void flushProviderHealth(); }, 1500);
  }
}

/**
 * Wakes the object on a schedule that does not depend on any request. The object re-arms its own alarm when it has
 * none, so a run that ever dies without re-arming is picked up again within one cron tick instead of staying silent.
 */
export async function ensureProviderHealth(env: Env): Promise<void> {
  const stub = healthStub(env);
  if (!stub) return;
  try {
    await stub.fetch('https://provider-health/state');
    cache = null;
  } catch (error) {
    console.error('Provider health re-arm failed', error);
  }
}

/** Runs every configured provider's probe now and returns the fresh state. Used by the admin card's button. */
export async function forceProbeNow(env: Env): Promise<ProviderHealthMap> {
  const stub = healthStub(env);
  if (!stub) return {};
  try {
    const response = await stub.fetch('https://provider-health/probe', { method: 'POST' });
    const body = await response.json() as { providers?: ProviderHealthMap };
    cache = { at: Date.now(), providers: body?.providers || {} };
    return cache.providers;
  } catch (error) {
    console.error('Provider probe failed', error);
    return cache?.providers || {};
  }
}

export async function flushProviderHealth(): Promise<void> {
  if (reportTimer) { clearTimeout(reportTimer); reportTimer = null; }
  if (reportBuffer.size && reportEnv) {
    const stub = healthStub(reportEnv);
    const reports = [...reportBuffer].map(([provider, outcome]) => ({ provider, ...outcome }));
    reportBuffer.clear();
    if (stub) {
      const write = stub.fetch('https://provider-health/report', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ reports }),
      }).then(r => r.text()).then(() => { cache = null; }).catch(() => {});
      pending.add(write);
      void write.finally(() => { pending.delete(write); });
    }
  }
  if (pending.size) await Promise.allSettled([...pending]);
}

/** Test hook: the cache outlives a request, so a test starts from a clean slate. */
export function resetProviderHealthCache(): void {
  cache = null;
}
