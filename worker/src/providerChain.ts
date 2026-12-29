import type { Env } from './platform';
import { recordAiAttempt } from './services/aiModelTelemetry';
import { readProviderHealth, reportProviderOutcome } from './services/providerHealthClient';
import {
  hasProviderKeys,
  isKeyPaceFailure,
  keyFailureKind,
  keyParkMs,
  keysForAttempt,
  parkKey,
  providerKeyPool,
  releaseKey,
  scrubProviderError,
  ProviderKeyPoolError,
} from './providerKeys';

/**
 * How much a provider can be trusted with a task, assigned from measurement on the owner's files and
 * from tonight's runs. `unmeasured` is its own answer: a provider with no number yet is not placed.
 *
 * strong  - extraction from a real question paper: xKiro read exam80 at 65 extracted / 27 correct;
 *           Cerebras answered the same route and is the configured primary.
 * medium  - same model family as a strong provider but unmeasured on his files: Groq and Inception.
 * weak    - llama-3.3-70b on Workers AI: measured tonight at 17/0 and 20/0, and it copied the prompt's
 *           own example back out as a question. Fine for titles, tags and one-line explanations.
 * unmeasured - no measurement on his files: zai, gemini.
 */
export type ModelTier = 'weak' | 'medium' | 'strong' | 'unmeasured';

export const PROVIDER_TIERS: Record<string, ModelTier> = {
  xkiro: 'strong',
  cerebras: 'strong',
  groq: 'medium',
  // Placed at strong by the owner's instruction (00:42). Measured before the low-temperature strict
  // prompt: 36 proposed, 4 kept, 0 correct. The measurement after that change decides whether it stays.
  inception: 'strong',
  'workers-ai-text': 'weak',
  'workers-ai': 'weak',
  zai: 'unmeasured',
  gemini: 'unmeasured',
  // Measured 22 Dec 2026 with PROVIDER_TIER_FORCE=nim on the literal extraction path over a real Arabic MCQ bank
  // (worker/src/fixtures/gemini-arabic-mcq.pdf, 10 questions, the paper prints its own answer key): 10 rows proposed,
  // 10 kept by the guards, 10 answers matching the printed key, no placeholder or example text, 26.8s. That is a
  // strong result on one paper, which is the size of evidence every other tier here was given; the next paper
  // measured either confirms it or moves it.
  nim: 'strong',
};

const TIER_RANK: Record<ModelTier, number> = { weak: 0, medium: 1, strong: 2, unmeasured: 1 };

/**
 * Whether a provider clears the floor a task declared. An unmeasured provider sits at medium.
 *
 * `PROVIDER_TIER_FORCE` is the measurement switch: a comma-separated provider list that, when set,
 * leaves only those providers eligible. Tier assignment has to come from a number on the owner's
 * files, and a number needs a run where one provider answers alone.
 */
export function providerMeetsTier(env: Env, provider: string, minTier?: ModelTier): boolean {
  const forced = String((env as any)?.PROVIDER_TIER_FORCE || '').split(',').map(entry => entry.trim()).filter(Boolean);
  if (forced.length) return forced.includes(provider);
  if (!minTier) return true;
  const tier = PROVIDER_TIERS[provider] || 'unmeasured';
  return TIER_RANK[tier] >= TIER_RANK[minTier];
}

export type ProviderMessage = { role: string; content: unknown };
export type ProviderOptions = {
  max_tokens?: number;
  temperature?: number;
  timeoutMs?: number;
  reasoning_effort?: 'low' | 'medium' | 'high';
  response_format?: { type: 'json_object' };
  validateResponse?: (text: string, provider: string, model: string) => void;
  /** Kept for callers that used to opt in. xKiro (the model Cosmo uses for reading images) is now the primary for every request. */
  preferXkiro?: boolean;
  /** Text-only chat and text-only file work: try Inception first and keep xKiro as the fallback. */
  preferInception?: boolean;
  /** Ask the provider not to spend the token budget on reasoning (needed for long structured JSON such as lessons). */
  noReasoning?: boolean;
  /**
   * The lowest model tier this task accepts. The chain skips anything below it rather than answering
   * with a model that cannot do the job: a weak model on an extraction task invents questions, and an
   * invented question is worse than a retry later.
   */
  minTier?: ModelTier;
  /**
   * Background work (the quiz classification sweep) tries the free tiers first and keeps the metered
   * providers as the last resort, so a housekeeping job never eats a student's generation quota.
   */
  preferFree?: boolean;
  /** Generate-from-file: Gemini leads no matter what model/effort any UI or account setting selected; preferFree/preferXkiro ordering and Gemini cooldown/parked state are ignored for the first attempt. */
  forceGeminiFirst?: boolean;
  /** Hard cap on providers tried (latency-bound agent jobs). */
  maxAttempts?: number;
  /** Absolute job deadline: attempts stop and per-call timeouts shrink to fit. */
  deadlineAt?: number;
};

export const INCEPTION_MODEL = 'mercury-3';
/**
 * Inception's mercury-3 is available to the owner until 28 December 2026; from that day Groq writes in its place.
 * The date is one constant so the switch happens on its own: a deployment nobody touches again still stops sending
 * work to a model that no longer answers.
 */
export const MERCURY3_RETIRES_AT = Date.parse('2026-12-28T00:00:00Z');

export function mercury3Retired(now = Date.now()): boolean {
  return now >= MERCURY3_RETIRES_AT;
}
/**
 * The model that served every xKiro request before the switch. It stays in the chain as the fallback, so naming a
 * new model can slow a request down but can never take a feature off the air.
 */
export const XKIRO_VISION_MODEL = 'cohere/command-a-plus';
/**
 * The model the owner named for vision, extraction and question generation. Free on xKiro for now, 4.19M context,
 * image input, 131K output. It is not a drop-in for the old one: it cannot switch reasoning off (a request with
 * `none` is a 400) and it rejects any temperature except 1. XKIRO_MODEL_PROFILES carries those differences, so the
 * call path adapts to the model instead of the model having to accept what the old one did.
 */
export const SUBQ_VISION_MODEL = 'subquadratic/subq-savant-1.4:free';
/** The image model the owner named. xKiro's image endpoint is an asynchronous job (202 + poll), see providerImages. */
export const SENSENOVA_IMAGE_MODEL = 'sensenova/sensenova-u1.5-lite';
/** xKiro models in the order they are asked. The pool rotates keys within a model, then the next model is tried. */
export const XKIRO_MODELS: readonly string[] = [SUBQ_VISION_MODEL, XKIRO_VISION_MODEL];
export const THINKING_REASONING_EFFORT = 'high' as const;

type XkiroModelProfile = {
  /** Reasoning levels this model accepts, lowest first. A model that cannot switch reasoning off omits `none`. */
  reasoningLevels: readonly string[];
  /** 'any' honours the caller's temperature; 'one-only' accepts 1 and answers 400 to anything else. */
  temperature: 'any' | 'one-only';
};

const XKIRO_MODEL_PROFILES: Record<string, XkiroModelProfile> = {
  [SUBQ_VISION_MODEL]: { reasoningLevels: ['low', 'high', 'max'], temperature: 'one-only' },
  [XKIRO_VISION_MODEL]: { reasoningLevels: ['none', 'low', 'medium', 'high'], temperature: 'any' },
};

const REASONING_ORDER = ['none', 'low', 'medium', 'high', 'xhigh', 'max'];

/**
 * The reasoning level to send, in a form the model accepts. Savant cannot switch reasoning off, so "off" becomes its
 * lowest level and "medium" becomes the nearest level at or below it; the old model accepts all of them unchanged.
 */
export function reasoningLevelFor(model: string, wanted: string): string {
  const profile = XKIRO_MODEL_PROFILES[model];
  if (!profile || profile.reasoningLevels.includes(wanted)) return wanted;
  const wantedRank = REASONING_ORDER.indexOf(wanted);
  const atOrBelow = [...profile.reasoningLevels]
    .filter(level => REASONING_ORDER.indexOf(level) <= wantedRank)
    .sort((left, right) => REASONING_ORDER.indexOf(right) - REASONING_ORDER.indexOf(left))[0];
  return atOrBelow || profile.reasoningLevels[0];
}

