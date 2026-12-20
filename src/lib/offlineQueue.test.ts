// @vitest-environment jsdom
import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  enqueueOfflineEvent,
  flushOfflineQueue,
  pendingOfflineCount,
  registerOfflineHandler,
  resetOfflineQueueForTests,
} from './offlineQueue';

describe('offlineQueue', () => {
  beforeEach(() => {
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
    enqueueOfflineEvent('mini_game_play', { game: 'word_hunter', score: 120 });
    enqueueOfflineEvent('mini_game_play', { game: 'cosmic_match', score: 80 });
    expect(pendingOfflineCount()).toBe(2);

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

  it('a dead road keeps the event and stops the flush in order', async () => {
    const seen: string[] = [];
    let roadOpen = false;
    registerOfflineHandler('game_stars', async (event) => {
      seen.push(String(event.payload.game));
      return roadOpen ? 'done' : 'retry';
    });
    enqueueOfflineEvent('game_stars', { game: 'a', level: 1, stars: 3 });
    enqueueOfflineEvent('game_stars', { game: 'b', level: 1, stars: 3 });

    expect(await flushOfflineQueue()).toBe(0);
    expect(seen).toEqual(['a']);
    expect(pendingOfflineCount()).toBe(2);

    roadOpen = true;
    expect(await flushOfflineQueue()).toBe(2);
    expect(seen).toEqual(['a', 'a', 'b']);
    expect(pendingOfflineCount()).toBe(0);
  });

  it('server refusals eventually drop instead of blocking forever', async () => {
    registerOfflineHandler('game_stars', async () => 'retry-counted');
    enqueueOfflineEvent('game_stars', { game: 'nope', level: 1, stars: 3 });
    for (let i = 0; i < 15; i++) await flushOfflineQueue();
    expect(pendingOfflineCount()).toBe(0);
  });
});
