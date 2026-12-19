import type { Env } from '../platform';
import { isAdminUser } from './adminAiRoutes';
import { isAuthenticated, json, routePath, type RouteContext, type RouteResult } from '../routes';

/**
 * Temporary, admin-only diagnostic route for evaluating two candidate providers before the chain adopts either of
 * them. It is additive: it answers one path, it writes nothing, and it is removed once the evaluation is done.
 *
 * Nothing here chooses a provider for real traffic and nothing here logs a prompt, an image or a key.
 */
export const ADMIN_PROVIDER_EVAL_PATH = '/api/ai/admin/provider-eval';
const DEFAULT_MAX_PROMPT_CHARS = 1000;
const MAX_PROMPT_CHARS = 6000;
const MAX_IMAGE_DATA_URL_CHARS = 1_500_000;
const MAX_MODEL_CHARS = 120;
const TIMEOUT_MS = 45_000;

type Provider = 'mistral' | 'cerebras';
type EvalBody = { action?: unknown; provider?: unknown; model?: unknown; prompt?: unknown; imageDataUrl?: unknown; imageDataUrls?: unknown; maxCompletionTokens?: unknown; reasoningEffort?: unknown; maxPromptChars?: unknown };
/** More than one image is the only way to find out which account tier a key is on: the trial caps at 2, pay-as-you-go at 10. */
const MAX_IMAGES = 10;

const PROVIDERS: Record<Provider, { key: (env: Env) => string | undefined; base: string }> = {
  mistral: { key: env => env.MISTRAL_API_KEY, base: 'https://api.mistral.ai/v1' },
  cerebras: { key: env => env.CEREBRAS_API_KEY, base: 'https://api.cerebras.ai/v1' },
};

function isProvider(value: unknown): value is Provider {
  return value === 'mistral' || value === 'cerebras';
}

function validImageDataUrl(value: unknown): value is string {
  if (typeof value !== 'string' || value.length > MAX_IMAGE_DATA_URL_CHARS) return false;
  const match = /^data:image\/(png|jpeg|webp);base64,([A-Za-z0-9+/]+={0,2})$/.exec(value);
  if (!match) return false;
  try {
    const decoded = atob(match[2]);
    return decoded.length > 0 && decoded.length <= 1024 * 1024;
  } catch {
    return false;
  }
}

async function timedFetch(url: string, init: RequestInit) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  const started = Date.now();
  try {
    const response = await fetch(url, { ...init, signal: controller.signal });
    return { response, latencyMs: Date.now() - started };
  } finally {
    clearTimeout(timer);
  }
}

