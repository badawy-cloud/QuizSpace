/**
 * Pure helpers for the admin AI model card: turning recorded attempts into a state a person can read at a glance.
 * No network and no React here, so the rules stay testable on their own.
 */

export type AiModelCapability = 'vision' | 'text';
export type AiModelTier = 'paid' | 'free' | 'included';

export type AiModelHealth = {
  key: string;
  provider: string;
  model: string;
  label: string;
  tier: AiModelTier;
  capabilities: AiModelCapability[];
  configured: boolean;
  attempts: number;
  successes: number;
  failures: number;
  successRate: number | null;
  avgLatencyMs: number | null;
  lastSeenAt: string | null;
  lastError: { category: string; httpStatus: number | null; message: string; at: string } | null;
};

export type AiFailureCause = {
  provider: string;
  model: string;
  category: string;
  httpStatus: number | null;
  message: string;
  count: number;
  lastSeenAt: string;
};

export type AiAttempt = {
  provider: string;
  model: string;
  status: 'success' | 'error';
  latencyMs: number | null;
  createdAt: string;
  errorCategory: string | null;
  message: string | null;
};

export type AiProviderProbe = {
  provider: string;
  status: 'up' | 'parked' | 'unconfigured' | 'unknown';
  lastCheckedAt: string | null;
  latencyMs: number | null;
  error: { code: number | null; category: string; message: string; at: string } | null;
  nextProbeAt: string | null;
  consecutiveFailures: number;
  successes: number;
  failures: number;
};

export type AiModelHealthSnapshot = {
  generatedAt: string;
  windowHours: number;
  coolingDown: Record<string, number>;
  models: AiModelHealth[];
  failures: AiFailureCause[];
  attempts: AiAttempt[];
  probes: AiProviderProbe[];
  totals: { attempts: number; successes: number; failures: number };
};

export type AiModelState = 'ok' | 'degraded' | 'failing' | 'cooling' | 'no-key' | 'idle';

export const AI_ATTEMPT_OPERATION = 'ai_model_attempt';

/** True for a row that explains one provider attempt, false for a whole request. */
export function isAttemptLog(log: { operation?: string | null } | null | undefined): boolean {
  return Boolean(log && log.operation === AI_ATTEMPT_OPERATION);
}

const HTTP_PREFIX = /^HTTP (\d{3}):\s*/;

export function parseHttpStatus(message: string | null | undefined): number | null {
  if (typeof message !== 'string') return null;
  const match = message.match(HTTP_PREFIX);
  return match ? Number(match[1]) : null;
}

/**
 * The provider's own words for a failure. These APIs wrap the real reason in JSON, so unwrap it and
 * keep the code they returned: a row says what the provider said, never a category label standing in
 * for it. Returns null when the provider said nothing usable, and the caller falls back to the label.
 */
export function providerErrorDetail(raw: string | null | undefined): { code: string | null; text: string } | null {
  if (typeof raw !== 'string' || !raw.trim()) return null;
  let text = raw.trim().replace(HTTP_PREFIX, '');
  let code: string | null = null;
  for (let depth = 0; depth < 2; depth += 1) {
    if (!text.startsWith('{')) break;
    try {
      const parsed = JSON.parse(text) as Record<string, unknown>;
      const inner = (parsed?.error ?? parsed) as Record<string, unknown>;
      const codeValue = inner?.code ?? parsed?.code;
      if (code === null && (typeof codeValue === 'string' || typeof codeValue === 'number')) code = String(codeValue);
      const message = typeof inner?.message === 'string'
        ? inner.message
        : typeof parsed?.message === 'string'
          ? parsed.message
          : null;
      if (!message) break;
      text = message.trim();
    } catch {
      break;
    }
  }
  return { code, text };
}

/** The whole reason stays in the cell's tooltip, so the visible text can be clipped. */
export function clipText(text: string, max = 96): string {
  if (text.length <= max) return text;
  return `${text.slice(0, max - 1).trimEnd()}…`;
}

