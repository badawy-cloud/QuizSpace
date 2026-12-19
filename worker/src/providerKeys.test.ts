import { beforeEach, describe, expect, it } from 'vitest';
import {
  KEY_POOL_SLOTS,
  KEY_REJECTED_PARK_MS,
  KEY_SUSPENDED_PARK_MS,
  msUntilUtcMidnight,
  ProviderKeyPoolError,
  hasProviderKeys,
  keyFailureKind,
  keyHealthSnapshot,
  keyParkMs,
  keyParkedUntil,
  keysForAttempt,
  parkKey,
  providerKeyPool,
  releaseKey,
  resetKeyHealth,
  scrubKeys,
  scrubProviderError,
} from './providerKeys';

/** Secrets arrive as plain properties on the worker's env; a test only needs the ones it sets. */
function envWith(values: Record<string, string>): Record<string, unknown> {
  return values;
}

function failure(message: string, status?: number, extra: Record<string, unknown> = {}) {
  const error = new Error(message) as Error & { status?: number };
  if (status !== undefined) error.status = status;
  return Object.assign(error, extra);
}

beforeEach(() => { resetKeyHealth(); });

describe('the provider key pool', () => {
  it('reads numbered secrets in order, then the list secret, then the original single key', () => {
    const pool = providerKeyPool(envWith({
      XKIRO_API_KEY_1: 'key-one',
      XKIRO_API_KEY_2: 'key-two',
      XKIRO_API_KEY_3: 'key-three',
      XKIRO_API_KEYS: 'list-a, list-b\nlist-c',
      XKIRO_API_KEY: 'legacy-key',
    }), 'xkiro');

    expect(pool.map(entry => entry.key)).toEqual(['key-one', 'key-two', 'key-three', 'list-a', 'list-b', 'list-c', 'legacy-key']);
    expect(pool.map(entry => entry.index)).toEqual([1, 2, 3, 4, 5, 6, 7]);
    expect(pool.map(entry => entry.secretName)).toEqual([
      'XKIRO_API_KEY_1', 'XKIRO_API_KEY_2', 'XKIRO_API_KEY_3', 'XKIRO_API_KEYS', 'XKIRO_API_KEYS', 'XKIRO_API_KEYS', 'XKIRO_API_KEY',
    ]);
  });

  it('does not shift or invent a key when a slot is empty', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY_1: 'key-one', XKIRO_API_KEY_3: 'key-three' }), 'xkiro');
    expect(pool.map(entry => entry.key)).toEqual(['key-one', 'key-three']);
    expect(pool.map(entry => entry.index)).toEqual([1, 2]);
  });

  it('counts a key configured twice once, where it appears first', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY_2: 'same-key', XKIRO_API_KEY: 'same-key' }), 'xkiro');
    expect(pool.map(entry => entry.key)).toEqual(['same-key']);
    expect(pool[0].secretName).toBe('XKIRO_API_KEY_2');
  });

  it('is a pool of one for the original single-key setup', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY: 'only-key' }), 'xkiro');
    expect(pool).toHaveLength(1);
    expect(pool[0]).toMatchObject({ index: 1, secretName: 'XKIRO_API_KEY' });
    expect(hasProviderKeys(envWith({ XKIRO_API_KEY: 'only-key' }), 'xkiro')).toBe(true);
  });

  it('is empty without a key, and keeps each provider on its own secrets', () => {
    expect(providerKeyPool(envWith({}), 'xkiro')).toEqual([]);
    expect(hasProviderKeys(envWith({}), 'xkiro')).toBe(false);
    const inception = providerKeyPool(envWith({ INCEPTION_API_KEY: 'inc', XKIRO_API_KEY_1: 'xk' }), 'inception');
    expect(inception.map(entry => entry.key)).toEqual(['inc']);
    expect(providerKeyPool(envWith({}), 'unknown-provider')).toEqual([]);
  });

  it('stops at the declared number of slots', () => {
    const secrets: Record<string, string> = {};
    for (let slot = 1; slot <= KEY_POOL_SLOTS + 5; slot += 1) secrets[`XKIRO_API_KEY_${slot}`] = `key-${slot}`;
    expect(providerKeyPool(envWith(secrets), 'xkiro')).toHaveLength(KEY_POOL_SLOTS);
  });

  it('never puts a key value in what it reports about the pool', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY_1: 'secret-value-one', XKIRO_API_KEY_2: 'secret-value-two' }), 'xkiro');
    parkKey('xkiro', 1, 60_000);
    const health = JSON.stringify(keyHealthSnapshot());
    expect(health).toContain('"1"');
    expect(health).not.toContain('secret-value');
    expect(JSON.stringify(pool.map(entry => ({ provider: entry.provider, index: entry.index, secretName: entry.secretName }))))
      .not.toContain('secret-value');
  });
});

