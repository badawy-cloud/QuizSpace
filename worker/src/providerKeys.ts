/**
 * A provider's API keys as one pool.
 *
 * xKiro bills per key (1,000,000 tokens each), so one key is a ceiling: once it is spent every request that
 * needs it fails while the other ten sit idle. The pool holds every key the deployment has, hands out the
 * first key that is not parked, and parks a key that answered "rate limit", "quota" or "auth" instead of
 * spending the rest of the request on it.
 *
 * A key value never leaves this module's callers: everything that describes a key to a log, a response or a
 * diagnostic uses its position in the pool ("key 3"), never the key itself, not even a prefix of it. Provider
 * error bodies are scrubbed on the way out because some APIs echo the credential back.
 *
 * Where the keys come from, in the same secret store the worker already uses:
 *   XKIRO_API_KEY_1 .. XKIRO_API_KEY_24   one key per secret, in order
 *   XKIRO_API_KEYS                        one secret holding the list, separated by commas or newlines
 *   XKIRO_API_KEY                         the original single key; still works, and is the whole pool when alone
 * Every provider follows the same shape under its own base name (INCEPTION_API_KEY, GROQ_API_KEY, ...), so a
 * provider with one key is a pool of one and behaves exactly as it did before the pool existed.
 */

/** How many numbered secrets one provider may hold. Slots may be empty; a gap does not shift the keys after it. */
export const KEY_POOL_SLOTS = 24;

/** The original single-key secret of each provider, and the base of its numbered and list secrets. */
const BASE_SECRET: Record<string, string> = {
  xkiro: 'XKIRO_API_KEY',
  inception: 'INCEPTION_API_KEY',
  cerebras: 'CEREBRAS_API_KEY',
  groq: 'GROQ_API_KEY',
  zai: 'ZAI_API_KEY',
  nim: 'NVIDIA_NIM_API_KEY',
};

/** Rate limit with no `retry-after`: short park, because a pace refusal is usually a moment. */
export const KEY_RATE_LIMIT_PARK_MS = 60_000;
/** A rejected key: wrong, revoked or not entitled. Longer park, because retrying it is pure waste. */
export const KEY_REJECTED_PARK_MS = 10 * 60_000;
/** Spent quota or no credit: the key is out until the allowance resets, so it is parked until that reset. */
export const KEY_QUOTA_PARK_MS = 15 * 60_000;
/**
 * A suspended or closed account is not coming back inside a request cycle. Retrying it every ten minutes spends a
 * call per dead key per window for nothing, so it is parked for a day and only tried again after that.
 */
export const KEY_SUSPENDED_PARK_MS = 24 * 60 * 60_000;

/** Milliseconds until the next 00:00 UTC, the moment a daily allowance resets. */
export function msUntilUtcMidnight(now = Date.now()): number {
  const midnight = Date.UTC(new Date(now).getUTCFullYear(), new Date(now).getUTCMonth(), new Date(now).getUTCDate() + 1);
  return Math.max(60_000, midnight - now);
}

export type ProviderKey = {
  provider: string;
  /** 1-based position in the pool. The only name a key is ever described by outside this module. */
  index: number;
  /** The secret the value came from. Server log only; it names a secret, never a value. */
  secretName: string;
  key: string;
};

function secretValue(env: object, name: string): string {
  // Secrets arrive as plain string properties. The parameter is any env-shaped object so the extraction pipeline's
  // narrower env type can read the same pool without a cast; only property names the worker declares are read.
  const value = (env as unknown as Record<string, unknown>)[name];
  return typeof value === 'string' ? value.trim() : '';
}

function listValues(raw: string): string[] {
  return raw.split(/[\s,;]+/).map(value => value.trim()).filter(Boolean);
}

/**
 * Every key this deployment has for a provider, in the order it will be tried. Numbered secrets first (the
 * deliberate pool), then the list secret, then the original single key, which is therefore the last resort
 * rather than the first thing every request burns. Duplicates collapse to their first position.
 */
export function providerKeyPool(env: object, provider: string): ProviderKey[] {
  const base = BASE_SECRET[provider];
  if (!base) return [];
  const seen = new Set<string>();
  const keys: ProviderKey[] = [];
  const add = (key: string, secretName: string) => {
    if (!key || seen.has(key)) return;
    seen.add(key);
    keys.push({ provider, index: keys.length + 1, secretName, key });
  };
  for (let slot = 1; slot <= KEY_POOL_SLOTS; slot += 1) {
    const name = `${base}_${slot}`;
    add(secretValue(env, name), name);
  }
  for (const value of listValues(secretValue(env, `${base}S`))) add(value, `${base}S`);
  add(secretValue(env, base), base);
  return keys;
}

