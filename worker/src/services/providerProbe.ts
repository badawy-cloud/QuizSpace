import type { Env } from '../platform';
import { isKeyPaceFailure, keyParkMs, keysForAttempt, parkKey, providerKeyPool, releaseKey, scrubKeys } from '../providerKeys';
import {
  GROQ_TEXT_MODEL,
  INCEPTION_MODEL,
  WORKERS_AI_TEXT_MODEL,
  XKIRO_MODELS,
  CEREBRAS_VISION_MODEL,
  ZAI_VISION_MODEL,
  GEMINI_VISION_MODEL,
  NIM_TEXT_MODEL,
  xkiroChatBody,
} from '../providerChain';

/**
 * The cheapest honest question each provider can be asked: one token of output, no reasoning, one word in.
 * A provider that answers 200 is up; anything else is the provider itself telling us why it is not.
 */
const PROBE_TIMEOUT_MS = 8_000;
const PROBE_PROMPT = 'ping';

export const PROBE_PROVIDERS = ['gemini', 'xkiro', 'inception', 'nim', 'cerebras', 'groq', 'zai', 'workers-ai-text'] as const;
export type ProbeProvider = typeof PROBE_PROVIDERS[number];

export type ProbeResult = {
  ok: boolean;
  latencyMs: number;
  status: number | null;
  message: string;
  retryAfterMs?: number;
};

export function providerHasCredentials(env: Env, provider: string): boolean {
  switch (provider) {
    case 'xkiro': return providerKeyPool(env, 'xkiro').length > 0;
    case 'inception': return Boolean(env.INCEPTION_API_KEY);
    case 'cerebras': return Boolean(env.CEREBRAS_API_KEY);
    case 'groq': return Boolean(env.GROQ_API_KEY);
    case 'zai': return Boolean(env.ZAI_API_KEY);
    case 'gemini': return Boolean(env.GEMINI_API_KEY);
    case 'nim': return providerKeyPool(env, 'nim').length > 0;
    case 'workers-ai-text': return Boolean(env.AI);
    default: return false;
  }
}

function retryAfterMsFrom(response: Response): number | undefined {
  const header = response.headers?.get?.('retry-after');
  if (!header) return undefined;
  const seconds = Number(header);
  if (Number.isFinite(seconds) && seconds >= 0) return Math.min(seconds * 1_000, 15 * 60_000);
  const at = Date.parse(header);
  if (Number.isFinite(at)) return Math.min(Math.max(at - Date.now(), 0), 15 * 60_000);
  return undefined;
}

