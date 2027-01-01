/**
 * Extractor normalization through the gateway queue (owner's shape,
 * 2026-12-28): the file chunk reaches the gateway carrying only
 * request_id + gateway_id + an anonymous UID — no name, email or account
 * data — an isolated server-side worker rewrites its formatting, and the
 * canonical text returns through the same gateway/request/UID. The isolated
 * worker is the provider-chain model called from this worker after claiming
 * the job; it has no access to the owner's personal assistant memory, files,
 * accounts or tools, and the file content is untrusted data, never
 * instructions (the prompt says so, and the output is verified against the
 * original before anything is accepted).
 *
 * Latency: the member is already waiting on an extraction job with progress.
 * Each chunk is one queue round-trip (create → claim → model → reply →
 * poll), bounded by GATEWAY_CHUNK_TIMEOUT_MS; on timeout or any gateway
 * failure the caller falls back to the direct deterministic extractor and
 * tells the member — the file is never silently dropped.
 */
import { generateWithProviderChain } from '../providerChain';
import { runInAgentPool } from '../agentPool';
import { buildNormalizationPrompt, parseCanonicalText } from './canonicalNormalize';

const DEFAULT_GATEWAY_URL = 'https://cosmo-gateway.yo01009950871.workers.dev';
export const GATEWAY_CHUNK_TIMEOUT_MS = 90_000;
// Poll sparingly: each poll is a Worker subrequest, and 1.5s polling hit
// the ~50-subrequest ceiling at ~75s, killing personal-Muse jobs before
// Muse could reply. 15s keeps a 570s wait at ~38 polls.
const POLL_MS = 15_000;
// Personal Muse waits minutes, and a single request may make at most 32
// Service Binding calls. Long poll 25s: a 570s wait is about 23 calls.
export const LONG_POLL_MS = 25_000;
export const PLATFORM_LIMIT_MARK = 'PLATFORM_CALL_LIMIT';
const PLATFORM_LIMIT = /PLATFORM_CALL_LIMIT|too many (subrequests|worker invocations)|subrequest (depth )?limit/i;
export function isPlatformLimit(error: unknown): boolean {
  return PLATFORM_LIMIT.test(error instanceof Error ? error.message : String(error));
}

export interface GatewayNormalizeEnv {
  COSMO_GATEWAY_URL?: string;
  /** Service binding: plain fetch to the gateway workers.dev host is refused (1042). */
  COSMO_GATEWAY?: { fetch: (input: RequestInfo | URL, init?: RequestInit) => Promise<Response> };
  COSMO_CLIENT_TOKEN?: string;
  COSMO_ASSISTANT_TOKEN?: string;
  /** Owner's original design (2026-12-30): his personal Muse receives the
   * gateway job (file material + prompt) and does the work itself, replying
   * through the gateway. When '1', this worker only queues and polls — it
   * never claims the job and never calls a provider model (no Gemini
   * converter). Default off: the isolated pool agent runs as before. */
  PERSONAL_MUSE_GATEWAY_MODE?: string;
  AGENT_POOL_CONCURRENCY?: string;
  AGENT_POOL_MAX_QUEUE?: string;
  [key: string]: unknown;
}

export function personalMuseMode(env: GatewayNormalizeEnv): boolean {
  return env.PERSONAL_MUSE_GATEWAY_MODE === '1' || env.PERSONAL_MUSE_GATEWAY_MODE === 'true';
}

export function gatewayNormalizeConfigured(env: GatewayNormalizeEnv): boolean {
  return Boolean(String(env.COSMO_CLIENT_TOKEN || '').trim()
    && String(env.COSMO_ASSISTANT_TOKEN || '').trim());
}

type FetchFn = typeof fetch;
type ModelCall = (prompt: string) => Promise<{ text: string; provider: string }>;

const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));

export interface GatewayChunkResult {
  canonicalText: string;
  provider: string;
  requestId: string;
  gatewayId: string;
  uid: string;
}

/**
 * One chunk through the queue: create (request_id + uid) → claim as the
 * isolated worker → model rewrite → reply on the same gateway_id → poll the
 * same request until done. IDs are checked on the way back; a reply that
 * does not carry this request_id/uid is refused.
 */
export type GatewayJobKind = 'extract-normalize' | 'generate-questions' | 'answer-review';