/** True when this deployment can reach the provider at all: one key or many, the answer is the same. */
export function hasProviderKeys(env: object, provider: string): boolean {
  return providerKeyPool(env, provider).length > 0;
}

// ---------------------------------------------------------------------------------------------------------
// Per-key health. In memory, per isolate: see the note in the README about a worker restart.
// ---------------------------------------------------------------------------------------------------------

const parkedKeys = new Map<string, number>();

function parkId(provider: string, index: number) {
  return `${provider}:${index}`;
}

/** Keep one spent key from being the first thing every request in this isolate tries. */
export function parkKey(provider: string, index: number, waitMs: number): void {
  if (parkedKeys.size > 256) {
    const now = Date.now();
    for (const [id, until] of parkedKeys) if (until <= now) parkedKeys.delete(id);
  }
  parkedKeys.set(parkId(provider, index), Date.now() + Math.max(1_000, Math.round(waitMs)));
}

/** A key that just answered is available again, whatever an earlier request thought of it. */
export function releaseKey(provider: string, index: number): void {
  parkedKeys.delete(parkId(provider, index));
}

/** When this key may be tried again, or null when it is available now. */
export function keyParkedUntil(provider: string, index: number): number | null {
  const until = parkedKeys.get(parkId(provider, index));
  if (!until) return null;
  if (until > Date.now()) return until;
  parkedKeys.delete(parkId(provider, index));
  return null;
}

/** Test hook: key health outlives a single request, so a test starts from a clean slate. */
export function resetKeyHealth(): void {
  parkedKeys.clear();
}

/** Which keys are parked and until when, by provider and pool position. Never contains a key value. */
export function keyHealthSnapshot(): Record<string, Record<string, number>> {
  const now = Date.now();
  const snapshot: Record<string, Record<string, number>> = {};
  for (const [id, until] of parkedKeys) {
    if (until <= now) { parkedKeys.delete(id); continue; }
    const separator = id.lastIndexOf(':');
    const provider = id.slice(0, separator);
    const index = id.slice(separator + 1);
    (snapshot[provider] ||= {})[index] = until;
  }
  return snapshot;
}

export type KeyAttemptPlan = {
  /** Keys to try, in pool order. */
  attempt: ProviderKey[];
  /**
   * True when every key is parked and `attempt` holds only the key whose park ends soonest: one honest last
   * try, so a request never fails on a guess about the future.
   */
  allParked: boolean;
};

/**
 * The keys to try for one request. Parked keys are skipped, which is what stops a burst of sections from all
 * landing on the key that just said no. With every key parked, the least-parked one gets one attempt.
 */
export function keysForAttempt(provider: string, keys: ProviderKey[]): KeyAttemptPlan {
  const available = keys.filter(entry => keyParkedUntil(provider, entry.index) === null);
  if (available.length) return { attempt: available, allParked: false };
  const soonest = keys
    .map(entry => ({ entry, until: keyParkedUntil(provider, entry.index) ?? 0 }))
    .sort((left, right) => left.until - right.until)[0];
  return { attempt: soonest ? [soonest.entry] : [], allParked: true };
}

// ---------------------------------------------------------------------------------------------------------
// Which failures belong to a key, and how long to park it.
// ---------------------------------------------------------------------------------------------------------

export type KeyFailureKind = 'rate' | 'quota' | 'auth';

const RATE_PATTERN = /429|rate limit|rate-limit|too many requests|slow down|retry later/i;
/** Refusals that will not change by waiting a few minutes: a suspended account, a revoked key, a plan the key lacks. */
const PERMANENT_PATTERN = /suspended|banned|disabled|revoked|account (?:is )?closed|plan_upgrade_required|not entitled/i;
const QUOTA_PATTERN = /402|quota|insufficient (?:funds|credits|balance)|no credit|credit balance|out of tokens|exceeded your|payment required/i;
const AUTH_PATTERN = /401|403|unauthori[sz]ed|forbidden|invalid api key|api key (?:is )?(?:invalid|expired|revoked)|incorrect api key|authentication failed/i;

/**
 * Whether this failure is the key's (pace, quota, auth) or the request's. Only a key's failure moves to the
 * next key; a 400, a 5xx or an empty completion would fail identically on all eleven, so it stops here.
 */