export async function handleAdminProviderEvalRoute(context: RouteContext, body: unknown): Promise<RouteResult> {
  const { request, env, headers, userId } = context;
  if (routePath(request) !== ADMIN_PROVIDER_EVAL_PATH) return null;
  // Temporary tooling: it forwards prompts and images to third-party providers on the company's keys,
  // so it is mounted only when ENABLE_PROVIDER_EVAL=1 is set, and answers as if it did not exist otherwise.
  if (env.ENABLE_PROVIDER_EVAL !== '1') return json({ error: 'Not found' }, 404, headers);
  if (request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, headers);
  if (!isAuthenticated(userId)) return json({ error: 'Authentication required' }, 401, headers);
  if (!(await isAdminUser(env, userId))) return json({ error: 'Not authorized' }, 403, headers);
  if (!body || typeof body !== 'object' || Array.isArray(body)) return json({ error: 'Invalid request' }, 400, headers);
  const input = body as EvalBody;
  if (!isProvider(input.provider)) return json({ error: 'Invalid provider' }, 400, headers);
  const provider = input.provider;
  const spec = PROVIDERS[provider];
  const apiKey = spec.key(env);
  if (!apiKey) return json({ error: 'Provider key is not configured' }, 503, headers);

  if (input.action === 'models') {
    try {
      const { response, latencyMs } = await timedFetch(`${spec.base}/models`, {
        method: 'GET',
        headers: { Authorization: `Bearer ${apiKey}`, Accept: 'application/json' },
      });
      if (!response.ok) return json({ provider, action: 'models', ok: false, status: response.status, latencyMs, errorBody: (await response.text()).slice(0, 400) }, 200, headers);
      const payload = await response.json() as { data?: Array<{ id?: unknown }> };
      const models = Array.isArray(payload?.data)
        ? payload.data.map(item => item?.id).filter((id): id is string => typeof id === 'string').slice(0, 500)
        : [];
      return json({ provider, action: 'models', ok: true, status: response.status, latencyMs, models }, 200, headers);
    } catch {
      return json({ provider, action: 'models', ok: false, status: null, latencyMs: null }, 200, headers);
    }
  }

  if (input.action !== 'completion') return json({ error: 'Invalid action' }, 400, headers);
  if (typeof input.model !== 'string' || !input.model.trim() || input.model.length > MAX_MODEL_CHARS) {
    return json({ error: 'Invalid model' }, 400, headers);
  }
  const maxPromptChars = input.maxPromptChars === undefined ? DEFAULT_MAX_PROMPT_CHARS : input.maxPromptChars;
  if (!Number.isInteger(maxPromptChars) || Number(maxPromptChars) < 1 || Number(maxPromptChars) > MAX_PROMPT_CHARS) {
    return json({ error: 'Invalid max prompt characters' }, 400, headers);
  }
  if (typeof input.prompt !== 'string' || !input.prompt.trim() || input.prompt.length > Number(maxPromptChars)) {
    return json({ error: 'Invalid prompt' }, 400, headers);
  }
  const maxCompletionTokens = input.maxCompletionTokens === undefined ? 256 : input.maxCompletionTokens;
  if (!Number.isInteger(maxCompletionTokens) || Number(maxCompletionTokens) < 1 || Number(maxCompletionTokens) > 8192) {
    return json({ error: 'Invalid max completion tokens' }, 400, headers);
  }
  const reasoningEffort = input.reasoningEffort;
  if (reasoningEffort !== undefined && !(provider === 'cerebras' && ['none', 'low', 'medium', 'high'].includes(String(reasoningEffort)))) {
    return json({ error: 'Invalid reasoning effort' }, 400, headers);
  }
  const imageList = Array.isArray(input.imageDataUrls)
    ? input.imageDataUrls
    : input.imageDataUrl === undefined ? [] : [input.imageDataUrl];
  if (imageList.length > MAX_IMAGES) return json({ error: 'Too many images' }, 400, headers);
  for (const item of imageList) {
    if (!validImageDataUrl(item)) return json({ error: 'Invalid image data URL' }, 400, headers);
  }

  const content = imageList.length === 0
    ? input.prompt
    : [
        { type: 'text', text: input.prompt },
        ...imageList.map(url => ({ type: 'image_url', image_url: { url } })),
      ];
  const requestBody: Record<string, unknown> = {
    model: input.model.trim(),
    messages: [{ role: 'user', content }],
    temperature: 0,
    ...(provider === 'mistral' ? { max_tokens: maxCompletionTokens } : { max_completion_tokens: maxCompletionTokens }),
    ...(provider === 'cerebras' && reasoningEffort !== undefined ? { reasoning_effort: reasoningEffort } : {}),
  };

  try {
    const { response, latencyMs } = await timedFetch(`${spec.base}/chat/completions`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json', Accept: 'application/json' },
      body: JSON.stringify(requestBody),
    });
    if (!response.ok) return json({ provider, model: input.model.trim(), ok: false, status: response.status, latencyMs, errorBody: (await response.text()).slice(0, 400) }, 200, headers);
    const payload = await response.json() as { model?: unknown; choices?: Array<{ message?: { content?: unknown } }>; usage?: unknown };
    const choice = payload?.choices?.[0]?.message?.content;
    const answer = typeof choice === 'string' ? choice : '';
    return json({
      provider,
      model: input.model.trim(),
      returnedModel: typeof payload?.model === 'string' ? payload.model : null,
      ok: response.ok && answer.length > 0,
      status: response.status,
      latencyMs,
      answer,
      usage: payload?.usage ?? null,
      imageSubmitted: imageList.length > 0,
      imageCount: imageList.length,
    }, 200, headers);
  } catch {
    return json({ provider, model: input.model.trim(), ok: false, status: null, latencyMs: null }, 200, headers);
  }
}