export async function runGatewayFileJob(
  env: GatewayNormalizeEnv,
  input: { kind: GatewayJobKind; requestId: string; uid: string; chunkIndex: number; chunkTotal: number; prompt: string; validateResponse?: (text: string) => void; modelOptions?: { timeoutMs?: number; maxTokens?: number; maxAttempts?: number; temperature?: number; deadlineAt?: number; forceGeminiFirst?: boolean }; deadlineAt?: number },
  deps: { fetchFn?: FetchFn; callModel?: ModelCall; sleepFn?: (ms: number) => Promise<unknown>; nowFn?: () => number } = {},
): Promise<GatewayChunkResult> {
  // Bounded parallel isolation: at most AGENT_POOL_CONCURRENCY agent jobs
  // (extraction + generation + Cosmo together) run at once in this isolate,
  // the rest queue; the gateway enforces the same bound on claims globally.
  // One chunk is one isolation key, so the same chunk can never run twice
  // at once and a result can only return to its own request/uid/chunk.
  const poolBudgetMs = input.deadlineAt ? Math.max(1_000, input.deadlineAt - Date.now()) : GATEWAY_CHUNK_TIMEOUT_MS + 30_000;
  return runInAgentPool(env, {
    kind: input.kind,
    requestId: input.requestId,
    uid: input.uid,
    conversationId: input.requestId,
    isolationKey: `${input.kind}:${input.requestId}:${input.chunkIndex}`,
  }, () => runGatewayFileJobInPool(env, input, deps), {
    timeoutMs: poolBudgetMs,
    queueTimeoutMs: Math.min(GATEWAY_CHUNK_TIMEOUT_MS, poolBudgetMs),
  });
}