/** A provider that just refused work is cooling down even when its history still looks healthy. */
export function modelState(
  model: Pick<AiModelHealth, 'configured' | 'attempts' | 'successes' | 'failures' | 'successRate' | 'provider'>,
  coolingDown: Record<string, number> = {},
  now: number = Date.now(),
): AiModelState {
  const until = coolingDown?.[model.provider];
  if (typeof until === 'number' && until > now) return 'cooling';
  if (!model.configured) return 'no-key';
  if (!model.attempts) return 'idle';
  if (model.successes === 0 && model.failures > 0) return 'failing';
  if (model.attempts >= 3 && (model.successRate ?? 1) < 0.6) return 'degraded';
  return 'ok';
}

export type ProbeStateLabel = 'up' | 'parked' | 'unconfigured' | 'unknown';

const PROBE_LABELS: Record<ProbeStateLabel, { ar: string; en: string }> = {
  up: { ar: 'يعمل', en: 'Up' },
  parked: { ar: 'موقوف مؤقتاً', en: 'Parked' },
  unconfigured: { ar: 'بدون مفتاح', en: 'No key' },
  unknown: { ar: 'لم يُفحص بعد', en: 'Not probed yet' },
};

export function probeStateLabel(status: string | null | undefined, isAr: boolean): string {
  const entry = PROBE_LABELS[(status || 'unknown') as ProbeStateLabel] || PROBE_LABELS.unknown;
  return entry[isAr ? 'ar' : 'en'];
}

export function probeStateClasses(status: string | null | undefined): string {
  if (status === 'up') return 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300';
  if (status === 'parked') return 'bg-rose-500/15 text-rose-700 dark:text-rose-300';
  return 'bg-slate-500/15 text-slate-600 dark:text-slate-300';
}

/** "بعد 4 د" for the next probe, so the card answers "when will it try again" without arithmetic. */
export function formatUntil(iso: string | null | undefined, now: number = Date.now(), isAr = true): string {
  if (!iso) return '—';
  const at = Date.parse(iso);
  if (!Number.isFinite(at)) return '—';
  const minutes = Math.round((at - now) / 60_000);
  if (minutes <= 0) return isAr ? 'الآن' : 'now';
  if (minutes < 60) return isAr ? `بعد ${minutes} د` : `in ${minutes}m`;
  const hours = Math.round(minutes / 60);
  return isAr ? `بعد ${hours} س` : `in ${hours}h`;
}

const STATE_LABELS: Record<AiModelState, { ar: string; en: string }> = {
  ok: { ar: 'سليم', en: 'Healthy' },
  degraded: { ar: 'متذبذب', en: 'Degraded' },
  failing: { ar: 'فاشل', en: 'Failing' },
  cooling: { ar: 'في فترة تبريد', en: 'Cooling down' },
  'no-key': { ar: 'بدون مفتاح', en: 'No key' },
  idle: { ar: 'لا توجد طلبات', en: 'No requests' },
};

export function modelStateLabel(state: AiModelState, isAr: boolean): string {
  return STATE_LABELS[state]?.[isAr ? 'ar' : 'en'] || state;
}

export function modelStateClasses(state: AiModelState): string {
  switch (state) {
    case 'ok': return 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300';
    case 'degraded': return 'bg-amber-500/15 text-amber-700 dark:text-amber-300';
    case 'failing': return 'bg-rose-500/15 text-rose-700 dark:text-rose-300';
    case 'cooling': return 'bg-sky-500/15 text-sky-700 dark:text-sky-300';
    default: return 'bg-slate-500/15 text-slate-600 dark:text-slate-300';
  }
}

