import { describe, expect, it } from 'vitest';
import {
  AgentPool,
  AgentPoolDuplicateError,
  AgentPoolQueueFullError,
  AgentPoolTimeoutError,
  agentPoolConfigFromEnv,
  planDailyLimit,
  PLAN_DAILY_LIMITS,
} from './agentPool';

const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));
const ctx = (n: number, extra: object = {}) => ({
  kind: 'cosmo' as const,
  requestId: `req-${n}`,
  uid: `m-anon-${n}`,
  conversationId: `cosmo-chat-${n}`,
  ...extra,
});

describe('isolated agent pool', () => {
  it('defaults to 4 concurrent agents and reads the configurable bound', () => {
    expect(agentPoolConfigFromEnv({})).toEqual({ concurrency: 4, maxQueue: 64 });
    expect(agentPoolConfigFromEnv({ AGENT_POOL_CONCURRENCY: '2', AGENT_POOL_MAX_QUEUE: '8' }))
      .toEqual({ concurrency: 2, maxQueue: 8 });
    expect(agentPoolConfigFromEnv({ AGENT_POOL_CONCURRENCY: '999' }).concurrency).toBe(16);
    expect(agentPoolConfigFromEnv({ AGENT_POOL_CONCURRENCY: 'x' }).concurrency).toBe(4);
  });

  it('plan daily limits are free10/silver50/gold150/diamond300', () => {
    expect(PLAN_DAILY_LIMITS).toEqual({ free: 10, silver: 50, gold: 150, diamond: 300 });
    expect(planDailyLimit('free')).toBe(10);
    expect(planDailyLimit('diamond')).toBe(300);
    expect(planDailyLimit('platinum')).toBeNull();
    expect(planDailyLimit(null)).toBeNull();
  });

  it('runs 5 simultaneous requests in parallel, bounded, each isolated to its own context', async () => {
    const pool = new AgentPool({ concurrency: 4, maxQueue: 64 });
    let running = 0;
    let maxRunning = 0;
    const seen: string[] = [];
    const results = await Promise.all([1, 2, 3, 4, 5].map(n => pool.run(ctx(n), async (_signal, context) => {
      running += 1;
      maxRunning = Math.max(maxRunning, running);
      // Each agent sees only its own ids — no other request leaks into it.
      expect(context.requestId).toBe(`req-${n}`);
      expect(context.uid).toBe(`m-anon-${n}`);
      expect(context.conversationId).toBe(`cosmo-chat-${n}`);
      seen.push(context.requestId);
      await sleep(30);
      running -= 1;
      return `answer-${n}-for-${context.conversationId}`;
    })));
    // Four ran at once, the fifth queued and then ran: parallel AND bounded.
    expect(maxRunning).toBe(4);
    expect(results).toEqual([1, 2, 3, 4, 5].map(n => `answer-${n}-for-cosmo-chat-${n}`));
    expect(new Set(seen).size).toBe(5);
    expect(pool.stats()).toMatchObject({ active: 0, queued: 0 });
  });

  it('serialises one chat lane in order while another chat runs in parallel', async () => {
    const pool = new AgentPool({ concurrency: 4 });
    const order: string[] = [];
    const lane = (name: string, delay: number) => pool.run(
      ctx(1, { requestId: name, laneKey: 'chat-a', isolationKey: name }),
      async () => { order.push(`start-${name}`); await sleep(delay); order.push(`end-${name}`); return name; },
    );
    const other = pool.run(ctx(2, { laneKey: 'chat-b' }), async () => {
      order.push('start-other'); await sleep(5); order.push('end-other'); return 'other';
    });
    await Promise.all([lane('first', 40), lane('second', 1), other]);
    // Same chat: second never starts before first ends, however fast it is.
    expect(order.indexOf('start-second')).toBeGreaterThan(order.indexOf('end-first'));
    // Different chat: it did not wait for chat-a.
    expect(order.indexOf('end-other')).toBeLessThan(order.indexOf('end-first'));
  });

  it('refuses the same isolation key twice at once', async () => {
    const pool = new AgentPool({ concurrency: 4 });
    const first = pool.run(ctx(1), async () => { await sleep(30); return 'one'; });
    await expect(pool.run(ctx(1), async () => 'two')).rejects.toBeInstanceOf(AgentPoolDuplicateError);
    await expect(first).resolves.toBe('one');
    // After it settles the key is free again.
    await expect(pool.run(ctx(1), async () => 'again')).resolves.toBe('again');
  });

  it('refuses honestly when the queue is full instead of waiting in silence', async () => {
    const pool = new AgentPool({ concurrency: 1, maxQueue: 1 });
    const first = pool.run(ctx(1), async () => { await sleep(40); return 1; });
    const second = pool.run(ctx(2), async () => 2);
    await expect(pool.run(ctx(3), async () => 3)).rejects.toBeInstanceOf(AgentPoolQueueFullError);
    await expect(Promise.all([first, second])).resolves.toEqual([1, 2]);
  });

  it('times out a hung job, aborts it, and holds the slot until it settles', async () => {
    const pool = new AgentPool({ concurrency: 1 });
    let aborted = false;
    const hung = pool.run(ctx(1), async signal => {
      signal.addEventListener('abort', () => { aborted = true; });
      await sleep(80);
      return 'late';
    }, { timeoutMs: 20 });
    await expect(hung).rejects.toBeInstanceOf(AgentPoolTimeoutError);
    expect(aborted).toBe(true);
    // The caller is released to fall back, but the slot is still occupied by
    // the hung work: a second job queues behind it rather than exceeding
    // the bound, then runs once the hung job settles.
    expect(pool.stats().active).toBe(1);
    await expect(pool.run(ctx(2), async () => 'next', { queueTimeoutMs: 500 })).resolves.toBe('next');
    expect(pool.stats().active).toBe(0);
  });

  it('times out a job that waits in the queue too long', async () => {
    const pool = new AgentPool({ concurrency: 1 });
    const first = pool.run(ctx(1), async () => { await sleep(60); return 1; });
    await expect(pool.run(ctx(2), async () => 2, { queueTimeoutMs: 15 }))
      .rejects.toBeInstanceOf(AgentPoolTimeoutError);
    await expect(first).resolves.toBe(1);
  });
});
