/**
 * One read per key, shared by every caller, including when it fails.
 *
 * The profile read used to drop a failed entry so that "the next caller retries". With a dozen
 * callers on one page that is not a retry, it is a fan-out: every caller waiting on the failed
 * read issued its own request and ran its own retry ladder. Measured on an untouched arcade page:
 * 34 profile reads in 32 seconds, and one cold load logging 13 request timeouts.
 *
 * Here a failure is delivered to everyone who was waiting on that read, and the next read is not
 * allowed until a short backoff has passed. A success is still held for the TTL.
 */
export interface SingleFlightEntry<T> {
  /** When the read succeeded, 0 while it is still running or after a failure. */
  at: number;
  /** When the read failed, 0 when it did not. */
  failedAt: number;
  promise: Promise<T>;
}

export interface SingleFlightOptions {
  /** How long a successful result is reused. */
  ttlMs: number;
  /** How long after a failure the next read is refused. */
  failureBackoffMs: number;
  /** Injectable clock, for tests. */
  now?: () => number;
}

export interface SingleFlight<T> {
  get(key: string, run: () => Promise<T>): Promise<T>;
  /** Drop a settled entry; a read that is still running is kept, because dropping it only makes
   *  the caller that asked for it start the same bundle again. */
  invalidate(key: string): void;
  /** Same rule for every entry. */
  invalidateAll(): void;
  delete(key: string): void;
  clear(): void;
  size(): number;
}

export function createSingleFlight<T>(options: SingleFlightOptions): SingleFlight<T> {
  const entries = new Map<string, SingleFlightEntry<T>>();
  // Read the clock through the property, not a captured reference: a captured Date.now keeps the
  // real time after a test (or anything else) replaces it, and freshness then measures the wrong
  // thing without failing loudly.
  const now = options.now ?? (() => Date.now());

  return {
    get(key, run) {
      const existing = entries.get(key);
      if (existing) {
        const running = existing.at === 0 && existing.failedAt === 0;
        const fresh = existing.at > 0 && now() - existing.at < options.ttlMs;
        const coolingDown = existing.failedAt > 0 && now() - existing.failedAt < options.failureBackoffMs;
        if (running || fresh || coolingDown) return existing.promise;
        entries.delete(key);
      }

      const entry: SingleFlightEntry<T> = {
        at: 0,
        failedAt: 0,
        promise: Promise.resolve(undefined as unknown as T),
      };
      // Start the read in the caller's own tick. Deferring it by a microtask looks harmless, but the
      // boot path issues its first queries from here and a read that starts a tick late hands back a
      // page whose first requests have not gone out yet.
      let started: Promise<T>;
      try {
        started = Promise.resolve(run());
      } catch (error) {
        started = Promise.reject(error);
      }
      entry.promise = started.then(
        (value) => {
          entry.at = now();
          return value;
        },
        (error) => {
          // Keep the entry so the failure is shared, and so the backoff is measured from it.
          entry.failedAt = now();
          throw error;
        },
      );
      entries.set(key, entry);
      return entry.promise;
    },
    invalidate(key) {
      const entry = entries.get(key);
      if (!entry || entry.at !== 0 || entry.failedAt !== 0) entries.delete(key);
    },
    invalidateAll() {
      Array.from(entries.keys()).forEach((key) => {
        const entry = entries.get(key);
        if (!entry || entry.at !== 0 || entry.failedAt !== 0) entries.delete(key);
      });
    },
    delete(key) {
      entries.delete(key);
    },
    clear() {
      entries.clear();
    },
    size() {
      return entries.size;
    },
  };
}
