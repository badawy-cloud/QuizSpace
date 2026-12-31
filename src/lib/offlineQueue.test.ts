// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  backoffDelayMs,
  enqueueOfflineEvent,
  flushOfflineQueue,
  pendingOfflineCount,
  registerOfflineHandler,
  resetOfflineQueueForTests,
} from './offlineQueue';

describe('offlineQueue', () => {
  const setOnline = (online: boolean) =>
    Object.defineProperty(window.navigator, 'onLine', { value: online, configurable: true });

  beforeEach(() => {
    setOnline(true);
    resetOfflineQueueForTests();
    window.localStorage.clear();
    vi.restoreAllMocks();
  });

  it('queues, persists and flushes in order', async () => {
    const sent: string[] = [];
    registerOfflineHandler('mini_game_play', async (event) => {
      sent.push(`${event.payload.game}:${event.payload.score}`);
      return 'done';
    });
    setOnline(false);
    enqueueOfflineEvent('mini_game_play', { game: 'word_hunter', score: 120 });
    enqueueOfflineEvent('mini_game_play', { game: 'cosmic_match', score: 80 });
    expect(pendingOfflineCount()).toBe(2);
    setOnline(true);

    const judged = await flushOfflineQueue();
    expect(judged).toBe(2);
    expect(sent).toEqual(['word_hunter:120', 'cosmic_match:80']);
    expect(pendingOfflineCount()).toBe(0);
  });

  it('dedupe replaces a re-saved attempt instead of queueing it twice', async () => {
    enqueueOfflineEvent('quiz_attempt', { quizId: 'q1', dedupe_key: 'quiz_attempt_a1' });
    enqueueOfflineEvent('quiz_attempt', { quizId: 'q1', dedupe_key: 'quiz_attempt_a1' });
    expect(pendingOfflineCount()).toBe(1);
  });

  it('one stuck event backs off alone and never blocks the queue behind it', async () => {
    const seen: string[] = [];
    let roadOpen = false;
    registerOfflineHandler('game_stars', async (event) => {
      seen.push(String(event.payload.game));
      return roadOpen || event.payload.game === 'b' ? 'done' : 'retry';
    });
    setOnline(false);
    enqueueOfflineEvent('game_stars', { game: 'a', level: 1, stars: 3 });
    enqueueOfflineEvent('game_stars', { game: 'b', level: 1, stars: 3 });
    setOnline(true);

    // b lands even though a, queued first, cannot: a poisoned result
    // blocking everything behind it was the "sync barely works" bug.
    expect(await flushOfflineQueue({ force: true })).toBe(1);
    expect(seen).toEqual(['a', 'b']);
    expect(pendingOfflineCount()).toBe(1);

    // a is on its backoff clock: a plain timer flush leaves it alone…
    expect(await flushOfflineQueue()).toBe(0);
    expect(seen).toEqual(['a', 'b']);

    // …and a forced flush (reconnect / page visible) retries it at once.
    roadOpen = true;
    expect(await flushOfflineQueue({ force: true })).toBe(1);
    expect(pendingOfflineCount()).toBe(0);
  });

  it('flushes quiz results before rewards before housekeeping', async () => {
    const seen: string[] = [];
    for (const type of ['notification_read', 'mini_game_play', 'quiz_attempt'] as const) {
      registerOfflineHandler(type, async (event) => {
        seen.push(event.type);
        return 'done';
      });
    }
    setOnline(false);
    enqueueOfflineEvent('notification_read', { notification_id: 'n1' });
    enqueueOfflineEvent('mini_game_play', { game: 'word_hunter', score: 10 });
    enqueueOfflineEvent('quiz_attempt', { quizId: 'q1', dedupe_key: 'quiz_attempt_a1' });
    setOnline(true);

    expect(await flushOfflineQueue({ force: true })).toBe(3);
    expect(seen).toEqual(['quiz_attempt', 'mini_game_play', 'notification_read']);
  });

  it('the queue survives a reload with ids and backoff intact', async () => {
    registerOfflineHandler('mini_game_play', async () => 'retry');
    setOnline(false);
    const event = enqueueOfflineEvent('mini_game_play', { game: 'word_hunter', score: 42 });
    setOnline(true);
    await flushOfflineQueue({ force: true });

    // A fresh read of the same storage is what the next visit sees:
    // same id (the idempotency key), failure counted, retry scheduled.
    const stored = JSON.parse(window.localStorage.getItem('quizspace-offline-queue-v1') || '[]');
    expect(stored).toHaveLength(1);
    expect(stored[0].id).toBe(event.id);
    expect(stored[0].failures).toBe(1);
    expect(stored[0].nextAttemptAt).toBeGreaterThan(Date.now());
  });

  it('backoff doubles to a fifteen-minute ceiling', () => {
    const noJitter = () => 0.5;
    expect(backoffDelayMs(1, noJitter)).toBe(5_000);
    expect(backoffDelayMs(2, noJitter)).toBe(10_000);
    expect(backoffDelayMs(30, noJitter)).toBe(15 * 60_000);
  });

  it('server refusals eventually drop instead of blocking forever', async () => {
    registerOfflineHandler('game_stars', async () => 'retry-counted');
    setOnline(false);
    enqueueOfflineEvent('game_stars', { game: 'nope', level: 1, stars: 3 });
    setOnline(true);
    for (let i = 0; i < 15; i++) await flushOfflineQueue({ force: true });
    expect(pendingOfflineCount()).toBe(0);
  });
});