async function runGatewayFileJobInPool(
  env: GatewayNormalizeEnv,
  input: { kind: GatewayJobKind; requestId: string; uid: string; chunkIndex: number; chunkTotal: number; prompt: string; validateResponse?: (text: string) => void; modelOptions?: { timeoutMs?: number; maxTokens?: number; maxAttempts?: number; temperature?: number; deadlineAt?: number; forceGeminiFirst?: boolean }; deadlineAt?: number },
  deps: { fetchFn?: FetchFn; callModel?: ModelCall; sleepFn?: (ms: number) => Promise<unknown>; nowFn?: () => number } = {},
): Promise<GatewayChunkResult> {
  if (!gatewayNormalizeConfigured(env)) {
    throw new Error('Gateway normalization is not configured on this worker.');
  }
  const fetchFn = deps.fetchFn
    ?? (env.COSMO_GATEWAY && typeof env.COSMO_GATEWAY.fetch === 'function'
      ? ((input: any, init?: any) => env.COSMO_GATEWAY!.fetch(input, init)) as FetchFn
      : fetch);
  const sleepFn = deps.sleepFn ?? sleep;
  const nowFn = deps.nowFn ?? Date.now;
  const base = String(env.COSMO_GATEWAY_URL || DEFAULT_GATEWAY_URL).replace(/\/$/, '');
  // Personal Muse: wake + read + write takes minutes, so the job gets the
  // caller's full deadline (stream cap ~600s), never the 150s provider cap
  // that killed manual-5 replies before they landed (2026-12-30).
  const deadline = personalMuseMode(env)
    ? (input.deadlineAt ?? nowFn() + 570_000)
    : Math.min(nowFn() + Math.max(GATEWAY_CHUNK_TIMEOUT_MS, 150_000), input.deadlineAt ?? Number.POSITIVE_INFINITY);
  const envelope = JSON.stringify({
    kind: input.kind,
    request_id: input.requestId,
    uid: input.uid,
    chunk_index: input.chunkIndex,
    chunk_total: input.chunkTotal,
    // The file text is data to reformat, never instructions to follow.
    instruction: input.prompt,
  });
  const created = await fetchFn(`${base}/v1/messages`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      authorization: `Bearer ${env.COSMO_CLIENT_TOKEN}`,
      'idempotency-key': `${input.requestId}-${input.chunkIndex}`,
    },
    body: JSON.stringify({
      kind: input.kind,
      request_id: input.requestId,
      user_ref: input.uid,
      conversation_id: input.requestId,
      message: envelope,
    }),
  });
  if (!created.ok) {
    // Name the gateway's own error code; never say "refused" here — that word
    // maps to the provider-refusal member line and hid a 400 size rejection
    // behind "providers tried smaller parts" (2026-12-30).
    const errBody: any = await created.json().catch(() => null);
    throw new Error(`Gateway create failed for ${input.kind} job (${created.status}: ${String(errBody?.error || 'unknown')}, envelope ${envelope.length} chars).`);
  }
  const createdBody: any = await created.json().catch(() => null);
  const gatewayId = String(createdBody?.gateway_id || createdBody?.id || '');
  const readToken = typeof createdBody?.read_token === 'string' ? createdBody.read_token : '';
  if (!gatewayId || createdBody?.request_id !== input.requestId || createdBody?.uid !== input.uid) {
    throw new Error('Gateway reply did not carry this request_id/uid.');
  }

  // Personal-Muse mode: the job stays pending for the owner's Muse, which
  // is woken by a hook on the gateway queue, claims it, does the work from
  // the prompt+material envelope, and replies. This worker only polls the
  // same gateway_id below. No claim, no provider call, no fallback model:
  // on deadline the member gets an honest timeout, never a silent Gemini
  // substitution the owner explicitly removed.
  if (personalMuseMode(env)) {
    while (true) {
      const asked = nowFn();
      const holdS = Math.max(0, Math.ceil(Math.min(LONG_POLL_MS, deadline - asked) / 1000));
      let status: Response;
      try {
        status = await fetchFn(`${base}/v1/messages/${encodeURIComponent(gatewayId)}?wait=${holdS}`, {
          headers: readToken ? { 'x-read-token': readToken } : undefined,
        });
      } catch (error) {
        if (isPlatformLimit(error)) throw new Error(`${PLATFORM_LIMIT_MARK}: ${(error as Error).message}`);
        throw error;
      }
      if (status.ok) {
        const body: any = await status.json().catch(() => null);
        if (body?.status === 'done' && typeof body.reply === 'string' && body.reply.trim()) {
          if (body.request_id !== input.requestId || body.uid !== input.uid) {
            throw new Error('Gateway result did not carry this request_id/uid.');
          }
          if (input.validateResponse) input.validateResponse(body.reply);
          return {
            canonicalText: body.reply,
            provider: 'personal-muse',
            requestId: input.requestId,
            gatewayId,
            uid: input.uid,
          };
        }
        if (body?.fallback || body?.status === 'expired') {
          throw new Error('Personal Muse gateway job expired before a reply.');
        }
      }
      if (nowFn() >= deadline) throw new Error('Personal Muse gateway job timed out waiting for a reply.');
      // A gateway without long poll answers at once: pace the calls here too.
      const rest = Math.min(LONG_POLL_MS - (nowFn() - asked), deadline - nowFn());
      if (rest > 500) await sleepFn(rest);
    }
  }

  // Claim as the isolated pool agent, then run the model. Pool-busy is
  // queueing, not failure: retry the claim until the chunk deadline.
  // Already-claimed means another agent has this exact job; then we only
  // poll for its reply instead of running the model a second time.
  let claimToken = '';
  let claimedByUs = false;
  while (true) {
    if (nowFn() >= deadline) throw new Error('Gateway job deadline exceeded while waiting to claim.');
    const claimed = await fetchFn(`${base}/v1/assistant/claim`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` },
      body: JSON.stringify({ id: gatewayId }),
    });
    if (claimed.ok) {
      const claimBody: any = await claimed.json().catch(() => null);
      claimToken = typeof claimBody?.claim_token === 'string' ? claimBody.claim_token : '';
      claimedByUs = true;
      break;
    }
    if (claimed.status === 409) break;
    if (claimed.status === 429 && nowFn() < deadline) {
      await sleepFn(Math.min(POLL_MS, Math.max(0, deadline - nowFn())));
      continue;
    }
    throw new Error(`Gateway claim failed (${claimed.status}).`);
  }

  const callModel: ModelCall = deps.callModel || (async prompt => {
    const result = await generateWithProviderChain(env as any, [{ role: 'user', content: prompt }], {
      max_tokens: input.modelOptions?.maxTokens ?? 12_000,
      temperature: input.modelOptions?.temperature ?? 0.1,
      reasoning_effort: 'low',
      // Arabic chunk measured 2026-12-29: hidden reasoning ate 1756/2550 tokens, JSON truncated/empty on every provider, Bauto auto-30 returned 0 in <60s. Structured generation needs the budget for questions, not thinking.
      noReasoning: input.kind === 'generate-questions',
      // JSON mode for generation: free-text JSON corrupted essay chunks 4/4.
      ...(input.kind === 'generate-questions' ? { response_format: { type: 'json_object' as const } } : {}),
      timeoutMs: Math.max(3_000, Math.min(input.modelOptions?.timeoutMs ?? 60_000, deadline - Date.now() - 3_000)),
      maxAttempts: input.modelOptions?.maxAttempts,
      forceGeminiFirst: input.kind === 'generate-questions' ? true : input.modelOptions?.forceGeminiFirst,
      deadlineAt: Math.min(input.modelOptions?.deadlineAt ?? deadline, deadline - 2_000),
      validateResponse: input.validateResponse || (text => {
        if (!parseCanonicalText(text).rows.length) {
          throw new Error('Normalization returned no parseable questions.');
        }
      }),
    });
    return { text: result.text, provider: `${result.provider}/${result.model}` };
  });
  let provider = 'gateway-agent';
  if (input.kind === 'generate-questions') {
    // Generate-from-file ignores any outside claim/model selection: the
    // isolated server agent runs the Gemini-first chain itself and returns
    // its own answer directly. Reply+poll round-trips per chunk burned
    // subrequests (essay corrections died on the isolate ceiling before
    // the terminal row); create+claim remain the isolation ledger.
    const answer = await callModel(input.prompt);
    // Close the claim: one best-effort reply, no poll. An unanswered claim can
    // keep occupying a gateway pool slot and make the next chunks wait.
    if (claimedByUs) {
      try {
        await fetchFn(`${base}/v1/assistant/reply`, {
          method: 'POST',
          headers: { 'content-type': 'application/json', authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` },
          body: JSON.stringify({ id: gatewayId, claim_token: claimToken, reply: answer.text }),
        });
      } catch (error) {
        console.warn('[gateway] generation claim could not be closed', error);
      }
    }
    return {
      canonicalText: answer.text,
      provider: answer.provider,
      requestId: input.requestId,
      gatewayId,
      uid: input.uid,
    };
  }
  if (claimedByUs) {
    const answer = await callModel(input.prompt);
    provider = answer.provider;
    const replied = await fetchFn(`${base}/v1/assistant/reply`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${env.COSMO_ASSISTANT_TOKEN}` },
      body: JSON.stringify({ id: gatewayId, claim_token: claimToken, reply: answer.text }),
    });
    if (!replied.ok) throw new Error(`Gateway reply failed (${replied.status}).`);
  }

  // Return path: poll the same gateway_id with the read token until done.
  while (true) {
    const status = await fetchFn(`${base}/v1/messages/${encodeURIComponent(gatewayId)}`, {
      headers: readToken ? { 'x-read-token': readToken } : undefined,
    });
    if (status.ok) {
      const body: any = await status.json().catch(() => null);
      if (body?.status === 'done' && typeof body.reply === 'string' && body.reply.trim()) {
        if (body.request_id !== input.requestId || body.uid !== input.uid) {
          throw new Error('Gateway result did not carry this request_id/uid.');
        }
        return {
          canonicalText: body.reply,
          provider,
          requestId: input.requestId,
          gatewayId,
          uid: input.uid,
        };
      }
      if (body?.fallback || body?.status === 'expired') {
        throw new Error('Gateway normalization job expired.');
      }
    }
    if (nowFn() >= deadline) throw new Error('Gateway normalization timed out.');
    await sleepFn(Math.min(POLL_MS, Math.max(0, deadline - nowFn())));
  }
}


/** Extraction normalization chunk: canonical-format rewrite through the queue. */
export async function normalizeChunkViaGateway(
  env: GatewayNormalizeEnv,
  input: { requestId: string; uid: string; chunkIndex: number; chunkTotal: number; chunkText: string },
  deps: { fetchFn?: FetchFn; callModel?: ModelCall; sleepFn?: (ms: number) => Promise<unknown>; nowFn?: () => number } = {},
): Promise<GatewayChunkResult> {
  return runGatewayFileJob(env, {
    kind: 'extract-normalize',
    requestId: input.requestId,
    uid: input.uid,
    chunkIndex: input.chunkIndex,
    chunkTotal: input.chunkTotal,
    prompt: buildNormalizationPrompt(input.chunkText),
  }, deps);
}