const FAILURE_LABELS: Record<string, { ar: string; en: string }> = {
  rate_limit: { ar: 'الحصة مستهلكة (429)', en: 'Quota spent (429)' },
  auth: { ar: 'المفتاح مرفوض', en: 'Key rejected' },
  timeout: { ar: 'انتهت المهلة', en: 'Timed out' },
  empty_response: { ar: 'رد فارغ', en: 'Empty response' },
  invalid_response: { ar: 'رد غير صالح', en: 'Invalid response' },
  http_5xx: { ar: 'عطل عند المزود (5xx)', en: 'Provider fault (5xx)' },
  http_4xx: { ar: 'طلب مرفوض (4xx)', en: 'Request rejected (4xx)' },
  network: { ar: 'انقطاع الشبكة', en: 'Network error' },
  provider_error: { ar: 'خطأ غير مصنّف', en: 'Unclassified error' },
};

export function failureLabel(category: string | null | undefined, isAr: boolean): string {
  const entry = FAILURE_LABELS[category || 'provider_error'] || FAILURE_LABELS.provider_error;
  return entry[isAr ? 'ar' : 'en'];
}

export function failureClasses(category: string | null | undefined): string {
  if (category === 'rate_limit') return 'bg-amber-500/15 text-amber-700 dark:text-amber-300';
  if (category === 'auth') return 'bg-rose-500/15 text-rose-700 dark:text-rose-300';
  if (category === 'timeout' || category === 'network') return 'bg-sky-500/15 text-sky-700 dark:text-sky-300';
  return 'bg-slate-500/15 text-slate-600 dark:text-slate-300';
}

export function tierLabel(tier: AiModelTier, isAr: boolean): string {
  if (tier === 'free') return isAr ? 'مجاني' : 'Free';
  if (tier === 'included') return isAr ? 'مضمّن' : 'Included';
  return isAr ? 'مدفوع' : 'Paid';
}

export function capabilityLabel(capability: AiModelCapability, isAr: boolean): string {
  if (capability === 'vision') return isAr ? 'يقرأ الصور' : 'Reads images';
  return isAr ? 'نصوص' : 'Text';
}

export function formatLatency(ms: number | null | undefined): string {
  if (typeof ms !== 'number' || !Number.isFinite(ms) || ms < 0) return '—';
  if (ms >= 1000) return `${(ms / 1000).toFixed(1)}s`;
  return `${Math.round(ms)}ms`;
}

export function formatPercent(rate: number | null | undefined): string {
  if (typeof rate !== 'number' || !Number.isFinite(rate)) return '—';
  return `${Math.round(rate * 100)}%`;
}

/** "قبل 4 د" reads better on an admin card than a raw timestamp, and the exact time stays in the tooltip. */
export function formatAgo(iso: string | null | undefined, now: number = Date.now(), isAr = true): string {
  if (!iso) return '—';
  const at = Date.parse(iso);
  if (!Number.isFinite(at)) return '—';
  const minutes = Math.max(0, Math.round((now - at) / 60_000));
  if (minutes < 1) return isAr ? 'الآن' : 'just now';
  if (minutes < 60) return isAr ? `قبل ${minutes} د` : `${minutes}m ago`;
  const hours = Math.round(minutes / 60);
  if (hours < 24) return isAr ? `قبل ${hours} س` : `${hours}h ago`;
  const days = Math.round(hours / 24);
  return isAr ? `قبل ${days} ي` : `${days}d ago`;
}

/** Cooldown timestamps arrive as epoch ms; anything else is dropped rather than rendered as a wrong countdown. */
export function secondsUntil(until: number | null | undefined, now: number = Date.now()): number {
  if (typeof until !== 'number' || !Number.isFinite(until)) return 0;
  return Math.max(0, Math.round((until - now) / 1000));
}