/** The binding has no timeout of its own; without this one a stuck run would hold the whole probe open. */
function withProbeTimeout<T>(work: Promise<T>): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Workers AI did not answer within ${PROBE_TIMEOUT_MS}ms`)), PROBE_TIMEOUT_MS);
    work.then(value => { clearTimeout(timer); resolve(value); }, error => { clearTimeout(timer); reject(error); });
  });
}

async function probeChatProvider(url: string, key: string, body: Record<string, unknown>): Promise<ProbeResult> {
  const started = Date.now();
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), PROBE_TIMEOUT_MS);
  try {
    const response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
      body: JSON.stringify(body),
      signal: controller.signal,
    });
    const text = await response.text().catch(() => '');
    return {
      ok: response.ok,
      latencyMs: Date.now() - started,
      status: response.status,
      message: response.ok ? '' : text.replace(/\s+/g, ' ').trim().slice(0, 240),
      retryAfterMs: response.ok ? undefined : retryAfterMsFrom(response),
    };
  } catch (error) {
    const aborted = error instanceof Error && error.name === 'AbortError';
    return {
      ok: false,
      latencyMs: Date.now() - started,
      status: null,
      message: aborted ? `probe timed out after ${PROBE_TIMEOUT_MS}ms` : (error instanceof Error ? error.message : String(error)),
    };
  } finally {
    clearTimeout(timer);
  }
}

/** One tiny call to one provider. Never throws: a probe that fails is the answer. */
export async function probeProvider(env: Env, provider: string): Promise<ProbeResult> {
  const messages = [{ role: 'user', content: PROBE_PROMPT }];
  switch (provider) {
    case 'xkiro': {
      const pool = providerKeyPool(env, 'xkiro');
      if (!pool.length) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      // One spent key must not park the whole provider: walk the pool and park the key that refused, the way a
      // request does. The probe then answers "is xKiro reachable" instead of "is the first key spent". The named
      // model is asked first, and the model it falls back to is asked when the named one refuses the request
      // itself, so the card shows the state the chain would actually hit.
      let last: ProbeResult = { ok: false, latencyMs: 0, status: null, message: 'no key answered' };
      for (const model of XKIRO_MODELS) {
        const body = xkiroChatBody(model, messages, { max_tokens: 1, noReasoning: true });
        let modelRefusedTheRequest = false;
        for (const entry of keysForAttempt('xkiro', pool).attempt) {
          const result = await probeChatProvider('https://api.xkiro.com/v1/chat/completions', entry.key, body);
          if (result.ok) { releaseKey('xkiro', entry.index); return result; }
          last = { ...result, message: scrubKeys(env, result.message) };
          const failure = Object.assign(new Error(last.message), { status: result.status, retryAfterMs: result.retryAfterMs });
          if (!isKeyPaceFailure(failure)) { modelRefusedTheRequest = true; break; }
          parkKey('xkiro', entry.index, keyParkMs(failure));
          console.warn(`xkiro probe: ${model} key ${entry.index} parked after ${result.status ?? 'an error'}`);
        }
        if (!modelRefusedTheRequest) return last;
      }
      return last;
    }
    case 'inception':
      if (!env.INCEPTION_API_KEY) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      return probeChatProvider('https://api.inceptionlabs.ai/v1/chat/completions', env.INCEPTION_API_KEY, {
        model: INCEPTION_MODEL, messages, max_completion_tokens: 1, reasoning_effort: 'instant',
      });
    case 'cerebras':
      if (!env.CEREBRAS_API_KEY) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      return probeChatProvider('https://api.cerebras.ai/v1/chat/completions', env.CEREBRAS_API_KEY, {
        model: CEREBRAS_VISION_MODEL, messages, max_completion_tokens: 1,
      });
    case 'groq':
      if (!env.GROQ_API_KEY) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      return probeChatProvider('https://api.groq.com/openai/v1/chat/completions', env.GROQ_API_KEY, {
        model: GROQ_TEXT_MODEL, messages, max_completion_tokens: 1,
      });
    case 'gemini': {
      if (!env.GEMINI_API_KEY) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      const started = Date.now();
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), PROBE_TIMEOUT_MS);
      try {
        const response = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${GEMINI_VISION_MODEL}:generateContent?key=${encodeURIComponent(env.GEMINI_API_KEY)}`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ contents: [{ role: 'user', parts: [{ text: PROBE_PROMPT }] }], generationConfig: { maxOutputTokens: 1 } }),
          signal: controller.signal,
        });
        const text = await response.text().catch(() => '');
        return { ok: response.ok, latencyMs: Date.now() - started, status: response.status, message: scrubKeys(env, text.slice(0, 200)), retryAfterMs: retryAfterMsFrom(response) };
      } catch (error) {
        return { ok: false, latencyMs: Date.now() - started, status: null, message: String(error) };
      } finally {
        clearTimeout(timer);
      }
    }
    case 'nim': {
      const pool = providerKeyPool(env, 'nim');
      if (!pool.length) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      // One spent key must not read as "NIM is down": the probe walks the pool and parks the key that refused.
      let last: ProbeResult = { ok: false, latencyMs: 0, status: null, message: 'no key answered' };
      for (const entry of keysForAttempt('nim', pool).attempt) {
        const result = await probeChatProvider('https://integrate.api.nvidia.com/v1/chat/completions', entry.key, {
          model: NIM_TEXT_MODEL, messages, max_tokens: 1,
        });
        if (result.ok) { releaseKey('nim', entry.index); return result; }
        last = { ...result, message: scrubKeys(env, result.message) };
        const failure = Object.assign(new Error(last.message), { status: result.status, retryAfterMs: result.retryAfterMs });
        if (!isKeyPaceFailure(failure)) return last;
        parkKey('nim', entry.index, keyParkMs(failure));
        console.warn(`nim probe: key ${entry.index} parked after ${result.status ?? 'an error'}`);
      }
      return last;
    }
    case 'zai':
      if (!env.ZAI_API_KEY) return { ok: false, latencyMs: 0, status: null, message: 'no key' };
      return probeChatProvider('https://api.z.ai/api/paas/v4/chat/completions', env.ZAI_API_KEY, {
        model: ZAI_VISION_MODEL, messages, max_tokens: 1,
      });
    case 'workers-ai-text': {
      if (!env.AI) return { ok: false, latencyMs: 0, status: null, message: 'no binding' };
      const started = Date.now();
      try {
        await withProbeTimeout(env.AI.run(WORKERS_AI_TEXT_MODEL, { messages, max_tokens: 1 }));
        return { ok: true, latencyMs: Date.now() - started, status: 200, message: '' };
      } catch (error) {
        return {
          ok: false,
          latencyMs: Date.now() - started,
          status: null,
          message: error instanceof Error ? error.message : String(error),
        };
      }
    }
    default:
      return { ok: false, latencyMs: 0, status: null, message: `unknown provider ${provider}` };
  }
}
