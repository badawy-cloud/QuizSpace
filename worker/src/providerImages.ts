/**
 * Image creation through xKiro's asynchronous image API.
 *
 * The provider answers a submit with 202 and a job id, and the image lands tens of seconds to a few minutes later.
 * No worker request can hold that long, so the shape is three small steps: the worker submits and returns the job id
 * at once, the client asks for the status, and the worker asks the provider. Nothing blocks.
 *
 * The job belongs to the account whose key created it, and these keys are on separate accounts, so a job is always
 * polled with the key that submitted it. Key rotation belongs to submit (a spent key is parked and the next one
 * submits); polling a job with a different account's key would simply not find the job.
 */
import type { Env } from './platform';
import {
  ProviderKeyPoolError,
  isKeyPaceFailure,
  keyFailureKind,
  keyParkMs,
  keysForAttempt,
  parkKey,
  providerKeyPool,
  releaseKey,
  scrubProviderError,
  type ProviderKey,
} from './providerKeys';

/** The image model the owner named. Free for everyone on xKiro, generation only (no source-image edits). */
export const SENSENOVA_IMAGE_MODEL = 'sensenova/sensenova-u1.5-lite';
const IMAGE_URL = 'https://api.xkiro.com/v1/images/generations';
const SUBMIT_TIMEOUT_MS = 30_000;
const POLL_TIMEOUT_MS = 20_000;
/** A prompt longer than this is a paste of a document, not a description of an image. */
export const IMAGE_PROMPT_MAX = 2_000;

export type ImageJobStatus = 'processing' | 'succeeded' | 'failed' | 'blocked';

export type ImageSubmit = {
  jobId: string;
  status: ImageJobStatus;
  provider: 'xkiro';
  model: string;
  /** Which pool key submitted it. The only name a key is ever described by. */
  keyIndex: number;
};

export type ImageStatus = {
  status: ImageJobStatus;
  provider: 'xkiro';
  model: string;
  keyIndex: number;
  /** CDN link once the job succeeded. */
  url?: string;
  /** The provider's own reason when the job failed or was blocked. */
  error?: string;
};

function timeoutFor(ms: number) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), ms);
  return { signal: controller.signal, dispose: () => clearTimeout(timer) };
}

async function callImageApi(url: string, key: string, init: RequestInit, timeoutMs: number): Promise<any> {
  const timeout = timeoutFor(timeoutMs);
  try {
    const response = await fetch(url, {
      ...init,
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}`, ...(init.headers || {}) },
      signal: timeout.signal,
    });
    const payload: any = await response.json().catch(() => ({}));
    if (!response.ok) {
      const message = payload?.error?.message || `xKiro image request failed (${response.status})`;
      throw Object.assign(new Error(message), { status: response.status, body: JSON.stringify(payload).slice(0, 400) });
    }
    return payload;
  } finally {
    timeout.dispose();
  }
}

/** Submit a prompt and return the job id at once. A spent or rejected key is parked and the next one submits. */
export async function submitImageJob(env: Env, prompt: string, size = '1024x1024'): Promise<ImageSubmit> {
  const text = String(prompt || '').trim();
  if (!text) throw new Error('An image prompt is required');
  if (text.length > IMAGE_PROMPT_MAX) throw new Error(`The image prompt is longer than ${IMAGE_PROMPT_MAX} characters`);
  const pool = providerKeyPool(env, 'xkiro');
  if (!pool.length) throw new Error('xKiro is unavailable for this request');

  const plan = keysForAttempt('xkiro', pool);
  const tried: number[] = [];
  let lastError: unknown;
  for (const entry of plan.attempt) {
    tried.push(entry.index);
    try {
      const job = await callImageApi(IMAGE_URL, entry.key, {
        method: 'POST',
        body: JSON.stringify({ model: SENSENOVA_IMAGE_MODEL, prompt: text, n: 1, size }),
      }, SUBMIT_TIMEOUT_MS);
      if (!job?.id) throw new Error('xKiro accepted the image request without a job id');
      releaseKey('xkiro', entry.index);
      return { jobId: String(job.id), status: (job.status as ImageJobStatus) || 'processing', provider: 'xkiro', model: SENSENOVA_IMAGE_MODEL, keyIndex: entry.index };
    } catch (rawError) {
      const error = scrubProviderError(env, rawError);
      if (!isKeyPaceFailure(error)) throw error;
      const waitMs = keyParkMs(error);
      parkKey('xkiro', entry.index, waitMs);
      console.warn(`xkiro image key ${entry.index} parked for ${Math.round(waitMs / 1_000)}s after ${keyFailureKind(error)}`,
        error instanceof Error ? error.message : String(error));
      lastError = error;
    }
  }
  if (tried.length <= 1 && lastError) throw lastError;
  const status = (lastError as { status?: number } | null)?.status;
  throw new ProviderKeyPoolError('xkiro', tried.length, typeof status === 'number' ? status : null,
    lastError instanceof Error ? lastError.message : String(lastError ?? 'no key answered'));
}

/**
 * Read one job. Polled with the key that submitted it: the job lives on that key's account, so a different key would
 * only fail to find it. The key is used even while parked, because reading a job is one small call, not new load.
 */
export async function readImageJob(env: Env, jobId: string, keyIndex: number): Promise<ImageStatus> {
  const id = String(jobId || '').trim();
  if (!id) throw new Error('A job id is required');
  const pool = providerKeyPool(env, 'xkiro');
  const entry: ProviderKey | undefined = pool.find(candidate => candidate.index === keyIndex);
  if (!entry) throw new Error('The key that submitted this image is no longer configured');

  const job = await callImageApi(`${IMAGE_URL}/${encodeURIComponent(id)}`, entry.key, { method: 'GET' }, POLL_TIMEOUT_MS);
  const status = (job?.status as ImageJobStatus) || 'processing';
  const url = Array.isArray(job?.data) && typeof job.data[0]?.url === 'string' ? job.data[0].url : undefined;
  return {
    status,
    provider: 'xkiro',
    model: SENSENOVA_IMAGE_MODEL,
    keyIndex,
    ...(url ? { url } : {}),
    ...(job?.error?.message ? { error: String(job.error.message).slice(0, 300) } : {}),
  };
}
