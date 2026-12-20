/**
 * The web outbox: things the member did offline that the server still
 * has to judge — a finished game run, its stars, a quiz attempt.
 *
 * The queue only carries the intent (game + score, answers + attempt
 * key); coins, stars and scores are decided by the server when the
 * event lands, never invented in the browser. One-shot stations (lucky
 * wheel, mystery box) are deliberately never queued: the server rolls
 * their prize once a day, and a queued claim could spend tomorrow's
 * spin. Those stay online-only.
 */

export type OfflineEventType = 'mini_game_play' | 'game_stars' | 'quiz_attempt' | 'secret_word_clear';

export interface OfflineEvent {
  id: string;
  type: OfflineEventType;
  payload: Record<string, unknown>;
  createdAt: number;
  attempts: number;
}

export type OfflineFlushOutcome = 'done' | 'retry' | 'retry-counted' | 'drop';
export type OfflineEventHandler = (event: OfflineEvent) => Promise<OfflineFlushOutcome>;

const STORAGE_KEY = 'quizspace-offline-queue-v1';
const MAX_EVENTS = 500;
/** Server-side refusals retry this many reconnects before dropping. */
const MAX_ATTEMPTS = 12;

const handlers = new Map<OfflineEventType, OfflineEventHandler>();
const pendingListeners = new Set<(count: number) => void>();
let flushing = false;
let started = false;

export function isOnline(): boolean {
  return typeof navigator === 'undefined' ? true : navigator.onLine !== false;
}

function readQueue(): OfflineEvent[] {
  if (typeof window === 'undefined') return [];
  try {
    const raw = window.localStorage.getItem(STORAGE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter(
      (row): row is OfflineEvent =>
        row && typeof row.id === 'string' && typeof row.type === 'string' && row.payload && typeof row.payload === 'object',
    );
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
}

export function pendingOfflineCount(): number {
  return readQueue().length;
}

export function subscribePendingOffline(listener: (count: number) => void): () => void {
  pendingListeners.add(listener);
  listener(pendingOfflineCount());
  return () => pendingListeners.delete(listener);
}

function newId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `off-${crypto.randomUUID()}`;
  }
  return `off-${Date.now()}-${Math.random().toString(36).slice(2, 14)}`;
}

/**
 * Queues one intent. A payload carrying `dedupe_key` replaces any
 * waiting event with the same key, so re-saving one quiz attempt
 * offline never queues it twice.
 */
export function enqueueOfflineEvent(type: OfflineEventType, payload: Record<string, unknown>): OfflineEvent {
  const events = readQueue();
  const dedupeKey = typeof payload.dedupe_key === 'string' ? payload.dedupe_key : '';
  const kept = dedupeKey
    ? events.filter((event) => !(event.type === type && event.payload.dedupe_key === dedupeKey))
    : events;
  const event: OfflineEvent = {
    id: newId(),
    type,
    payload,
    createdAt: Date.now(),
    attempts: 0,
  };
  kept.push(event);
  while (kept.length > MAX_EVENTS) kept.shift();
  writeQueue(kept);
  return event;
}

export function registerOfflineHandler(type: OfflineEventType, handler: OfflineEventHandler): void {
  handlers.set(type, handler);
}

/**
 * Sends every waiting event, oldest first. Stops at the first event
 * that says the road is still closed, keeping order and not hammering
 * a dead connection once per event. Returns how many the server judged.
 */
export async function flushOfflineQueue(): Promise<number> {
  if (flushing || !isOnline()) return 0;
  flushing = true;
  let judged = 0;
  try {
    for (const event of readQueue()) {
      const handler = handlers.get(event.type);
      if (!handler) continue;
      let outcome: OfflineFlushOutcome;
      try {
        outcome = await handler(event);
      } catch {
        outcome = 'retry';
      }
      const events = readQueue();
      if (outcome === 'done' || outcome === 'drop') {
        writeQueue(events.filter((row) => row.id !== event.id));
        if (outcome === 'done') judged += 1;
        continue;
      }
      if (outcome === 'retry-counted') {
        const next = events
          .map((row) => (row.id === event.id ? { ...row, attempts: row.attempts + 1 } : row))
          .filter((row) => row.attempts <= MAX_ATTEMPTS);
        writeQueue(next);
      }
      return judged;
    }
    return judged;
  } finally {
    flushing = false;
  }
}

/**
 * Starts the reconnect watcher: flush now (a previous visit may have
 * left results waiting) and on every return of the connection.
 */
export function startOfflineSync(): void {
  if (started || typeof window === 'undefined') return;
  started = true;
  window.addEventListener('online', () => {
    void flushOfflineQueue();
  });
  void flushOfflineQueue();
}

/** Test seam: forget handlers/listeners between suites. */
export function resetOfflineQueueForTests(): void {
  handlers.clear();
  pendingListeners.clear();
  flushing = false;
  started = false;
}