/** A temperature the model will accept. Savant 400s on anything but 1, so a value it rejects is dropped, not clamped. */
export function temperatureFor(model: string, temperature?: number): number | undefined {
  if (temperature == null) return undefined;
  if (XKIRO_MODEL_PROFILES[model]?.temperature === 'one-only') return temperature === 1 ? 1 : undefined;
  return temperature;
}

/** One xKiro chat request body, shaped for the model that will receive it. */
export function xkiroChatBody(
  model: string,
  messages: ProviderMessage[],
  options: ProviderOptions,
  shape: { stream?: boolean; defaultReasoning?: string } = {},
): Record<string, unknown> {
  const wanted = options.noReasoning
    ? 'none'
    : options.reasoning_effort || shape.defaultReasoning || THINKING_REASONING_EFFORT;
  const temperature = temperatureFor(model, options.temperature);
  return {
    model,
    messages,
    ...(shape.stream ? { stream: true } : {}),
    reasoning_effort: reasoningLevelFor(model, wanted),
    include_reasoning: shape.stream ? false : !options.noReasoning,
    max_tokens: options.max_tokens || 12_000,
    ...(temperature != null ? { temperature } : {}),
    ...(!shape.stream && options.response_format ? { response_format: options.response_format } : {}),
  };
}

/**
 * Free-tier models behind the paid chain, so a spent quota on one provider stops a lesson instead of the app.
 * Every one of these is used only when its key exists: the chain grows by adding a secret, never by editing this
 * file. Model ids are the providers' own, checked against their model pages.
 */
export const CEREBRAS_VISION_MODEL = 'qwen-3.8-27b';
export const GROQ_VISION_MODEL = 'qwen/qwen3.8-27b';
/**
 * Groq's free tier meters output tokens per minute (1000 for the vision model) and rejects a request whose max_tokens
 * exceeds that budget outright with a 429 "Request too large ... OTPM: Limit 1000". The vision call therefore asks for
 * a budget that fits, which is what lets the better Arabic reader serve an image at all.
 */
export const GROQ_VISION_MAX_TOKENS = 900;
export const GROQ_TEXT_MODEL = 'openai/gpt-oss-120b';
export const ZAI_VISION_MODEL = 'glm-4.6v-flash';
export const ZAI_TEXT_MODEL = 'glm-4.7-flash';
export const WORKERS_AI_TEXT_MODEL = '@cf/meta/llama-3.3-70b-instruct-fp8-fast';
/**
 * NVIDIA NIM (build.nvidia.com), chosen by the owner on 22 Dec 2026 for both halves of the work: the vision model
 * reads scanned Arabic papers, and the text model writes extraction and JSON. It is free for development and
 * evaluation, about 40 requests a minute with no daily cap, and the key runs to 22 June 2027, so it is what answers
 * when a per-day quota is spent (Gemini Flash-Lite's 500, Groq's). The catalogue speaks the OpenAI chat shape, which
 * is why its calls look like Groq's.
 *
 * The model ids are the catalogue's own, read from `GET /v1/models` with this key on 22 Dec 2026, not the ids in the
 * owner's study: the study's meta/llama-3.3-70b-instruct reached end of life on 26 Aug 2026 and now answers HTTP 410
 * "no longer available", and meta/llama-3.2-90b-vision-instruct is not in the list at all. Both text models below
 * were measured on page 1 of a real Arabic MCQ paper (his human-rights bank) and returned valid JSON with the right
 * marked answers; the vision model is the only vision-language entry the key can see.
 */
export const NIM_VISION_MODEL = 'nvidia/nemotron-3.5-super-vl-120b-a12b';
export const NIM_TEXT_MODEL = 'nvidia/nemotron-3-ultra-550b-a55b';
/** The second text model, asked when the first answers nothing usable: measured on the same page, both returned
 *  valid Arabic JSON, so a spent or refusing model is a reason to ask the other rather than to leave the chain. */
export const NIM_TEXT_FALLBACK_MODEL = 'qwen/qwen4-35b-a3b';
/** Asked only where reasoning is the job itself: linking an answer key, or a row the reader is unsure of. */
export const NIM_REASONING_MODEL = 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning';

/**
 * What one provider attempt returns. A string is a plain answer; the object carries which pool key served it,
 * which is the only way to tell a rotation actually happened without ever naming the key.
 */
export type ProviderOutput = string | { text: string; model?: string; keyIndex?: number };

type ProviderCall = (env: Env, messages: ProviderMessage[], options: ProviderOptions) => Promise<ProviderOutput>;

/** What served a request: the provider, its model, and the pool key's position when the provider has a pool. */
export type ProviderAnswer = { text: string; provider: string; model: string; keyIndex?: number };

/** Providers that can stream: the two paid ones, then the free text tiers that keep a lesson moving when they are spent. */
export type StreamProvider = 'xkiro' | 'inception' | 'groq' | 'zai';

const INCEPTION_URL = 'https://api.inceptionlabs.ai/v1/chat/completions';
const XKIRO_URL = 'https://api.xkiro.com/v1/chat/completions';
const CEREBRAS_URL = 'https://api.cerebras.ai/v1/chat/completions';
const GROQ_URL = 'https://api.groq.com/openai/v1/chat/completions';
const ZAI_URL = 'https://api.z.ai/api/paas/v4/chat/completions';
const NIM_URL = 'https://integrate.api.nvidia.com/v1/chat/completions';

function timeoutFor(ms: number) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), ms);
  return { signal: controller.signal, dispose: () => clearTimeout(timer) };
}

function isMultimodal(messages: ProviderMessage[]) {
  return messages.some(message => Array.isArray(message.content));
}

/**
 * Root cause of the 2026-12-29 matrix failure: the agent sent OpenAI `file`
 * content parts to every vision provider. Cerebras/Groq answer 400 (unknown
 * `file` tag), NIM vision answers 422 (content screening), so a scanned page
 * burned the whole chain fast and surfaced as provider_refusal. Payloads are
 * now shaped per provider capability:
 * - document (`file`) parts: only Gemini (inlineData) and xKiro accept them;
 *   every other provider is skipped for that request, never sent the tag.
 * - image parts: text + image_url only, file parts stripped.
 * - text-only parts: flattened to a plain string for every text provider.
 */
export type PayloadKind = 'text' | 'image' | 'document';
export function payloadKind(messages: ProviderMessage[]): PayloadKind {
  let kind: PayloadKind = 'text';
  for (const message of messages) {
    if (!Array.isArray(message.content)) continue;
    for (const part of message.content as Array<Record<string, any>>) {
      if (part?.type === 'file') return 'document';
      if (part?.type === 'image_url') kind = 'image';
    }
  }
  return kind;
}
const DOCUMENT_PROVIDERS = new Set(['gemini', 'xkiro']);
export function providerAcceptsPayload(provider: string, kind: PayloadKind): boolean {
  return kind !== 'document' || DOCUMENT_PROVIDERS.has(provider);
}
export function normalizeMessagesFor(provider: string, messages: ProviderMessage[]): ProviderMessage[] {
  const kind = payloadKind(messages);
  if (kind === 'text') {
    return messages.map(m => ({ role: m.role, content: contentText(m.content) }));
  }
  if (kind === 'document') return messages; // only DOCUMENT_PROVIDERS reach here
  return messages.map(m => Array.isArray(m.content)
    ? { role: m.role, content: (m.content as Array<Record<string, any>>).filter(part => part?.type === 'text' || part?.type === 'image_url') }
    : m);
}

function contentText(value: unknown): string {
  if (typeof value === 'string') return value;
  if (Array.isArray(value)) return value.map(contentText).join('');
  if (value && typeof value === 'object') {
    const record = value as Record<string, unknown>;
    return contentText(record.text ?? record.content ?? record.output ?? record.result);
  }
  return '';
}

