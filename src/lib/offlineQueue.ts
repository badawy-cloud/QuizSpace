/**
 * The web outbox: everything the member did that the server still has
 * to judge — a finished game run and its stars, a quiz attempt, a
 * cleared secret-word stage, a notification marked read, a bookmark.
 *
 * The queue only carries the intent (game + score, answers + attempt
 * key); coins, stars and scores are decided by the server when the
 * event lands, never invented in the browser. One-shot stations (lucky
 * wheel, mystery box) are deliberately never queued: the server rolls
 * their prize once a day, and a queued claim could spend tomorrow's
 * spin. Those stay online-only.
 *
 * Every event carries a stable id that doubles as its idempotency key:
 * it is minted once, before the first send attempt, and every retry —
 * after a lost response, a killed tab, a duplicate flush — presents
 * the same key, so the server can answer "already judged" instead of
 * paying twice.
 *
 * Sync triggers, in the order they usually fire: enqueue while online
 * (immediate attempt), the `online` event, the page becoming visible
 * or focused again, a backoff timer for the next due event, and the
 * service worker's Background Sync wake-up (see public/sw.js). The
 * worker cannot flush by itself — the Supabase session lives in
 * localStorage, which workers cannot read — so its sync event wakes
 * any open page; with no page open the queue waits for the next visit,
 * which is the honest limit of web background sync here.
 */

export type OfflineEventType =
  | 'mini_game_play'
  | 'game_stars'
  | 'quiz_attempt'
  | 'secret_word_clear'
  | 'notification_read'
  | 'notification_read_all'
  | 'notification_dismiss'
  | 'bookmark_add'
  | 'bookmark_remove'
  | 'notification_prefs';

export interface OfflineEvent {
  /** Stable across retries; also the server idempotency key. */
  id: string;
  type: OfflineEventType;
  payload: Record<string, unknown>;
  createdAt: number;
  attempts: number;
  /** Every failed send, counted or not; drives the backoff clock. */
  failures: number;
  /** Lower flushes first. Quiz results before rewards before housekeeping. */
  priority: number;
  /** Epoch ms before which a timer flush must not retry this event. */
  nextAttemptAt: number;
}

export type OfflineFlushOutcome = 'done' | 'retry' | 'retry-counted' | 'drop';
export type OfflineEventHandler = (event: OfflineEvent) => Promise<OfflineFlushOutcome>;

const STORAGE_KEY = 'quizspace-offline-queue-v1';
const MAX_EVENTS = 500;
/** Server-side refusals retry this many times before dropping. */
const MAX_ATTEMPTS = 12;
/** Backoff: 5s doubling to a 15-minute ceiling, plus jitter. */
const BACKOFF_BASE_MS = 5_000;
const BACKOFF_CAP_MS = 15 * 60_000;

const PRIORITY: Record<OfflineEventType, number> = {
  quiz_attempt: 0,
  mini_game_play: 1,
  game_stars: 1,
  secret_word_clear: 1,
  notification_read: 2,
  notification_read_all: 2,
  notification_dismiss: 2,
  bookmark_add: 2,
  bookmark_remove: 2,
  notification_prefs: 2,
};

const handlers = new Map<OfflineEventType, OfflineEventHandler>();
const pendingListeners = new Set<(count: number) => void>();
let flushing = false;
let flushAgain = false;
let inFlightFlush: Promise<number> | null = null;
let started = false;
let retryTimer: ReturnType<typeof setTimeout> | null = null;

export function isOnline(): boolean {
  return typeof navigator === 'undefined' ? true : navigator.onLine !== false;
}

/** Delay before retry number `attempts` (1-based), capped, with jitter. */
export function backoffDelayMs(attempts: number, random: () => number = Math.random): number {
  const grown = BACKOFF_BASE_MS * 2 ** Math.max(0, attempts - 1);
  const capped = Math.min(grown, BACKOFF_CAP_MS);
  return Math.round(capped * (0.8 + random() * 0.4));
}