export function keyFailureKind(error: unknown): KeyFailureKind | null {
  const status = (error as { status?: unknown } | null)?.status;
  const code = typeof status === 'number' ? status : null;
  const message = error instanceof Error ? error.message : String(error ?? '');
  const body = (error as { body?: unknown } | null)?.body;
  const errorCode = (error as { errorCode?: unknown } | null)?.errorCode;
  const text = `${message} ${typeof body === 'string' ? body : ''} ${typeof errorCode === 'string' ? errorCode : ''}`;
  if (code === 429 || RATE_PATTERN.test(text)) return 'rate';
  if (code === 402 || QUOTA_PATTERN.test(text)) return 'quota';
  if (code === 401 || code === 403 || AUTH_PATTERN.test(text)) return 'auth';
  return null;
}

export function isKeyPaceFailure(error: unknown): boolean {
  return keyFailureKind(error) !== null;
}

/** How long to leave a failed key alone. `retry-after` is the only honest source when the provider sent one. */
export function keyParkMs(error: unknown): number {
  const kind = keyFailureKind(error);
  const body = (error as { body?: unknown } | null)?.body;
  const errorCode = (error as { errorCode?: unknown } | null)?.errorCode;
  const text = `${error instanceof Error ? error.message : ''} ${typeof body === 'string' ? body : ''} ${typeof errorCode === 'string' ? errorCode : ''}`;
  // A refusal the provider itself marks as final, or a suspension, is not a burst to wait out.
  if ((error as { shouldRetry?: unknown } | null)?.shouldRetry === false && PERMANENT_PATTERN.test(text)) {
    return KEY_SUSPENDED_PARK_MS;
  }
  if (PERMANENT_PATTERN.test(text)) return KEY_SUSPENDED_PARK_MS;
  // A spent daily allowance comes back at 00:00 UTC, so that is when the key is worth asking again.
  if (/free_token_quota_exceeded|daily token cap|daily allowance/i.test(text)) return msUntilUtcMidnight();
  if (kind === 'rate') {
    const retryAfter = (error as { retryAfterMs?: unknown } | null)?.retryAfterMs;
    const wait = typeof retryAfter === 'number' && Number.isFinite(retryAfter) && retryAfter > 0
      ? retryAfter
      : KEY_RATE_LIMIT_PARK_MS;
    return Math.min(Math.max(wait, 15_000), 15 * 60_000);
  }
  if (kind === 'quota') return KEY_QUOTA_PARK_MS;
  return KEY_REJECTED_PARK_MS;
}

// ---------------------------------------------------------------------------------------------------------
// Nothing that leaves this module may carry a key.
// ---------------------------------------------------------------------------------------------------------

/**
 * Remove every known key from a piece of text, and the first eight characters of each as well: some APIs echo
 * a key prefix in their error body, and a prefix in a response or a log is still a leak.
 */
export function scrubKeys(env: object, text: string): string {
  if (!text) return text;
  let out = text;
  for (const provider of Object.keys(BASE_SECRET)) {
    for (const entry of providerKeyPool(env, provider)) {
      // A real key is far longer than this; a shorter value would only corrupt unrelated text.
      if (entry.key.length < 8) continue;
      out = out.split(entry.key).join('[redacted]');
      out = out.split(entry.key.slice(0, 8)).join('[redacted]');
    }
  }
  return out;
}

/** Scrub an error in place before it reaches a log, a response or the admin card. */
export function scrubProviderError<T>(env: object, error: T): T {
  if (error instanceof Error) {
    const withBody = error as Error & { body?: unknown };
    withBody.message = scrubKeys(env, withBody.message);
    if (typeof withBody.body === 'string') withBody.body = scrubKeys(env, withBody.body);
  }
  return error;
}

/**
 * Every key of the provider answered with a key failure. It is one error for the whole pool rather than the
 * last key's, so a reader can tell "all eleven keys are spent" from "key 11 said no" without a key in sight.
 */
export class ProviderKeyPoolError extends Error {
  constructor(
    readonly provider: string,
    readonly keysTried: number,
    readonly lastStatus: number | null,
    lastMessage: string,
  ) {
    super(`${provider} key pool exhausted after ${keysTried} key${keysTried === 1 ? '' : 's'}${lastStatus ? ` (last: ${lastStatus})` : ''}: ${lastMessage.slice(0, 300)}`);
    this.name = 'ProviderKeyPoolError';
  }
}
