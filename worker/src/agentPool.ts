/**
 * The isolated agent pool (owner's order, 2026-12-28).
 *
 * Extraction normalization, question generation and Cosmo turns all run as
 * isolated agent jobs: each job carries only its own request_id, gateway_id,
 * anonymous uid and conversation_id, runs in its own slot, and can never see
 * another request's or another chat's context. This pool is the bound that
 * makes "parallel" safe instead of unbounded:
 *
 *   - Bounded concurrency (AGENT_POOL_CONCURRENCY, default 4, clamped
 *     1..16): at most that many agent jobs run at once in this isolate. The
 *     gateway Durable Object enforces the same bound globally on claims
 *     (cosmo-gateway/src/worker.mjs), so isolates cannot multiply it.
 *   - A FIFO queue when every slot is busy (AGENT_POOL_MAX_QUEUE, default
 *     64). A job that cannot even queue is refused immediately with
 *     AgentPoolQueueFullError so the caller falls back honestly instead of
 *     waiting in silence.
 *   - Per-conversation lanes: jobs with the same laneKey (one Cosmo chat)
 *     run one at a time, in order, so a follow-up can never overtake or mix
 *     with the turn before it. Different chats run in parallel.
 *   - Isolation keys: the same isolationKey (e.g. one extraction chunk, one
 *     Cosmo request) can never be active or queued twice at once; a
 *     duplicate is refused instead of producing two answers for one request.
 *   - Timeout: a job that runs past its budget is aborted (AbortSignal)
 *     and its caller is released with AgentPoolTimeoutError to fall back.
 *     The slot itself is held until the underlying work actually settles —
 *     releasing it early would let a hung model call quietly exceed the
 *     concurrency bound.
 *
 * Plan daily limits are NOT counted here: the gateway Durable Object is the
 * one authoritative counter (free 10 / silver 50 / gold 150 / diamond 300,
 * see PLAN_DAILY_LIMITS below, mirrored in the gateway). Counting in two
 * places is how a member gets charged twice for one turn.
 */

export type AgentKind = 'extract-normalize' | 'generate-questions' | 'answer-review' | 'cosmo' | 'cosmo-deferred';

export interface AgentContext {
  kind: AgentKind;
  /** The caller's request id. Never a name, email or account id. */
  requestId: string;
  /** The gateway message id, when the job already has one. */
  gatewayId?: string;
  /** Anonymous member reference (memberRef / anonymous uid), never the account id. */
  uid: string;
  /** Anonymous conversation reference, for Cosmo jobs. */
  conversationId?: string;
  /** Jobs sharing a lane run one at a time in order (one chat = one lane). */
  laneKey?: string;
  /** Defaults to `${kind}:${requestId}`. The same key never runs twice at once. */
  isolationKey?: string;
  plan?: string | null;
}

export const PLAN_DAILY_LIMITS: Record<string, number> = {
  free: 10,
  silver: 50,
  gold: 150,
  diamond: 300,
};

export function planDailyLimit(plan: string | null | undefined): number | null {
  return plan && Object.hasOwn(PLAN_DAILY_LIMITS, plan) ? PLAN_DAILY_LIMITS[plan] : null;
}

export class AgentPoolQueueFullError extends Error {
  constructor() { super('Agent pool queue is full.'); this.name = 'AgentPoolQueueFullError'; }
}
export class AgentPoolTimeoutError extends Error {
  constructor() { super('Agent pool job timed out.'); this.name = 'AgentPoolTimeoutError'; }
}
export class AgentPoolDuplicateError extends Error {
  constructor(key: string) { super(`Agent pool job already active: ${key}`); this.name = 'AgentPoolDuplicateError'; }
}

export interface AgentPoolConfig {
  concurrency?: number;
  maxQueue?: number;
}

export interface AgentPoolStats {
  concurrency: number;
  maxQueue: number;
  active: number;
  queued: number;
  lanes: number;
}

interface QueueEntry {
  context: AgentContext;
  isolationKey: string;
  start: () => void;
  queueTimer?: ReturnType<typeof setTimeout>;
  rejectQueue: (error: Error) => void;
}

const clampInt = (value: unknown, fallback: number, min: number, max: number): number => {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.min(max, Math.max(min, Math.floor(parsed)));
};

export function agentPoolConfigFromEnv(env: Record<string, unknown> | object): Required<AgentPoolConfig> {
  const record = (env || {}) as Record<string, unknown>;
  return {
    concurrency: clampInt(record.AGENT_POOL_CONCURRENCY, 4, 1, 16),
    maxQueue: clampInt(record.AGENT_POOL_MAX_QUEUE, 64, 0, 500),
  };
}

export class AgentPool {
  readonly concurrency: number;
  readonly maxQueue: number;
  private active = 0;
  private queue: QueueEntry[] = [];
  private activeLanes = new Set<string>();
  private liveKeys = new Set<string>();