function extractText(payload: any): string {
  const choice = payload?.choices?.[0];
  if (choice) return contentText(choice.message?.content ?? choice.text);
  return '';
}

/** A provider answering with a status, kept so the chain can tell "spent quota" (429) from "broken request". */
class ProviderError extends Error {
  status?: number;
  retryAfterMs?: number;
  /** The provider's own error text, kept so the admin card can say why it refused, not just that it did. */
  body?: string;
  /** The provider's own machine-readable code (`x-error-code`), e.g. account_suspended or free_token_quota_exceeded. */
  errorCode?: string;
  /** The provider's own answer to "should I retry": false means retrying cannot succeed. */
  shouldRetry?: boolean;
  constructor(message: string, status?: number, retryAfterMs?: number, body?: string, extra: { errorCode?: string; shouldRetry?: boolean } = {}) {
    super(message);
    this.name = 'ProviderError';
    this.status = status;
    this.retryAfterMs = retryAfterMs;
    this.body = body;
    this.errorCode = extra.errorCode;
    this.shouldRetry = extra.shouldRetry;
  }
}

/** Providers that rate-limit send `retry-after`; it is the only honest source for how long to stay away. */
function retryAfterMs(response: Response): number | undefined {
  const header = response.headers?.get?.('retry-after');
  if (!header) return undefined;
  const seconds = Number(header);
  if (Number.isFinite(seconds) && seconds >= 0) return Math.min(seconds * 1_000, 15 * 60_000);
  const at = Date.parse(header);
  if (Number.isFinite(at)) return Math.min(Math.max(at - Date.now(), 0), 15 * 60_000);
  return undefined;
}

async function requestJson(url: string, init: RequestInit, provider: string, model: string, timeoutMs: number): Promise<string> {
  const timeout = timeoutFor(timeoutMs);
  try {
    const response = await fetch(url, { ...init, signal: timeout.signal });
    if (!response.ok) {
      const body = await response.text().catch(() => '');
      // The provider says more than a status: x-error-code names the refusal (account_suspended, quota), and
      // x-should-retry false means retrying cannot succeed. Both decide how long a key is parked.
      const errorCode = response.headers?.get?.('x-error-code') || undefined;
      const retryHeader = response.headers?.get?.('x-should-retry');
      throw new ProviderError(`${provider} ${model} failed (${response.status})`, response.status, retryAfterMs(response), body, {
        errorCode,
        shouldRetry: retryHeader === 'false' ? false : retryHeader === 'true' ? true : undefined,
      });
    }
    const payload: any = await response.json();
    const text = extractText(payload);
    if (!text.trim()) {
      const finish = payload?.choices?.[0]?.finish_reason;
      const used = payload?.usage?.completion_tokens;
      const msg = payload?.choices?.[0]?.message;
      const shape = msg && typeof msg === 'object'
        ? Object.entries(msg).map(([k, v]) => `${k}:${typeof v === 'string' ? `str${v.length}` : Array.isArray(v) ? `arr${v.length}` : v === null ? 'null' : typeof v}`).join(',')
        : 'no-message';
      throw new Error(`${provider} ${model} returned an empty response${finish || used ? ` (finish: ${finish ?? 'n/a'}, completion tokens: ${used ?? 'n/a'}, message: ${shape})` : ''}`);
    }
    return text.trim();
  } finally {
    timeout.dispose();
  }
}

async function callInception(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  if (!env.INCEPTION_API_KEY || isMultimodal(messages)) throw new Error('Inception is unavailable for this request');
  return requestJson(INCEPTION_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env.INCEPTION_API_KEY}` },
    body: JSON.stringify({
      model: INCEPTION_MODEL,
      messages,
      reasoning_effort: options.noReasoning ? 'instant' : options.reasoning_effort || THINKING_REASONING_EFFORT,
      max_completion_tokens: options.max_tokens || 12_000,
      temperature: options.temperature ?? 0.7,
      ...(options.response_format ? { response_format: options.response_format } : {}),
    }),
  }, 'inception', INCEPTION_MODEL, options.timeoutMs || 45_000);
}

/**
 * One xKiro model, across the whole key pool.
 *
 * A 429, a spent quota or a rejected key belongs to one key, not to the provider: the next key in the pool
 * answers the same request, so a section is never lost because the key that happened to go first was spent.
 * A failure that is not about the key (a 400, a 5xx, an empty completion) stops here instead of being
 * replayed once per key, because it would fail identically on all of them.
 */
async function callXkiroModel(
  env: Env,
  model: string,
  messages: ProviderMessage[],
  options: ProviderOptions,
): Promise<{ text: string; model: string; keyIndex: number; poolSize: number }> {
  const pool = providerKeyPool(env, 'xkiro');
  const plan = keysForAttempt('xkiro', pool);
  const tried: number[] = [];
  let lastError: unknown;
  for (const entry of plan.attempt) {
    if (options.deadlineAt && options.deadlineAt - Date.now() < 3_000) break;
    tried.push(entry.index);
    try {
      const text = await requestJson(XKIRO_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${entry.key}` },
        body: JSON.stringify(xkiroChatBody(model, messages, options)),
      }, 'xkiro', model, Math.max(3_000, Math.min(options.timeoutMs || 90_000, options.deadlineAt ? options.deadlineAt - Date.now() : Number.POSITIVE_INFINITY)));
      releaseKey('xkiro', entry.index);
      return { text, model, keyIndex: entry.index, poolSize: pool.length };
    } catch (rawError) {
      // Some providers echo the credential in an error body; nothing leaves here carrying a key.
      const error = scrubProviderError(env, rawError);
      if (!isKeyPaceFailure(error)) throw error;
      const waitMs = keyParkMs(error);
      parkKey('xkiro', entry.index, waitMs);
      console.warn(`xkiro ${model} key ${entry.index} parked for ${Math.round(waitMs / 1_000)}s after ${keyFailureKind(error)}`,
        error instanceof Error ? error.message : String(error));
      lastError = error;
    }
  }
  // One key is the old single-key setup: hand back exactly what it said, as it always did.
  if (tried.length <= 1 && lastError) throw lastError;
  const status = (lastError as { status?: number } | null)?.status;
  throw new ProviderKeyPoolError(
    'xkiro',
    tried.length,
    typeof status === 'number' ? status : null,
    lastWord(lastError),
  );
}

/**
 * xKiro: the named model first, the model that served before the switch as the fallback.
 *
 * The key pool rotates inside a model first (a spent key must not cost a section), and only when that model has
 * nothing left does the request move to the next model. A model that refuses the request itself (a 400 the profile
 * did not anticipate) is also a reason to ask the next model rather than fail the turn.
 */
async function callXkiro(env: Env, messages: ProviderMessage[], options: ProviderOptions): Promise<ProviderOutput> {
  const pool = providerKeyPool(env, 'xkiro');
  if (!pool.length) throw new Error('xKiro is unavailable for this request');
  // On text-only requests keep hidden reasoning small so it cannot use up the whole token budget.
  if (!isMultimodal(messages) && !options.noReasoning) options = { ...options, reasoning_effort: 'low' };
  let firstError: unknown;
  let lastError: unknown;
  for (let index = 0; index < XKIRO_MODELS.length; index += 1) {
    const model = XKIRO_MODELS[index];
    try {
      const served = await callXkiroModel(env, model, messages, options);
      // A pool of one is the old single-key setup: it reports the model, and no key index, as it always did.
      return {
        text: served.text,
        model: served.model,
        ...(served.poolSize > 1 ? { keyIndex: served.keyIndex } : {}),
      };
    } catch (error) {
      if (!firstError) firstError = error;
      lastError = error;
      // A spent or rejected key belongs to the provider, not to the model: the next model would meet the same key
      // and the same answer, so the fallback is only for a model that refused the request itself.
      if (isKeyPaceFailure(error) || error instanceof ProviderKeyPoolError) throw error;
      if (index === XKIRO_MODELS.length - 1) {
        // Both models were asked: name both, so a failure reads as "the named model and its fallback" rather than
        // as one model's error with no trace of the other.
        if (firstError && firstError !== error) {
          const combined = new Error(`${describeError(firstError)} | then | ${describeError(error)}`);
          throw Object.assign(combined, { status: (error as { status?: number } | null)?.status, cause: error });
        }
        throw error;
      }
      console.warn(`xkiro ${model} did not answer, trying ${XKIRO_MODELS[index + 1]}`, describeError(error));
    }
  }
  throw lastError instanceof Error ? lastError : new Error('xKiro did not answer');
}