describe('which key answers next', () => {
  it('skips a parked key and keeps the order of the rest', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY_1: 'one', XKIRO_API_KEY_2: 'two', XKIRO_API_KEY_3: 'three' }), 'xkiro');
    parkKey('xkiro', 2, 60_000);
    const plan = keysForAttempt('xkiro', pool);
    expect(plan.allParked).toBe(false);
    expect(plan.attempt.map(entry => entry.index)).toEqual([1, 3]);
    expect(keyParkedUntil('xkiro', 2)).toBeGreaterThan(Date.now());
  });

  it('gives the least-parked key one honest last try when every key is parked', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY_1: 'one', XKIRO_API_KEY_2: 'two' }), 'xkiro');
    parkKey('xkiro', 1, 60_000);
    parkKey('xkiro', 2, 5_000);
    const plan = keysForAttempt('xkiro', pool);
    expect(plan.allParked).toBe(true);
    expect(plan.attempt.map(entry => entry.index)).toEqual([2]);
  });

  it('makes a key available again as soon as it answers', () => {
    const pool = providerKeyPool(envWith({ XKIRO_API_KEY_1: 'one' }), 'xkiro');
    parkKey('xkiro', 1, 60_000);
    expect(keysForAttempt('xkiro', pool).allParked).toBe(true);
    releaseKey('xkiro', 1);
    expect(keyParkedUntil('xkiro', 1)).toBeNull();
    expect(keysForAttempt('xkiro', pool).attempt.map(entry => entry.index)).toEqual([1]);
  });
});

describe('which failures belong to a key', () => {
  it('treats a rate limit as the key\'s', () => {
    expect(keyFailureKind(failure('xkiro failed', 429))).toBe('rate');
    expect(keyFailureKind(failure('too many requests'))).toBe('rate');
  });

  it('treats a spent quota as the key\'s', () => {
    expect(keyFailureKind(failure('payment required', 402))).toBe('quota');
    expect(keyFailureKind(failure('monthly quota exceeded'))).toBe('quota');
    expect(keyFailureKind(failure('insufficient credit balance'))).toBe('quota');
  });

  it('treats a rejected key as the key\'s', () => {
    expect(keyFailureKind(failure('unauthorized', 401))).toBe('auth');
    expect(keyFailureKind(failure('forbidden', 403))).toBe('auth');
    expect(keyFailureKind(failure('invalid api key'))).toBe('auth');
  });

  it('leaves a broken request or a provider fault where it is', () => {
    expect(keyFailureKind(failure('xkiro failed (400)', 400))).toBeNull();
    expect(keyFailureKind(failure('xkiro failed (500)', 500))).toBeNull();
    expect(keyFailureKind(failure('returned an empty response'))).toBeNull();
    expect(keyFailureKind(failure('fetch failed'))).toBeNull();
    expect(keyFailureKind(null)).toBeNull();
  });

  it('parks a suspended account for a day instead of retrying a dead key all day', () => {
    const suspended = failure('xkiro cohere/command-a-plus failed (403)', 403, { errorCode: 'account_suspended', body: '{"error":{"message":"This account has been suspended"}}' });
    expect(keyFailureKind(suspended)).toBe('auth');
    expect(keyParkMs(suspended)).toBe(KEY_SUSPENDED_PARK_MS);
    // The same refusal without the header still reads as a suspension from the body.
    expect(keyParkMs(failure('xkiro failed (403)', 403, { body: 'this account has been suspended' }))).toBe(KEY_SUSPENDED_PARK_MS);
    // A plain rejected key is still a ten-minute park.
    expect(keyParkMs(failure('unauthorized', 401))).toBe(KEY_REJECTED_PARK_MS);
  });

  it('parks a spent daily allowance until the allowance resets', () => {
    const spent = failure('xkiro failed (429)', 429, { errorCode: 'free_token_quota_exceeded', shouldRetry: false });
    const wait = keyParkMs(spent);
    expect(wait).toBeGreaterThan(60_000);
    expect(wait).toBeLessThanOrEqual(24 * 60 * 60_000);
    expect(msUntilUtcMidnight(Date.UTC(2026, 11, 13, 23, 0, 0))).toBe(60 * 60_000);
  });

  it('parks a rate-limited key for its own retry-after, within sane bounds', () => {
    expect(keyParkMs(failure('429', 429, { retryAfterMs: 30_000 }))).toBe(30_000);
    expect(keyParkMs(failure('429', 429, { retryAfterMs: 1 }))).toBe(15_000);
    expect(keyParkMs(failure('429', 429, { retryAfterMs: 60 * 60_000 }))).toBe(15 * 60_000);
    expect(keyParkMs(failure('429', 429))).toBe(60_000);
    expect(keyParkMs(failure('unauthorized', 401))).toBe(10 * 60_000);
    expect(keyParkMs(failure('quota exceeded'))).toBe(15 * 60_000);
  });
});

describe('a key never leaves the pool', () => {
  it('scrubs a key and its prefix out of provider text', () => {
    const env = envWith({ XKIRO_API_KEY_1: 'xk-live-abcdef123456' });
    const text = 'upstream said: key xk-live-abcdef123456 is spent (prefix xk-live-)';
    const scrubbed = scrubKeys(env, text);
    expect(scrubbed).not.toContain('xk-live-abcdef123456');
    expect(scrubbed).not.toContain('xk-live-');
    expect(scrubbed).toContain('[redacted]');
  });

  it('scrubs an error before it reaches a log or a response', () => {
    const env = envWith({ XKIRO_API_KEY_1: 'xk-live-abcdef123456' });
    const error = failure('xKiro failed (401): bad key xk-live-abcdef123456', 401, { body: '{"error":"xk-live-abcdef123456"}' });
    const scrubbed = scrubProviderError(env, error) as unknown as Error & { body: string };
    expect(scrubbed.message).not.toContain('xk-live-abcdef123456');
    expect(scrubbed.body).not.toContain('xk-live-abcdef123456');
  });

  it('names the whole pool in its error, never a key', () => {
    const error = new ProviderKeyPoolError('xkiro', 11, 429, 'xKiro failed (429)');
    expect(error.message).toContain('11 keys');
    expect(error.message).toContain('429');
    expect(error.keysTried).toBe(11);
    expect(error.lastStatus).toBe(429);
  });
});
