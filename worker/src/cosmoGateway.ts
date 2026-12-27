import type { Env } from './platform';
import { readMemberPlanTier } from './aiDailyCaps';

export interface CosmoGatewayHistoryItem { role: string; content: string }
export interface CosmoGatewayResult { text: string; provider: 'cosmo-gateway'; model: 'instinct' }
type FetchFn = typeof fetch;

const DEFAULT_GATEWAY_URL = 'https://cosmo-gateway.yo01009950871.workers.dev';
const DEFAULT_WAIT_MS = 45_000;
const POLL_MS = 2_000;
const MAX_GATEWAY_MESSAGE = 3_900;

export function cosmoGatewayEnabled(env: Env): boolean {
  return env.COSMO_GATEWAY_ENABLED === '1' || env.COSMO_GATEWAY_ENABLED === 'true';
}

/**
 * The member's own reference at the gateway: stable for one member, different for another, and not
 * reversible back to the account. A plain UUID would hand the gateway the identity we keep private, and
 * the per-conversation hash it used before could not carry a daily limit across a member's conversations.
 * Keyed with a worker secret so nobody outside the worker can recompute it.
 */
export async function memberRef(secret: string, userId: string): Promise<string> {
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const signature = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(userId));
  const hex = [...new Uint8Array(signature)].map(byte => byte.toString(16).padStart(2, '0')).join('');
  return `m-${hex.slice(0, 32)}`;
}

export async function anonymousConversationRef(userId: string, conversationId: unknown): Promise<string> {
  const conversation = typeof conversationId === 'string' && conversationId.trim() ? conversationId.trim().slice(0, 200) : crypto.randomUUID();
  const bytes = new TextEncoder().encode(`${userId}:${conversation}`);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  const hex = [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, '0')).join('');
  return `cosmo-${hex.slice(0, 32)}`;
}

export function composeGatewayMessage(prompt: string, history: CosmoGatewayHistoryItem[] = []): string {
  const instruction = 'أنت Cosmo AI، مساعد تعليمي داخل QuizSpace. أجب بلغة المستخدم بوضوح واختصار، من غير إيموجي، ولا تدّعِ فتح ملف أو بحث أو إنشاء شيء لم يحدث.';
  const recent = history.slice(-5)
    .map(item => `${item.role === 'assistant' ? 'Cosmo' : 'المستخدم'}: ${item.content.trim().slice(0, 500)}`)
    .filter(line => line.length > 12)
    .join('\n');
  const current = `المستخدم: ${prompt.trim().slice(0, 2_500)}`;
  const composed = [instruction, recent ? `سياق المحادثة:\n${recent}` : '', current].filter(Boolean).join('\n\n');
  return composed.slice(0, MAX_GATEWAY_MESSAGE);
}

const sleep = (ms: number) => new Promise(resolve => setTimeout(resolve, ms));

export async function tryCosmoGateway(
  env: Env,
  input: { prompt: string; history?: CosmoGatewayHistoryItem[]; conversationId?: unknown; userId: string; explain?: boolean },
  deps: { fetchFn?: FetchFn; sleepFn?: (ms: number) => Promise<unknown>; nowFn?: () => number } = {},
): Promise<CosmoGatewayResult | null> {
  // The gateway belongs to the explain path and to nothing else. Turned on for the whole worker, it took
  // every plain text turn in Cosmo, so one member's ordinary messages spent a shared daily budget that the
  // whole product then had to wait on. A caller has to ask for it by name.
  if (!cosmoGatewayEnabled(env) || input.explain !== true || !input.prompt.trim()) return null;
  const fetchFn = deps.fetchFn ?? fetch;
  const sleepFn = deps.sleepFn ?? sleep;
  const nowFn = deps.nowFn ?? Date.now;
  const base = (env.COSMO_GATEWAY_URL || DEFAULT_GATEWAY_URL).replace(/\/$/, '');
  const configuredWait = Number(env.COSMO_GATEWAY_WAIT_MS);
  const waitMs = Number.isFinite(configuredWait) && configuredWait >= 0 ? Math.min(configuredWait, DEFAULT_WAIT_MS) : DEFAULT_WAIT_MS;
  try {
    const conversationRef = await anonymousConversationRef(input.userId, input.conversationId);
    const secret = String(env.COSMO_USERREF_SECRET || '').trim();
    // Without the secret there is no safe way to name a member, so the turn stays anonymous rather than
    // sending the account id: the daily limit is coarser that way, the identity never leaves the worker.
    const userRef = secret ? await memberRef(secret, input.userId) : conversationRef;
    const created = await fetchFn(`${base}/v1/messages`, {
      method: 'POST',
      headers: { 'content-type': 'application/json', ...(env.COSMO_CLIENT_TOKEN ? { authorization: `Bearer ${env.COSMO_CLIENT_TOKEN}` } : {}) },
      body: JSON.stringify({ conversation_id: conversationRef, user_ref: userRef, plan: await readMemberPlanTier(env, input.userId) ?? undefined, message: composeGatewayMessage(input.prompt, input.history) }),
    });
    if (!created.ok) return null;
    const createdBody: any = await created.json().catch(() => null);
    const id = typeof createdBody?.id === 'string' ? createdBody.id : '';
    if (!id) return null;
    const deadline = nowFn() + waitMs;
    while (true) {
      const readToken = typeof createdBody?.read_token === 'string' ? createdBody.read_token : '';
      const status = await fetchFn(`${base}/v1/messages/${encodeURIComponent(id)}`, readToken ? { headers: { 'x-read-token': readToken } } : undefined);
      if (status.ok) {
        const body: any = await status.json().catch(() => null);
        if (body?.status === 'done' && typeof body.reply === 'string' && body.reply.trim()) {
          return { text: body.reply.trim(), provider: 'cosmo-gateway', model: 'instinct' };
        }
        if (body?.fallback || body?.status === 'expired') return null;
      }
      if (nowFn() >= deadline) return null;
      await sleepFn(Math.min(POLL_MS, Math.max(0, deadline - nowFn())));
    }
  } catch (error) {
    console.warn('cosmo gateway unavailable; falling back to current models', error);
    return null;
  }
}