export async function generateCerebrasText(env: Env, messages: ProviderMessage[], options: ProviderOptions = {}): Promise<{ text: string; provider: string; model: string }> {
  const text = await callCerebrasText(env, messages, { ...options, noReasoning: false, reasoning_effort: options.reasoning_effort || 'low' });
  return { text, provider: 'cerebras', model: 'gpt-oss-120b' };
}

async function callCerebrasText(env: Env, messages: ProviderMessage[], options: ProviderOptions): Promise<string> {
  if (!env.CEREBRAS_API_KEY) throw new Error('Cerebras is unavailable for this request');
  return requestJson(CEREBRAS_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env.CEREBRAS_API_KEY}` },
    body: JSON.stringify({
      model: 'gpt-oss-120b',
      messages,
      max_completion_tokens: options.max_tokens || 4_096,
      reasoning_effort: options.reasoning_effort || 'low',
      ...(options.temperature != null ? { temperature: options.temperature } : {}),
      ...(options.response_format ? { response_format: options.response_format } : {}),
    }),
  }, 'cerebras', 'gpt-oss-120b', options.timeoutMs || 60_000);
}

export const WORKER_GEMINI_UNUSED = '';

/**
 * Gemini flash, from Google AI Studio. The owner chose it for Arabic and visual pages after reading the
 * free-tier data terms: it reads RTL text, colour and tick marks on the same page, which is exactly the case
 * the text parsers cannot reach. It is the first reader for images and never the only one.
 */
export const GEMINI_VISION_MODEL = 'gemini-3.5-flash-lite';
const GEMINI_BASE_URL = 'https://generativelanguage.googleapis.com/v1beta/models';

export const WORKERS_AI_VISION_MODEL = '@cf/meta/llama-3.2-11b-vision-instruct';

/**
 * The vision fallback. A rate limit on the primary reader used to end the turn, because the vision chain had exactly
 * one entry: a 429 is a provider answering, not a broken request, so it has to fall through like any other failure.
 * Workers AI needs no key of its own; the binding is the credential.
 */
async function callWorkersAiVision(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  const ai = env.AI;
  if (!ai) throw new Error('Workers AI is unavailable for this request');
  let image = '';
  let prompt = '';
  for (const message of messages) {
    if (!Array.isArray(message.content)) { if (typeof message.content === 'string') prompt += `${message.content}\n`; continue; }
    for (const part of message.content as Array<Record<string, any>>) {
      if (part?.type === 'text' && typeof part.text === 'string') prompt += `${part.text}\n`;
      const url = part?.image_url?.url;
      if (!image && typeof url === 'string' && url.startsWith('data:')) image = url;
    }
  }
  if (!image) throw new Error('Workers AI got no image to read');
  const bytes = Uint8Array.from(atob(image.slice(image.indexOf(',') + 1)), (c) => c.charCodeAt(0));
  const out = await ai.run(WORKERS_AI_VISION_MODEL, { image: [...bytes], prompt: prompt.trim().slice(0, 8_000) || 'صف الصورة.', max_tokens: options.max_tokens || 3_000 }) as any;
  const text = typeof out === 'string' ? out : (out?.response || out?.description || '');
  if (!String(text).trim()) throw new Error('Workers AI returned an empty response');
  return String(text);
}

/**
 * Groq (free plan, no card). OpenAI-compatible, so it takes the message shape this file already builds, including the
 * data-URL images the OCR path sends. Its vision model caps a request at three images and bills each one as ~2k tokens,
 * and its per-minute token budget is small, so it is a reader for a page or a photo rather than a whole-lesson writer.
 */
async function callGroq(env: Env, messages: ProviderMessage[], options: ProviderOptions, model: string) {
  if (!env.GROQ_API_KEY) throw new Error('Groq is unavailable for this request');
  const maxTokens = model === GROQ_VISION_MODEL
    ? Math.min(options.max_tokens || GROQ_VISION_MAX_TOKENS, GROQ_VISION_MAX_TOKENS)
    : (options.max_tokens || 8_000);
  return requestJson(GROQ_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env.GROQ_API_KEY}` },
    body: JSON.stringify({
      model,
      messages,
      max_completion_tokens: maxTokens,
      ...(options.temperature != null ? { temperature: options.temperature } : {}),
      ...(options.response_format ? { response_format: options.response_format } : {}),
    }),
  }, 'groq', model, options.timeoutMs || 60_000);
}

/**
 * Cerebras (free trial credit, then pay as you go). It is the vision reader that measured best here: it read a
 * rendered Arabic page in 528ms and a degraded one in 606ms, and it takes the same data-URL image shape this file
 * already builds. Its output budget is capped because the free tier meters tokens per minute.
 */
export async function callCerebrasVision(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  if (!env.CEREBRAS_API_KEY) throw new Error('Cerebras is unavailable for this request');
  return requestJson(CEREBRAS_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env.CEREBRAS_API_KEY}` },
    body: JSON.stringify({
      model: CEREBRAS_VISION_MODEL,
      messages,
      max_completion_tokens: options.max_tokens || 1_200,
      ...(options.temperature != null ? { temperature: options.temperature } : {}),
      ...(options.response_format ? { response_format: options.response_format } : {}),
    }),
  }, 'cerebras', CEREBRAS_VISION_MODEL, options.timeoutMs || 45_000);
}

function callGroqVision(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  return callGroq(env, messages, options, GROQ_VISION_MODEL);
}

function callGroqText(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  return callGroq(env, messages, options, GROQ_TEXT_MODEL);
}

/**
 * Z.AI (GLM Flash). Both the vision and the text Flash models are priced at zero on their pricing page, so this is the
 * provider that keeps answering when every metered quota is spent. Same request shape as Groq, different base URL.
 */
async function callZai(env: Env, messages: ProviderMessage[], options: ProviderOptions, model: string) {
  if (!env.ZAI_API_KEY) throw new Error('Z.AI is unavailable for this request');
  return requestJson(ZAI_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env.ZAI_API_KEY}` },
    body: JSON.stringify({
      model,
      messages,
      max_tokens: options.max_tokens || 8_000,
      ...(options.temperature != null ? { temperature: options.temperature } : {}),
      ...(options.response_format ? { response_format: options.response_format } : {}),
    }),
  }, 'zai', model, options.timeoutMs || 60_000);
}

function callZaiVision(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  return callZai(env, messages, options, ZAI_VISION_MODEL);
}

function callZaiText(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  return callZai(env, messages, options, ZAI_TEXT_MODEL);
}

/**
 * NVIDIA NIM. One request shape for both halves, because the catalogue takes the OpenAI chat shape.
 *
 * Its key is a pool like every other provider's (NVIDIA_NIM_API_KEY_1..24, then NVIDIA_NIM_API_KEYS, then
 * NVIDIA_NIM_API_KEY), so a second key is a secret and never an edit. `reasoning_effort` is not sent: the catalogue
 * rejects a field a model does not declare, and the reasoning model reasons on its own. `response_format` is left out
 * for the same reason; the prompts already ask for JSON and the caller's validator is what decides.
 */