export function normalizeSnapshot(raw: any): AiModelHealthSnapshot {
  const models: AiModelHealth[] = Array.isArray(raw?.models)
    ? raw.models
      .filter((model: any) => model && typeof model === 'object')
      .map((model: any) => ({
        key: String(model.key || `${model.provider}/${model.model}`),
        provider: String(model.provider || 'unknown'),
        model: String(model.model || 'unknown'),
        label: String(model.label || `${model.provider || 'unknown'} · ${model.model || 'unknown'}`),
        tier: (model.tier === 'free' || model.tier === 'included' ? model.tier : 'paid') as AiModelTier,
        capabilities: Array.isArray(model.capabilities) ? model.capabilities : [],
        configured: model.configured !== false,
        attempts: Number(model.attempts) || 0,
        successes: Number(model.successes) || 0,
        failures: Number(model.failures) || 0,
        successRate: typeof model.successRate === 'number' ? model.successRate : null,
        avgLatencyMs: typeof model.avgLatencyMs === 'number' ? model.avgLatencyMs : null,
        lastSeenAt: typeof model.lastSeenAt === 'string' ? model.lastSeenAt : null,
        lastError: model.lastError && typeof model.lastError === 'object' ? model.lastError : null,
      }))
    : [];
  const failures: AiFailureCause[] = Array.isArray(raw?.failures)
    ? raw.failures
      .filter((cause: any) => cause && typeof cause === 'object')
      .map((cause: any) => ({
        provider: String(cause.provider || 'unknown'),
        model: String(cause.model || 'unknown'),
        category: String(cause.category || 'provider_error'),
        httpStatus: typeof cause.httpStatus === 'number' ? cause.httpStatus : null,
        message: String(cause.message || ''),
        count: Number(cause.count) || 0,
        lastSeenAt: String(cause.lastSeenAt || ''),
      }))
    : [];
  const attempts: AiAttempt[] = Array.isArray(raw?.attempts)
    ? raw.attempts
      .filter((row: any) => row && typeof row === 'object')
      .map((row: any) => ({
        provider: String(row.provider || 'unknown'),
        model: String(row.model || 'unknown'),
        status: row.status === 'error' ? 'error' : 'success',
        latencyMs: typeof row.latencyMs === 'number' ? row.latencyMs : null,
        createdAt: String(row.createdAt || ''),
        errorCategory: typeof row.errorCategory === 'string' ? row.errorCategory : null,
        message: typeof row.message === 'string' ? row.message : null,
      }))
    : [];
  const probes: AiProviderProbe[] = raw?.probes && typeof raw.probes === 'object'
    ? Object.values(raw.probes as Record<string, any>)
      .filter(probe => probe && typeof probe === 'object')
      .map(probe => ({
        provider: String(probe.provider || 'unknown'),
        status: (probe.status === 'up' || probe.status === 'parked' || probe.status === 'unconfigured' ? probe.status : 'unknown') as AiProviderProbe['status'],
        lastCheckedAt: typeof probe.lastCheckedAt === 'string' ? probe.lastCheckedAt : null,
        latencyMs: typeof probe.latencyMs === 'number' ? probe.latencyMs : null,
        error: probe.error && typeof probe.error === 'object'
          ? {
            code: typeof probe.error.code === 'number' ? probe.error.code : null,
            category: String(probe.error.category || 'provider_error'),
            message: String(probe.error.message || ''),
            at: String(probe.error.at || ''),
          }
          : null,
        nextProbeAt: typeof probe.nextProbeAt === 'string' ? probe.nextProbeAt : null,
        consecutiveFailures: Number(probe.consecutiveFailures) || 0,
        successes: Number(probe.successes) || 0,
        failures: Number(probe.failures) || 0,
      }))
      .sort((a, b) => a.provider.localeCompare(b.provider))
    : [];
  const totals = {
    attempts: Number(raw?.totals?.attempts) || 0,
    successes: Number(raw?.totals?.successes) || 0,
    failures: Number(raw?.totals?.failures) || 0,
  };
  return {
    generatedAt: typeof raw?.generatedAt === 'string' ? raw.generatedAt : new Date().toISOString(),
    windowHours: Number(raw?.windowHours) || 24,
    coolingDown: raw?.coolingDown && typeof raw.coolingDown === 'object' ? raw.coolingDown : {},
    models,
    failures,
    attempts,
    probes,
    totals,
  };
}