function readQueue(): OfflineEvent[] {
  if (typeof window === 'undefined') return [];
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed
      .filter(
        (row): row is Record<string, unknown> =>
          row && typeof row.id === 'string' && typeof row.type === 'string' && row.payload && typeof row.payload === 'object',
      )
      .map((row) => ({
        id: row.id as string,
        type: row.type as OfflineEventType,
        payload: row.payload as Record<string, unknown>,
        createdAt: Number(row.createdAt) || 0,
        attempts: Number(row.attempts) || 0,
        failures: Number(row.failures) || 0,
        priority: Number.isFinite(Number(row.priority)) ? Number(row.priority) : (PRIORITY[row.type as OfflineEventType] ?? 2),
        nextAttemptAt: Number(row.nextAttemptAt) || 0,
      }));
  } catch {
    return [];
  }
}

function writeQueue(events: OfflineEvent[]): void {
  if (typeof window !== 'undefined') {
    try {
      window.localStorage.setItem(STORAGE_KEY, JSON.stringify(events));
    } catch {
      // Storage full/blocked: the intent is lost, which is where it was
      // before offline mode existed. Never crash the game over it.
    }
  }
  for (const listener of pendingListeners) listener(events.length);
  scheduleRetryTimer(events);
}

/** Arms one timer for the earliest backed-off event, if any. */
function scheduleRetryTimer(events: OfflineEvent[]): void {
  if (typeof window === 'undefined') return;
  if (retryTimer) {
    clearTimeout(retryTimer);
    retryTimer = null;
  }
  const now = Date.now();
  const nextDue = events
    .map((event) => event.nextAttemptAt)
    .filter((at) => at > now)
    .sort((a, b) => a - b)[0];
  if (!nextDue) return;
  retryTimer = setTimeout(() => {
    retryTimer = null;
    void flushOfflineQueue();
  }, Math.min(nextDue - now, BACKOFF_CAP_MS));
}

export function pendingOfflineCount(): number {
  return readQueue().length;
}

export function subscribePendingOffline(listener: (count: number) => void): () => void {
  pendingListeners.add(listener);
  listener(pendingOfflineCount());
  return () => pendingListeners.delete(listener);
}

export function newOfflineEventId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `off-${crypto.randomUUID()}`;
  }
  return `off-${Date.now()}-${Math.random().toString(36).slice(2, 14)}`;
}

/**
 * Queues one intent. A payload carrying `dedupe_key` replaces any
 * waiting event with the same key, so re-saving one quiz attempt
 * offline never queues it twice. `id` lets a caller that already tried
 * (and may have landed) queue the retry under the very key the first
 * attempt presented, which is what makes the replay idempotent.
 */
export function enqueueOfflineEvent(
  type: OfflineEventType,
  payload: Record<string, unknown>,
  options: { id?: string } = {},
): OfflineEvent {
  const events = readQueue();
  const dedupeKey = typeof payload.dedupe_key === 'string' ? payload.dedupe_key : '';
  const kept = dedupeKey
    ? events.filter((event) => !(event.type === type && event.payload.dedupe_key === dedupeKey))
    : events;
  const event: OfflineEvent = {
    id: options.id || newOfflineEventId(),
    type,
    payload,
    createdAt: Date.now(),
    attempts: 0,
    failures: 0,
    priority: PRIORITY[type] ?? 2,
    nextAttemptAt: 0,
  };
  kept.push(event);
  while (kept.length > MAX_EVENTS) kept.shift();
  writeQueue(kept);
  requestBackgroundSync();
  // Queued while the road is open (a send that just failed, not a dead
  // connection): try now instead of waiting for a reconnect that is
  // never coming because we never went offline.
  if (isOnline()) void flushOfflineQueue({ force: true });
  return event;
}

export function registerOfflineHandler(type: OfflineEventType, handler: OfflineEventHandler): void {
  handlers.set(type, handler);
}

/**
 * Sends every due event, highest priority then oldest first. One event
 * that cannot land backs off on its own clock and the rest still go:
 * a single poisoned result used to block everything queued behind it
 * until the next reconnect, which read as "sync barely works".
 * `force` (reconnect, page visible again, fresh enqueue) ignores the
 * backoff clock because the road itself just changed. Returns how
 * many the server judged.
 */