async function callNim(env: Env, messages: ProviderMessage[], options: ProviderOptions, model: string): Promise<ProviderOutput> {
  const pool = providerKeyPool(env, 'nim');
  if (!pool.length) throw new Error('NVIDIA NIM is unavailable for this request');
  const plan = keysForAttempt('nim', pool);
  const tried: number[] = [];
  let lastError: unknown;
  for (const entry of plan.attempt) {
    if (options.deadlineAt && options.deadlineAt - Date.now() < 3_000) break;
    tried.push(entry.index);
    try {
      const text = await requestJson(NIM_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${entry.key}` },
        body: JSON.stringify({
          model,
          messages,
          max_tokens: options.max_tokens || 8_000,
          ...(options.temperature != null ? { temperature: options.temperature } : {}),
        }),
      }, 'nim', model, options.timeoutMs || 60_000);
      releaseKey('nim', entry.index);
      return { text, model, ...(pool.length > 1 ? { keyIndex: entry.index } : {}) };
    } catch (rawError) {
      // Some providers echo the credential in an error body; nothing leaves here carrying a key.
      const error = scrubProviderError(env, rawError);
      if (!isKeyPaceFailure(error)) throw error;
      const waitMs = keyParkMs(error);
      parkKey('nim', entry.index, waitMs);
      console.warn(`nim ${model} key ${entry.index} parked for ${Math.round(waitMs / 1_000)}s after ${keyFailureKind(error)}`);
      lastError = error;
    }
  }
  // One key is the plain single-key setup: hand back exactly what it said.
  if (tried.length <= 1 && lastError) throw lastError;
  const status = (lastError as { status?: number } | null)?.status;
  throw new ProviderKeyPoolError('nim', tried.length, typeof status === 'number' ? status : null, lastWord(lastError));
}

/**
 * Text, across the two models this key can reach. A model that answers nothing usable (an empty completion, a 404 on
 * a retired id, a refusal) is a reason to ask the other one rather than to lose the section, the same way xKiro moves
 * between its models. A spent or rejected key belongs to the provider, so that ends the call instead of retrying.
 */
async function callNimText(env: Env, messages: ProviderMessage[], options: ProviderOptions): Promise<ProviderOutput> {
  let firstError: unknown;
  for (const model of [NIM_TEXT_MODEL, NIM_TEXT_FALLBACK_MODEL]) {
    try {
      return await callNim(env, messages, options, model);
    } catch (error) {
      if (!firstError) firstError = error;
      if (isKeyPaceFailure(error) || error instanceof ProviderKeyPoolError) throw error;
      console.warn(`nim ${model} did not answer, trying the next NIM model`, describeError(error));
    }
  }
  throw firstError instanceof Error ? firstError : new Error('NVIDIA NIM did not answer');
}

function callNimVision(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  return callNim(env, messages, options, NIM_VISION_MODEL);
}

/** Last resort for text: Workers AI needs no key at all, so a text feature still answers when every keyed provider is
 * spent. It shares the account's 10,000 free neurons a day with image generation, so it is the last entry, never first. */
async function callWorkersAiText(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  const ai = env.AI;
  if (!ai) throw new Error('Workers AI is unavailable for this request');
  const prompt = messages
    .map((message) => `${message.role}: ${contentText(message.content)}`.trim())
    .join('\n\n');
  const out = await ai.run(WORKERS_AI_TEXT_MODEL, {
    messages: [{ role: 'user', content: prompt }],
    max_tokens: options.max_tokens || 8_000,
  }) as any;
  const text = typeof out === 'string' ? out : (out?.response || '');
  if (!String(text).trim()) throw new Error('Workers AI returned an empty response');
  return String(text);
}


/** Gemini takes contents/parts rather than the OpenAI message shape the rest of the chain speaks. */
function geminiParts(content: unknown): Array<Record<string, unknown>> {
  if (typeof content === 'string') return [{ text: content }];
  if (!Array.isArray(content)) return [{ text: String(content ?? '') }];
  const parts: Array<Record<string, unknown>> = [];
  for (const item of content) {
    const record = item as Record<string, any>;
    if (!record) continue;
    if (record.type === 'text' && typeof record.text === 'string') { parts.push({ text: record.text }); continue; }
    if (record.type === 'image_url') {
      const url = String(record.image_url?.url || '');
      const match = /^data:([^;,]+);base64,([\s\S]+)$/.exec(url);
      if (match) parts.push({ inlineData: { mimeType: match[1], data: match[2] } });
      continue;
    }
    // A document part, which the extraction pipeline sends for a PDF whose pages have to be read as
    // images. It used to be dropped here without a word: the model got the prompt and no document,
    // answered with nothing usable, and every vision provider failed the same way, so the worker's
    // own recovery for a scanned PDF never worked. Same inline_data shape as an image, because the
    // payload is already the same base64 data URL.
    if (record.type === 'file') {
      const url = String(record.file?.file_data || record.file?.file_url || '');
      const match = /^data:([^;,]+);base64,([\s\S]+)$/.exec(url);
      if (!match) throw new Error('A document part reached the provider without a base64 data URL; refusing to send the prompt alone.');
      parts.push({ inlineData: { mimeType: match[1], data: match[2] } });
      continue;
    }
    if (typeof record.text === 'string') parts.push({ text: record.text });
  }
  return parts.length ? parts : [{ text: '' }];
}

async function callGemini(env: Env, messages: ProviderMessage[], options: ProviderOptions, model: string): Promise<string> {
  if (!env.GEMINI_API_KEY) throw new Error('Gemini is unavailable for this request');
  const systemText = messages
    .filter(message => message.role === 'system')
    .map(message => contentText(message.content))
    .join('\n')
    .trim();
  const contents = messages
    .filter(message => message.role !== 'system')
    .map(message => ({
      role: message.role === 'assistant' || message.role === 'model' ? 'model' : 'user',
      parts: geminiParts(message.content),
    }));
  const body: Record<string, unknown> = {
    contents,
    generationConfig: {
      maxOutputTokens: options.max_tokens || 8_000,
      // Gemini counts thinking inside maxOutputTokens; structured JSON jobs
      // starved on Arabic material. Measured 2026-12-29 direct: gemini-3.x
      // rejects thinkingBudget:0 with 400 INVALID_ARGUMENT (that was every
      // generate-questions call); thinkingLevel:'minimal' is accepted.
      // thinkingBudget belongs to gemini-2.5 only.
      ...(options.noReasoning
        ? { thinkingConfig: /^gemini-2\.5/.test(model) ? { thinkingBudget: 0 } : { thinkingLevel: 'minimal' } }
        : {}),
      ...(options.temperature != null ? { temperature: options.temperature } : {}),
      // Structured JSON jobs MUST ask Gemini for JSON mode: without it,
      // essay generation corrupted a key after the first long model answer
      // (`"number":2,text":`) in 4/4 measured runs, killing the whole chunk;
      // with responseMimeType it was valid 3/3 (2026-12-29 essay5 direct).
      ...(options.response_format ? { responseMimeType: 'application/json' } : {}),
    },
    ...(systemText ? { systemInstruction: { parts: [{ text: systemText }] } } : {}),
  };
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), options.timeoutMs || 90_000);
  try {
    const response = await fetch(`${GEMINI_BASE_URL}/${model}:generateContent?key=${encodeURIComponent(env.GEMINI_API_KEY as string)}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
      signal: controller.signal,
    });
    if (!response.ok) {
      const detail = await response.text().catch(() => '');
      throw new ProviderError(`gemini ${model} failed (${response.status})`, response.status, retryAfterMs(response), detail);
    }
    const payload: any = await response.json();
    const text = (payload?.candidates?.[0]?.content?.parts || []).map((part: any) => part?.text || '').join('');
    if (!String(text).trim()) throw new Error('Gemini returned an empty response');
    return String(text);
  } finally {
    clearTimeout(timer);
  }
}

function callGeminiVision(env: Env, messages: ProviderMessage[], options: ProviderOptions) {
  return callGemini(env, messages, options, GEMINI_VISION_MODEL);
}

const RATE_LIMIT_COOLDOWN_MS = 60_000;
const KEY_REJECTED_COOLDOWN_MS = 10 * 60_000;

/**
 * Per-provider cooldown. A spent quota is not a broken request: once a provider answers 429 (or rejects its key) the
 * chain stops sending it work for a while, so the next request goes straight to a provider that can answer instead of
 * paying a timeout first. Workers isolates are short-lived, so this is a fast local memory of "that one just said no",
 * not a global health registry; the cost of forgetting it is one wasted attempt.
 */
const providerCooldowns = new Map<string, number>();

/** Test hook: the cooldown outlives a single request, so a test starts from a clean slate. */
export function resetProviderHealth() {
  providerCooldowns.clear();
}

/** Which providers are cooling down and until when (epoch ms). Empty means every provider is available. */
export function providerHealth(): Record<string, number> {
  const now = Date.now();
  const health: Record<string, number> = {};
  for (const [provider, until] of providerCooldowns) if (until > now) health[provider] = until;
  return health;
}

function isCoolingDown(provider: string) {
  const until = providerCooldowns.get(provider);
  if (!until) return false;
  if (until > Date.now()) return true;
  providerCooldowns.delete(provider);
  return false;
}

/** 429 and a rejected key are worth remembering; a 5xx or an empty completion is usually a moment, so it is not. */
function noteProviderFailure(provider: string, error: unknown) {
  const status = error instanceof ProviderError ? error.status : undefined;
  const message = error instanceof Error ? error.message : String(error);
  const rateLimited = status === 429 || /429|rate limit|quota|too many requests/i.test(message);
  const rejected = status === 401 || status === 402 || status === 403
    || /401|402|403|unauthori[sz]ed|invalid api key/i.test(message);
  if (!rateLimited && !rejected) return;
  const wait = rejected
    ? KEY_REJECTED_COOLDOWN_MS
    : (error instanceof ProviderError && error.retryAfterMs) || RATE_LIMIT_COOLDOWN_MS;
  if (providerCooldowns.size > 32) providerCooldowns.clear();
  providerCooldowns.set(provider, Date.now() + wait);
  console.warn(`${provider} cooling down for ${Math.round(wait / 1_000)}s`, message);
}

function noteProviderSuccess(provider: string) {
  providerCooldowns.delete(provider);
}

/** The text of whatever was thrown, for a log line or a combined failure. */
function describeError(error: unknown): string {
  return error instanceof Error ? error.message : String(error ?? 'no error');
}

/**
 * What the last key actually said. The provider's own body is the useful half ("quota exceeded for this key"), and
 * it is already scrubbed by the time it gets here, so a pool failure names a reason instead of only a status.
 */
function lastWord(error: unknown): string {
  const body = (error as { body?: unknown } | null)?.body;
  if (typeof body === 'string' && body.trim()) return body.trim();
  return error instanceof Error ? error.message : String(error ?? 'no key answered');
}

/** Which providers this deployment can actually reach: a provider with no key is skipped, not reported as a failure. */
function hasCredentials(env: Env, provider: string) {
  switch (provider) {
    case 'xkiro': return hasProviderKeys(env, 'xkiro');
    case 'inception': return Boolean(env.INCEPTION_API_KEY);
    case 'workers-ai': return Boolean(env.AI);
    case 'workers-ai-text': return Boolean(env.AI);
    case 'cerebras': return Boolean(env.CEREBRAS_API_KEY);
    case 'groq': return Boolean(env.GROQ_API_KEY);
    case 'zai': return Boolean(env.ZAI_API_KEY);
    case 'gemini': return Boolean(env.GEMINI_API_KEY);
    case 'nim': return hasProviderKeys(env, 'nim');
    default: return false;
  }
}

/** Every provider the chain asked, and what each of them said. A request-level failure row uses this to name them. */
export class ProviderChainError extends Error {
  constructor(readonly failures: Array<{ provider: string; model: string; message: string }>) {
    super(failures.map(failure => failure.message).join(' | then | '));
    this.name = 'ProviderChainError';
  }
}

export function lowerReasoning(options: ProviderOptions): ProviderOptions {
  if (options.noReasoning) return options;
  const current = options.reasoning_effort || THINKING_REASONING_EFFORT;
  return { ...options, reasoning_effort: current === 'high' ? 'medium' : 'low' };
}

/**
 * True when a provider answered "not now" rather than "not this". A 429 is a pace refusal, and it has
 * to fall through or back off: treating it as a broken reply is what dropped two sections of an
 * 80-question bank when seven composer calls went out in a row.
 */
export function isProviderBusy(error: unknown): boolean {
  const status = (error as { status?: number } | null)?.status;
  if (status === 429 || status === 502 || status === 503 || status === 504) return true;
  // Our own deadline aborts with a bare AbortError ("This operation was aborted"):
  // that is a provider that did not answer in time, so it falls through / backs
  // off like a 503 instead of ending the section as a broken reply.
  if (error instanceof Error && error.name === 'AbortError') return true;
  const message = error instanceof Error ? error.message : String(error ?? '');
  return /\b(429|502|503|504)\b|rate limit|too many requests|overload|busy|timed out|timeout|aborted|network|fetch failed/i.test(message);
}

/** The provider's own `retry-after`, when it sent one. The only honest source for how long to wait. */
export function providerRetryAfterMs(error: unknown): number | undefined {
  const value = (error as { retryAfterMs?: number } | null)?.retryAfterMs;
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : undefined;
}

/**
 * The composer's text call: Cerebras first, because it was measured best on this protocol, then the
 * configured chain when Cerebras is rate-limited. The same extraction either way, and the questions
 * are the point, so a busy primary is a reason to ask someone else, not to drop a section.
 */
export async function generateSectionText(env: Env, messages: ProviderMessage[], options: ProviderOptions = {}): Promise<{ text: string; provider: string; model: string }> {
  // The extraction composer used to call Cerebras ahead of the chain, which made it the one text path
  // that did not start at Inception. It now takes the same chain as everything else: Inception first,
  // then the rest, with the tier floor and the shared health check applied as usual.
  return generateWithProviderChain(env, messages, options);
}

/**
 * The health key an attempt reports under.
 *
 * NIM's two halves fail independently: its vision model answers every image with a 503 from NVIDIA's own content
 * screening while its text model is fine. One key for both would let a vision failure park the provider and take text
 * with it, so each half keeps its own state. Every other provider has one capability that matters here and keeps one
 * key.
 */
function healthKeyFor(provider: string, multimodal: boolean): string {
  return provider === 'nim' ? (multimodal ? 'nim:vision' : 'nim:text') : provider;
}

/** Every health key an attempt of this kind must respect before it is worth making. */
function healthKeysFor(provider: string, multimodal: boolean): string[] {
  // A spent key or a rejected account is the provider's, not one capability's: the base key still parks both halves.
  return provider === 'nim' ? [healthKeyFor(provider, multimodal), provider] : [provider];
}

/**
 * The order an image is read in.
 *
 * Gemini Flash-Lite first: the owner measured it as the best reader of his own papers on 22 Dec 2026, fully correct
 * in a second with 500 requests a day per project. NIM's vision model second: it reads the same pages, has no daily
 * cap, and exists so a spent daily quota does not leave a scanned page unread. The free readers follow, Workers AI
 * last, because its neurons are a 10,000-a-day budget shared with image generation.
 */
function visionAttempts(env: Env): Array<[ProviderCall, string, string]> {
  const free: Array<[ProviderCall, string, string]> = [
    [callCerebrasVision, 'cerebras', CEREBRAS_VISION_MODEL],
    [callGroqVision, 'groq', GROQ_VISION_MODEL],
    [callZaiVision, 'zai', ZAI_VISION_MODEL],
  ];
  // The order below keeps the chain that was already there and puts NIM second, as the owner asked. The old chain
  // was not the same in both cases - with a Gemini key the free readers sat ahead of xKiro, and without one xKiro
  // led - so the two shapes are written out rather than forced into one.
  // NIM vision last among keyed readers: measured 422 content-screening on
  // document parts and 503s on images; it must not burn attempts ahead of
  // the free readers that actually answer. Document payloads skip it (and
  // cerebras/groq/zai) entirely via providerAcceptsPayload.
  const chain: Array<[ProviderCall, string, string]> = env.GEMINI_API_KEY
    ? [
        [callGeminiVision, 'gemini', GEMINI_VISION_MODEL],
        ...free,
        [callXkiro, 'xkiro', XKIRO_VISION_MODEL],
        [callNimVision, 'nim', NIM_VISION_MODEL],
      ]
    : [
        [callXkiro, 'xkiro', XKIRO_VISION_MODEL],
        ...free,
        [callNimVision, 'nim', NIM_VISION_MODEL],
      ];
  if (env.AI) chain.push([callWorkersAiVision, 'workers-ai', WORKERS_AI_VISION_MODEL]);
  return chain;
}

/**
 * The order a text call is answered in.
 *
 * Inception's mercury-3 leads until it retires on 28 December 2026; after that Groq writes in its place, which is the
 * owner's instruction from 22 Dec 2026 rather than an edit to remember that day. xKiro stays behind the leading
 * model, NIM follows as the fallback with no daily cap, then the free tiers, and Workers AI ends the chain because it
 * needs no key at all. A caller that explicitly asks for xKiro (preferXkiro) still gets it first.
 */
function textAttempts(options: ProviderOptions, now = Date.now()): Array<[ProviderCall, string, string]> {
  const retired = mercury3Retired(now);
  const chain: Array<[ProviderCall, string, string]> = [];
  // Measured 2026-12-29 representative 5 TF+essay chunk: Gemini Flash-Lite exact 5 in 2.9s;
  // NIM ultra 404, NIM qwen >90s. Gemini was vision-only, so text generation fell to slow chain.
  chain.push([callGeminiVision, 'gemini', GEMINI_VISION_MODEL]);
  if (options.preferXkiro && !options.forceGeminiFirst) chain.push([callXkiro, 'xkiro', XKIRO_VISION_MODEL]);
  if (retired) chain.push([callGroqText, 'groq', GROQ_TEXT_MODEL]);
  else chain.push([callInception, 'inception', INCEPTION_MODEL]);
  if (!options.preferXkiro || options.forceGeminiFirst) chain.push([callXkiro, 'xkiro', XKIRO_VISION_MODEL]);
  chain.push([callCerebrasText, 'cerebras', 'gpt-oss-120b']);
  chain.push([callNimText, 'nim', NIM_TEXT_MODEL]);
  if (!retired) chain.push([callGroqText, 'groq', GROQ_TEXT_MODEL]);
  chain.push([callZaiText, 'zai', ZAI_TEXT_MODEL], [callWorkersAiText, 'workers-ai-text', WORKERS_AI_TEXT_MODEL]);
  return chain;
}

export async function generateWithProviderChain(env: Env, messages: ProviderMessage[], options: ProviderOptions = {}): Promise<ProviderAnswer> {
  const kind = payloadKind(messages);
  const multimodal = kind !== 'text';
  const attempts: Array<[ProviderCall, string, string]> = multimodal ? visionAttempts(env) : textAttempts(options);
  // Free first for housekeeping work. The order only changes, never the set: a deployment without free keys
  // behaves exactly as it did before.
  if (options.preferFree && !options.forceGeminiFirst) {
    const freeOrder = ['nim', 'groq', 'zai', 'workers-ai-text', 'xkiro', 'inception'];
    const rank = (provider: string) => {
      const index = freeOrder.indexOf(provider);
      return index < 0 ? freeOrder.length : index;
    };
    attempts.sort((left, right) => rank(left[1]) - rank(right[1]));
  }
  // Skip providers that have no key, so a missing one is not reported as a failure.
  const configured = attempts
    .filter(([, provider]) => providerAcceptsPayload(provider, kind))
    .filter(([, provider]) => hasCredentials(env, provider))
    // The declared floor is not negotiable: a provider below it is not asked at all.
    .filter(([, provider]) => providerMeetsTier(env, provider, options.minTier));
  // Shared health, not isolate memory: a provider the probe has parked is skipped without being called at all.
  const sharedHealth = await readProviderHealth(env);
  const isParked = (provider: string) => healthKeysFor(provider, multimodal)
    .some(key => sharedHealth?.[key]?.status === 'parked');
  // Skip a provider that just answered 429 or rejected its key; if that would leave nothing, ignore the cooldown
  // rather than fail the turn on a guess about the future.
  const warm = configured.filter(([, provider]) => (options.forceGeminiFirst && provider === 'gemini') || (!isCoolingDown(provider) && !isParked(provider)));
  // Cooling providers go last, never vanish: slicing only warm ones left a
  // sequential matrix with a single forced provider once the rest cooled.
  const cooling = configured.filter(entry => !warm.includes(entry));
  const usableAll = [...warm, ...cooling];
  const usable = options.maxAttempts ? usableAll.slice(0, Math.max(1, options.maxAttempts)) : usableAll;
  if (!usable.length) {
    throw new Error(options.minTier
      ? `No provider at or above the ${options.minTier} tier is available for this task`
      : 'No AI provider is configured');
  }
  let lastError: unknown;
  const failures: string[] = [];
  const failureDetails: Array<{ provider: string; model: string; message: string }> = [];
  // Rate limits are pace, not failure: up to 3 passes with backoff, rotating
  // the tail each pass so sequential calls do not hammer one provider.
  for (let pass = 0; pass < 3; pass++) {
   const passProviders = pass === 0 ? usable
     : usable.map((_, i) => usable[(i + pass) % usable.length]);
   const passStartFailures = failureDetails.length;
   for (const [call, provider, requestedModel] of passProviders) {
    if (options.deadlineAt && options.deadlineAt - Date.now() < 3_000) {
      failures.push('Provider chain deadline exceeded.');
      break;
    }
    // The model the chain asked for, replaced by the one that answered when a provider has a model fallback.
    let model = requestedModel;
    let attemptOptions = options.deadlineAt
      ? { ...options, timeoutMs: Math.max(3_000, Math.min(options.timeoutMs || 60_000, options.deadlineAt - Date.now())) }
      : options;
    const attemptStart = Date.now();
    // An empty completion is usually transient (Inception) or the whole token
    // budget spent on hidden reasoning (xKiro finish: length). Retry the same
    // provider once with less reasoning before giving up on it.
    for (let tryNumber = 0; tryNumber < 2; tryNumber++) {
      try {
        const output = await call(env, normalizeMessagesFor(provider, messages), attemptOptions);
        const text = typeof output === 'string' ? output : output.text;
        const keyIndex = typeof output === 'string' ? undefined : output.keyIndex;
        // A provider with a model fallback (xKiro) can answer with its second model, and every diagnostic
        // downstream has to say so.
        if (typeof output !== 'string' && output.model) model = output.model;
        options.validateResponse?.(text, provider, model);
        noteProviderSuccess(provider);
        recordAiAttempt(env, { provider, model, status: 'success', latencyMs: Date.now() - attemptStart });
        reportProviderOutcome(env, healthKeyFor(provider, multimodal), { ok: true, latencyMs: Date.now() - attemptStart });
        // A text result is also the provider's own state, which is what the admin card's main row reads.
        if (healthKeyFor(provider, multimodal) !== provider) {
          reportProviderOutcome(env, provider, { ok: true, latencyMs: Date.now() - attemptStart });
        }
        return { text, provider, model, ...(keyIndex ? { keyIndex } : {}) };
      } catch (error) {
        lastError = error;
        const message = error instanceof Error ? error.message : String(error);
        console.warn(`${provider} failed`, error);
        if (tryNumber === 0 && /returned an empty response/.test(message) && !/finish: length/.test(message)) {
          attemptOptions = lowerReasoning(attemptOptions);
          continue;
        }
        failures.push(message);
        failureDetails.push({ provider, model, message });
        noteProviderFailure(provider, error);
        recordAiAttempt(env, { provider, model, status: 'error', latencyMs: Date.now() - attemptStart, error });
        reportProviderOutcome(env, healthKeyFor(provider, multimodal), {
          ok: false,
          latencyMs: Date.now() - attemptStart,
          error: error instanceof ProviderError
            ? { status: error.status ?? null, message: error.body || error.message, retryAfterMs: error.retryAfterMs }
            : { status: null, message: error instanceof Error ? error.message : String(error) },
        });
        // A text failure is the provider's too; a vision failure stays with the vision half, so an outage in NVIDIA's
        // screening cannot park the model that writes.
        if (!multimodal) {
          reportProviderOutcome(env, provider, {
            ok: false,
            latencyMs: Date.now() - attemptStart,
            error: error instanceof ProviderError
              ? { status: error.status ?? null, message: error.body || error.message, retryAfterMs: error.retryAfterMs }
              : { status: null, message: error instanceof Error ? error.message : String(error) },
          });
        }
        break;
      }
    }
  }
   const passFailures = failureDetails.slice(passStartFailures);
   // Backoff passes rotate a multi-provider chain; a single configured
   // provider with a spent key (429) must fail at once, not retry itself.
   const busy = usable.length > 1 && passFailures.length > 0 && passFailures.every(f => isProviderBusy(new Error(f.message)));
   if (!busy || pass === 2) break;
   const wait = Math.min(8_000, 1_500 * 2 ** pass);
   if (options.deadlineAt && options.deadlineAt - Date.now() < wait + 5_000) break;
   await new Promise(resolve => setTimeout(resolve, wait));
  }
  // With a fallback chain, say what every provider did so a failure is diagnosable.
  if (failureDetails.length) throw new ProviderChainError(failureDetails);
  // No provider was even tried (deadline already spent): say that, not a generic failure.
  throw lastError instanceof Error ? lastError : new Error(failures.join(' | ') || 'Configured AI provider failed');
}

/**
 * Streams a text completion from one provider (OpenAI-style server-sent events) and hands each text delta to onDelta.
 * Used for long structured output (whiteboard lessons) so the app can show the first part before the model finishes.
 * Returns the provider/model that served it. Throws when the provider is missing, answers an error, or sends no text.
 */
export async function streamProviderText(
  env: Env,
  messages: ProviderMessage[],
  options: ProviderOptions,
  onDelta: (text: string) => void,
  provider: StreamProvider = 'xkiro',
): Promise<{ provider: string; model: string; keyIndex?: number }> {
  messages = normalizeMessagesFor(provider, messages);
  const isX = provider === 'xkiro';
  const pool = providerKeyPool(env, provider);
  if (!pool.length) throw new Error(`${provider} is unavailable for this request`);
  const url = provider === 'xkiro' ? XKIRO_URL
    : provider === 'inception' ? INCEPTION_URL
    : provider === 'groq' ? GROQ_URL
    : ZAI_URL;
  // xKiro streams from the named model and falls back to the old one; the other providers have one model each.
  const models: readonly string[] = isX
    ? XKIRO_MODELS
    : [provider === 'inception' ? INCEPTION_MODEL : provider === 'groq' ? GROQ_TEXT_MODEL : ZAI_TEXT_MODEL];
  let emitted = 0;
  let keysTried = 0;
  let lastError: unknown;

  for (const model of models) {
    const plan = keysForAttempt(provider, pool);
    for (const entry of plan.attempt) {
      keysTried += 1;
      const timeout = timeoutFor(options.timeoutMs || 120_000);
      const attemptStart = Date.now();
      try {
        const response = await fetch(url, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${entry.key}` },
          body: JSON.stringify(isX
            ? xkiroChatBody(model, messages, options, { stream: true, defaultReasoning: 'low' })
            : provider === 'inception'
              ? { model, messages, stream: true, reasoning_effort: options.noReasoning ? 'instant' : options.reasoning_effort || THINKING_REASONING_EFFORT, max_completion_tokens: options.max_tokens || 12_000, temperature: options.temperature ?? 0.7 }
              // Groq and Z.AI both stream OpenAI-style events, so the reader below is unchanged for them.
              : provider === 'groq'
                ? { model, messages, stream: true, max_completion_tokens: options.max_tokens || 12_000, ...(options.temperature != null ? { temperature: options.temperature } : {}) }
                : { model, messages, stream: true, max_tokens: options.max_tokens || 12_000, ...(options.temperature != null ? { temperature: options.temperature } : {}) }),
          signal: timeout.signal,
        });
        if (!response.ok || !response.body) {
          await response.body?.cancel().catch(() => undefined);
          throw new ProviderError(`${provider} ${model} stream failed (${response.status})`, response.status, retryAfterMs(response));
        }
        const reader = response.body.getReader();
        const decoder = new TextDecoder();
        let pending = '';
        const handleLine = (rawLine: string) => {
          const line = rawLine.trim();
          if (!line.startsWith('data:')) return;
          const data = line.slice(5).trim();
          if (!data || data === '[DONE]') return;
          try {
            const delta = contentText(JSON.parse(data)?.choices?.[0]?.delta?.content);
            if (delta) { emitted += delta.length; onDelta(delta); }
          } catch { /* keep-alive or partial line */ }
        };
        for (;;) {
          const { value, done } = await reader.read();
          if (done) break;
          pending += decoder.decode(value, { stream: true });
          let nl: number;
          while ((nl = pending.indexOf('\n')) >= 0) {
            handleLine(pending.slice(0, nl));
            pending = pending.slice(nl + 1);
          }
        }
        // A provider (or a proxy in front of it) can close without a final
        // newline, and the decoder can still hold half of a multi-byte
        // character: flush both, or the last delta silently disappears.
        pending += decoder.decode();
        if (pending.trim()) handleLine(pending);
        if (!emitted) throw new Error(`${provider} ${model} stream returned an empty response`);
        releaseKey(provider, entry.index);
        noteProviderSuccess(provider);
        recordAiAttempt(env, { provider, model, status: 'success', latencyMs: Date.now() - attemptStart });
        reportProviderOutcome(env, provider, { ok: true, latencyMs: Date.now() - attemptStart });
        return { provider, model, ...(pool.length > 1 ? { keyIndex: entry.index } : {}) };
      } catch (rawError) {
        const error = scrubProviderError(env, rawError);
        // A key failure before the first delta is the key's: park it and open the stream on the next key. After a
        // delta the client already has text, and a second key would replay it, so it ends here.
        if (isKeyPaceFailure(error) && emitted === 0) {
          const waitMs = keyParkMs(error);
          parkKey(provider, entry.index, waitMs);
          console.warn(`${provider} ${model} key ${entry.index} parked for ${Math.round(waitMs / 1_000)}s after ${keyFailureKind(error)} before the first delta`,
            error instanceof Error ? error.message : String(error));
          lastError = error;
          continue;
        }
        if (emitted === 0) {
          // Not the key's fault and nothing has been sent yet: the next model may accept what this one refused.
          // A spent or rejected key belongs to the provider, so that one ends the stream instead.
          lastError = error;
          if (isKeyPaceFailure(error) || error instanceof ProviderKeyPoolError) throw error;
          const next = models[models.indexOf(model) + 1];
          console.warn(`${provider} ${model} did not stream, ${next ? `trying ${next}` : 'no model left'}`,
            error instanceof Error ? error.message : String(error));
          break;
        }
        noteProviderFailure(provider, error);
        recordAiAttempt(env, { provider, model, status: 'error', latencyMs: Date.now() - attemptStart, error });
        reportProviderOutcome(env, provider, {
          ok: false,
          latencyMs: Date.now() - attemptStart,
          error: error instanceof ProviderError
            ? { status: error.status ?? null, message: error.body || error.message, retryAfterMs: error.retryAfterMs }
            : { status: null, message: error instanceof Error ? error.message : String(error) },
        });
        throw error;
      } finally {
        timeout.dispose();
      }
    }
  }

  // A model or request problem, not a spent pool: say what it was rather than blaming the keys.
  if (lastError && !isKeyPaceFailure(lastError)) throw lastError;
  // One key is the old single-key setup: hand back exactly what it said, as it always did.
  if (keysTried <= 1 && lastError) throw lastError;
  const status = (lastError as { status?: number } | null)?.status;
  throw new ProviderKeyPoolError(
    provider,
    keysTried,
    typeof status === 'number' ? status : null,
    lastWord(lastError),
  );
}
