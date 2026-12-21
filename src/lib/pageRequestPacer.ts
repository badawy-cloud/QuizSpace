/**
 * Space the page requests by the worker's own rate limit.
 *
 * The worker refuses an "expensive" AI call after 8 in a 60-second window
 * (`RL_EXPENSIVE_AUTH`, mirrored in `RATE_LIMIT_POLICIES.expensive.authenticated`), and
 * `/api/ai/generate-from-transcription` is one of those calls. A scanned paper is read a page at a
 * time, so an eleven-page paper sent with the old 0.9-second spacing spent eleven requests inside
 * twenty seconds and the limiter refused everything after the eighth: the customer got an empty
 * editor and "too many requests", which is not something they can act on.
 *
 * So the pacer keeps a minimum interval of one window divided by the limit - 7.5 seconds - and when
 * a 429 does arrive it holds the next request for a full window rather than retrying into the same
 * refusal.
 */

/** The window and limit the worker enforces for an expensive AI call by a signed-in user. */
export const EXPENSIVE_WINDOW_MS = 60_000;
export const EXPENSIVE_LIMIT = 8;
/** One request per slot of the window: 60 s / 8 = 7.5 s. */
export const MIN_REQUEST_INTERVAL_MS = Math.ceil(EXPENSIVE_WINDOW_MS / EXPENSIVE_LIMIT);

export interface PacerOptions {
  minIntervalMs?: number;
  windowMs?: number;
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
}

const defaultSleep = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms));

export class PageRequestPacer {
  private readonly minIntervalMs: number;
  private readonly windowMs: number;
  private readonly now: () => number;
  private readonly sleep: (ms: number) => Promise<void>;
  private lastRequestAt = 0;
  private blockedUntil = 0;
  /** How many times the worker has refused this run, for the card and the logs. */
  refusals = 0;

  constructor(options: PacerOptions = {}) {
    this.minIntervalMs = options.minIntervalMs ?? MIN_REQUEST_INTERVAL_MS;
    this.windowMs = options.windowMs ?? EXPENSIVE_WINDOW_MS;
    this.now = options.now ?? (() => Date.now());
    this.sleep = options.sleep ?? defaultSleep;
  }

  /** Wait until this run may make its next request. */
  async beforeRequest(): Promise<void> {
    const at = this.now();
    const next = Math.max(this.lastRequestAt + this.minIntervalMs, this.blockedUntil);
    if (next > at) await this.sleep(next - at);
    this.lastRequestAt = this.now();
  }

  /** The worker said 429: hold the next request for a whole window. */
  onRateLimited(): void {
    this.refusals += 1;
    this.blockedUntil = this.now() + this.windowMs;
  }

  /** The longest a run of `pages` page requests needs, so the caller can say what it is doing. */
  estimatedDurationMs(pages: number): number {
    return Math.max(0, pages - 1) * this.minIntervalMs;
  }
}

/** Whether a thrown error is the worker's rate-limit refusal rather than a real failure. */
export function isRateLimitedError(error: unknown): boolean {
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /too many requests|\b429\b/i.test(message);
}