export function flushOfflineQueue(options: { force?: boolean } = {}): Promise<number> {
  if (!isOnline()) return Promise.resolve(0);
  if (flushing && inFlightFlush) {
    // A flush is already walking the queue; make it walk once more so
    // events enqueued mid-flush are not left for the next trigger, and
    // hand the caller that same walk instead of a misleading zero.
    flushAgain = true;
    return inFlightFlush;
  }
  inFlightFlush = runFlush(options);
  return inFlightFlush;
}

async function runFlush(options: { force?: boolean }): Promise<number> {
  flushing = true;
  let judged = 0;
  try {
    do {
      flushAgain = false;
      const now = Date.now();
      const due = readQueue()
        .filter((event) => options.force || event.nextAttemptAt <= now)
        .sort((a, b) => a.priority - b.priority || a.createdAt - b.createdAt);
      for (const event of due) {
        const handler = handlers.get(event.type);
        if (!handler) continue;
        let outcome: OfflineFlushOutcome;
        try {
          outcome = await handler(event);
        } catch {
          outcome = 'retry';
        }
        const events = readQueue();
        if (!events.some((row) => row.id === event.id)) continue;
        if (outcome === 'done' || outcome === 'drop') {
          writeQueue(events.filter((row) => row.id !== event.id));
          if (outcome === 'done') judged += 1;
          continue;
        }
        const attempts = event.attempts + (outcome === 'retry-counted' ? 1 : 0);
        const failures = event.failures + 1;
        if (outcome === 'retry-counted' && attempts > MAX_ATTEMPTS) {
          writeQueue(events.filter((row) => row.id !== event.id));
          continue;
        }
        writeQueue(
          events.map((row) =>
            row.id === event.id
              ? { ...row, attempts, failures, nextAttemptAt: Date.now() + backoffDelayMs(failures) }
              : row,
          ),
        );
      }
    } while (flushAgain);
    return judged;
  } finally {
    flushing = false;
    inFlightFlush = null;
    scheduleRetryTimer(readQueue());
  }
}

/**
 * Asks the service worker to wake us when connectivity returns, even
 * if this tab is backgrounded. Chromium-only and best-effort: where
 * Background Sync does not exist, the online/visibility triggers and
 * the backoff timer carry the queue.
 */
function requestBackgroundSync(): void {
  if (typeof navigator === 'undefined' || !('serviceWorker' in navigator)) return;
  void navigator.serviceWorker.ready
    .then((registration) => {
      const sync = (registration as ServiceWorkerRegistration & {
        sync?: { register: (tag: string) => Promise<void> };
        periodicSync?: { register: (tag: string, options: { minInterval: number }) => Promise<void> };
      });
      return Promise.allSettled([
        sync.sync?.register('quizspace-outbox'),
        // Periodic wake-ups need an installed PWA and a permission the
        // browser grants by engagement; asking costs nothing where the
        // answer is no.
        sync.periodicSync?.register('quizspace-outbox-periodic', { minInterval: 15 * 60_000 }),
      ]);
    })
    .catch(() => undefined);
}

/**
 * Starts the sync watcher: flush now (a previous visit may have left
 * results waiting), on every return of the connection, and whenever
 * the member comes back to the page — opening the app should find
 * state already synced, and anything still waiting goes immediately
 * rather than on some later reconnect.
 */
export function startOfflineSync(): void {
  if (started || typeof window === 'undefined') return;
  started = true;
  const wake = () => void flushOfflineQueue({ force: true });
  window.addEventListener('online', wake);
  window.addEventListener('focus', wake);
  window.addEventListener('pageshow', wake);
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') wake();
  });
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.addEventListener('message', (message) => {
      if (message.data?.type === 'quizspace-outbox-sync') wake();
    });
  }
  requestBackgroundSync();
  wake();
}

/** Test seam: forget handlers/listeners between suites. */
export function resetOfflineQueueForTests(): void {
  handlers.clear();
  pendingListeners.clear();
  flushing = false;
  flushAgain = false;
  inFlightFlush = null;
  started = false;
  if (retryTimer) clearTimeout(retryTimer);
  retryTimer = null;
}