  constructor(config: AgentPoolConfig = {}) {
    this.concurrency = clampInt(config.concurrency, 4, 1, 16);
    this.maxQueue = clampInt(config.maxQueue, 64, 0, 500);
  }

  stats(): AgentPoolStats {
    return {
      concurrency: this.concurrency,
      maxQueue: this.maxQueue,
      active: this.active,
      queued: this.queue.length,
      lanes: this.activeLanes.size,
    };
  }

  async run<T>(
    context: AgentContext,
    task: (signal: AbortSignal, context: Readonly<AgentContext>) => Promise<T>,
    options: { timeoutMs?: number; queueTimeoutMs?: number } = {},
  ): Promise<T> {
    const isolationKey = context.isolationKey || `${context.kind}:${context.requestId}`;
    if (this.liveKeys.has(isolationKey)) throw new AgentPoolDuplicateError(isolationKey);
    this.liveKeys.add(isolationKey);
    const frozen = Object.freeze({ ...context, isolationKey });
    try {
      await this.acquire(frozen, isolationKey, options.queueTimeoutMs);
    } catch (error) {
      this.liveKeys.delete(isolationKey);
      throw error;
    }
    const controller = new AbortController();
    let timer: ReturnType<typeof setTimeout> | undefined;
    const work = (async () => task(controller.signal, frozen))();
    // The slot is released when the work settles, not when the caller stops
    // waiting: a timed-out model call still occupies its agent until it ends.
    const settled = work.then(
      () => undefined,
      () => undefined,
    ).then(() => {
      if (timer) clearTimeout(timer);
      this.release(frozen, isolationKey);
    });
    void settled;
    if (!options.timeoutMs || options.timeoutMs <= 0) return work;
    return Promise.race([
      work,
      new Promise<never>((_resolve, reject) => {
        timer = setTimeout(() => {
          controller.abort();
          reject(new AgentPoolTimeoutError());
        }, options.timeoutMs);
      }),
    ]);
  }

  private acquire(context: Readonly<AgentContext>, isolationKey: string, queueTimeoutMs?: number): Promise<void> {
    return new Promise<void>((resolve, reject) => {
      const entry: QueueEntry = {
        context,
        isolationKey,
        start: () => {
          if (entry.queueTimer) clearTimeout(entry.queueTimer);
          this.active += 1;
          if (context.laneKey) this.activeLanes.add(context.laneKey);
          resolve();
        },
        rejectQueue: reject,
      };
      const canStartNow = this.active < this.concurrency
        && (!context.laneKey || !this.activeLanes.has(context.laneKey))
        && !this.queue.some(queued => queued.context.laneKey && queued.context.laneKey === context.laneKey);
      if (canStartNow) {
        entry.start();
        return;
      }
      if (this.queue.length >= this.maxQueue) {
        reject(new AgentPoolQueueFullError());
        return;
      }
      if (queueTimeoutMs && queueTimeoutMs > 0) {
        entry.queueTimer = setTimeout(() => {
          this.queue = this.queue.filter(queued => queued !== entry);
          reject(new AgentPoolTimeoutError());
        }, queueTimeoutMs);
      }
      this.queue.push(entry);
    });
  }

  private release(context: Readonly<AgentContext>, isolationKey: string): void {
    this.active = Math.max(0, this.active - 1);
    if (context.laneKey) this.activeLanes.delete(context.laneKey);
    this.liveKeys.delete(isolationKey);
    this.pump();
  }

  private pump(): void {
    // FIFO, with one fairness exception: a job whose lane is busy waits,
    // but a later job for a different chat may take a free slot. That is
    // what keeps five chats parallel while one chat stays in order.
    for (let index = 0; index < this.queue.length && this.active < this.concurrency;) {
      const entry = this.queue[index];
      const lane = entry.context.laneKey;
      if (lane && this.activeLanes.has(lane)) {
        index += 1;
        continue;
      }
      this.queue.splice(index, 1);
      entry.start();
    }
  }
}

let sharedPool: AgentPool | null = null;
let sharedConfigKey = '';

/** The isolate-wide pool, configured from env on first use. */
export function getAgentPool(env: Record<string, unknown> | object): AgentPool {
  const config = agentPoolConfigFromEnv(env);
  const key = `${config.concurrency}:${config.maxQueue}`;
  if (!sharedPool || sharedConfigKey !== key) {
    sharedPool = new AgentPool(config);
    sharedConfigKey = key;
  }
  return sharedPool;
}

/** Test seam: a fresh pool so one test's queued jobs cannot leak into the next. */
export function resetAgentPoolForTests(): void {
  sharedPool = null;
  sharedConfigKey = '';
}

export function runInAgentPool<T>(
  env: Record<string, unknown> | object,
  context: AgentContext,
  task: (signal: AbortSignal, context: Readonly<AgentContext>) => Promise<T>,
  options: { timeoutMs?: number; queueTimeoutMs?: number } = {},
): Promise<T> {
  return getAgentPool(env).run(context, task, options);
}
