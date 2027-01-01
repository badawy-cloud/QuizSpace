/**
 * Daily per-user caps for the model-calling AI endpoints.
 *
 * The counts are read from ai_performance_logs, which the AI routes already write on success, so this
 * adds no table and no schema. A cap here is about the bill, not about behaviour: one signed-in
 * account must not be able to loop a 500-question generation or a document extraction all day.
 *
 * Extraction jobs are the one exception to counting log rows: a job only writes its
 * ai_performance_logs row when it finishes, so counting rows alone would let an account create a
 * burst of jobs before any of them completed and be counted. The generation cap therefore counts
 * today's extraction_jobs rows (created today, whatever their status) instead of the extraction_job
 * log operation, which also keeps a finished job from being counted twice.
 *
 * When the counter cannot be read the request is refused with a retryable Arabic 503 and nothing
 * is deducted (manager decision, 2027-01-01): an unreadable counter must never become an unlimited
 * allowance, on any route. The failClosed option is kept for call-site compatibility; every kind
 * fails closed now, whether the caller passes it or not.
 */
import { isEffectivePaidMembership } from './auth';
import type { Env } from './platform';

export type AiCapKind =
  | 'generation'
  | 'explain'
  | 'essay_grade'
  | 'answer_review'
  | 'image_generate'
  | 'quiz_title'
  | 'quiz_classify'
  | 'web_search'
  | 'whiteboard';

/** Operations in ai_performance_logs that count toward each cap. */
const OPERATIONS_BY_KIND: Record<AiCapKind, string[]> = {
  // extraction_job is deliberately absent: those jobs are counted from extraction_jobs itself (see
  // the header), and the streaming extraction operations are here because the stream route logs
  // under its own names while spending the same generation allowance.
  generation: ['generation', 'generate_questions', 'extraction_text', 'extraction_text_streaming', 'extraction_streaming'],
  explain: ['explain'],
  essay_grade: ['essay_grade'],
  answer_review: ['answer_review'],
  image_generate: ['image_generate'],
  quiz_title: ['quiz_title'],
  quiz_classify: ['quiz_classify'],
  web_search: ['web_search'],
  // The whiteboard's seven model routes. They were gated by plan only, so a Gold or Diamond
  // account could loop them all day with no daily ceiling.
  whiteboard: [
    'lesson-generate',
    'lesson-plan',
    'lesson-generate-stream',
    'lesson-followup',
    'lesson-step-repair',
    'lesson-tts',
    'lesson-stt',
  ],
};

export const AI_DAILY_CAPS: Record<AiCapKind, number> = {
  generation: 100,
  explain: 150,
  essay_grade: 60,
  // Answer review runs in batches of at most 8 answers, so one large extracted quiz is a dozen
  // calls; 200 leaves room for several big quizzes a day while closing the currentPage quota
  // bypass (the route used to skip the Cosmo cap entirely for these requests).
  answer_review: 200,
  // The image model is free for everyone by design (providerImages.ts); the cap is only a
  // backstop against one account looping submissions against the shared provider keys.
  image_generate: 20,
  quiz_title: 100,
  quiz_classify: 100,
  web_search: 100,
  // One whiteboard lesson is many calls (plan, steps, repairs, speech), so the ceiling is per
  // lesson-ish rather than per call: generous for a real teacher, impossible to loop.
  whiteboard: 60,
};

/**
 * Per-plan ceilings.
 *
 * A cap is about the bill, and the bill follows the plan: a Diamond member running whole papers every
 * day spends far more than a Free member checking one quiz, and one flat number either starves the
 * first or overpays for the second. So the kinds that spend a member's own work scale with the plan,
 * and the three that do not are named below with the reason.
 *
 * The plan is read from the member's own users row with the worker's service-role key. Nothing the
 * client sends can raise a ceiling.
 */
export type AiPlanTier = 'free' | 'silver' | 'gold' | 'diamond';

/**
 * Only these kinds scale. Anything absent keeps AI_DAILY_CAPS[kind] on every plan:
 * - image_generate is free for everyone by design (providerImages.ts). Its cap is a backstop against
 *   one account looping the shared provider keys, and a plan must not buy more of a free resource.
 * - quiz_title and quiz_classify are calls the app makes on the member's behalf, not work they chose
 *   to spend; a plan tier on them would gate housekeeping rather than their own work.
 *
 * Gold is anchored at each kind's previous flat number, so no paying member's ceiling drops.
 */
const PLAN_SCALED_CAPS: Partial<Record<AiCapKind, Record<AiPlanTier, number>>> = {
  // His numbers: 10 / 50 / 600 / 1200 a day for generation (raised on 27 Dec 2026 from 10 / 50 / 150 /
  // 300 so that the Gold page's «توليد غير محدود» is true in practice: 600 is about 23 full 25-page
  // scans, which no member reaches). Explain still carries the old numbers - it was not part of that ask.
  generation: { free: 10, silver: 50, gold: 600, diamond: 1200 },
  explain: { free: 10, silver: 50, gold: 150, diamond: 300 },
  essay_grade: { free: 4, silver: 20, gold: 60, diamond: 120 },
  answer_review: { free: 10, silver: 65, gold: 200, diamond: 400 },
  whiteboard: { free: 4, silver: 20, gold: 60, diamond: 120 },
  web_search: { free: 7, silver: 35, gold: 100, diamond: 200 },
  // Cosmo image generation (owner 2026-12-28): separate counter by plan.
  image_generate: { free: 5, silver: 10, gold: 20, diamond: 40 },
};

/**
 * The ceiling when the plan cannot be read: never Free's number, and never below what the kind
 * allowed before plans existed. A lookup failure must not demote a paying member.
 * Images are the one exception (manager decision, 2027-01-01): image generation spends a shared
 * external provider quota, so an unreadable plan is judged at the Free image ceiling (5), never
 * at this floor — a plan-read failure must not hand a Free account 100 images.
 */
const UNREADABLE_PLAN_FLOOR = 100;

/** The ceiling for one kind and one plan; a null tier means the plan could not be read. */
export function dailyCapFor(kind: AiCapKind, tier: AiPlanTier | null): number {
  const scaled = PLAN_SCALED_CAPS[kind];
  if (!scaled) return AI_DAILY_CAPS[kind];
  if (!tier) {
    if (kind === 'image_generate') return scaled.free;
    return Math.max(UNREADABLE_PLAN_FLOOR, AI_DAILY_CAPS[kind]);
  }
  return scaled[tier];
}

/**
 * The plan a profile row names. Free is not a stored value: it is the absence of an effective paid
 * membership, which is what isEffectivePaidMembership already decides. A live trial is capped like
 * Gold, the same precedent the reasoning budget uses (auth.ts).
 */
export function planTierFromProfile(profile: Record<string, unknown> | null, now = Date.now()): AiPlanTier {
  if (!isEffectivePaidMembership(profile, now)) return 'free';
  const planId = String(profile?.plan_id || '').trim().toLowerCase();
  const planName = String(profile?.plan_name || '').trim().toLowerCase();
  if (planId === 'diamond' || /diamond|الماسي|الماسية/.test(planName)) return 'diamond';
  if (planId === 'gold' || /gold|الذهبي|الذهبية/.test(planName)) return 'gold';
  if (planId === 'silver' || /silver|الفضي|الفضية/.test(planName)) return 'silver';
  if (planId.startsWith('trial') || /تجريب|trial/.test(planName)) return 'gold';
  // An effective paid membership whose plan name we do not recognise is still
  // paid: judge it at the lowest paid tier, never at Free's ceiling. The old
  // 'free' fallback demoted exactly the members a cap must not demote.
  return 'silver';
}

/**
 * Resolved once per user per worker instance, because this check already runs count queries on the
 * hot path and his Supabase is a small instance. One extra row read per user per two minutes rather
 * than one per AI call; a plan change is invisible for at most that window, which does not matter.
 * Only a successful read is cached, so a failed one is retried on the next call.
 */
const PLAN_CACHE_TTL_MS = 120_000;
const planCache = new Map<string, { tier: AiPlanTier; at: number }>();
const planInFlight = new Map<string, Promise<AiPlanTier | null>>();

/** Tests only: the cache is per instance and would otherwise carry a plan between cases. */
export function resetPlanCacheForTests(): void {
  planCache.clear();
  planInFlight.clear();
}

async function fetchPlanTier(env: Env, userId: string): Promise<AiPlanTier | null> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  const url = `${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/users?uid=eq.${encodeURIComponent(userId)}&select=is_premium,is_lifetime,is_founder,renewal_date,plan_id,plan_name&limit=1`;
  try {
    const response = await fetch(url, { headers: { apikey: key, Authorization: `Bearer ${key}` } });
    if (!response.ok) return null;
    const rows = await response.json() as Array<Record<string, unknown>>;
    return planTierFromProfile(rows[0] ?? null);
  } catch (error) {
    console.error('ai daily cap plan read threw', { error });
    return null;
  }
}

/** The member's package, read server-side from their own row; null when unreadable. */
export async function readMemberPlanTier(env: Env, userId: string): Promise<AiPlanTier | null> {
  const cached = planCache.get(userId);
  if (cached && Date.now() - cached.at < PLAN_CACHE_TTL_MS) return cached.tier;
  const pending = planInFlight.get(userId);
  if (pending) return pending;
  const read = fetchPlanTier(env, userId)
    .then(tier => {
      if (tier) planCache.set(userId, { tier, at: Date.now() });
      return tier;
    })
    .finally(() => planInFlight.delete(userId));
  planInFlight.set(userId, read);
  return read;
}

/** The unit each cap counts in, so the number and the sentence always speak of the same thing. */
const CAP_UNITS: Record<AiCapKind, string> = {
  generation: 'طلب',
  explain: 'طلب',
  essay_grade: 'طلب',
  answer_review: 'طلب',
  image_generate: 'صورة',
  quiz_title: 'طلب',
  quiz_classify: 'طلب',
  web_search: 'بحث',
  whiteboard: 'طلب',
};

/** The opening sentence per kind. The numbers in the message are computed, never typed in here. */
const CAP_LEADS: Record<AiCapKind, string> = {
  generation: 'وصلت للحد اليومي لإنشاء الاختبارات واستخراج الأسئلة بالذكاء الاصطناعي.',
  explain: 'وصلت للحد اليومي لشرح الأسئلة بالذكاء الاصطناعي.',
  essay_grade: 'وصلت للحد اليومي لتصحيح الأسئلة المقالية بالذكاء الاصطناعي.',
  answer_review: 'وصلت للحد اليومي لمراجعة إجابات الاختبارات بالذكاء الاصطناعي.',
  image_generate: 'وصلت للحد اليومي لإنشاء الصور بالذكاء الاصطناعي.',
  quiz_title: 'وصلت للحد اليومي لاقتراح عناوين الاختبارات بالذكاء الاصطناعي.',
  quiz_classify: 'وصلت للحد اليومي لتصنيف الاختبارات بالذكاء الاصطناعي.',
  web_search: 'وصلت للحد اليومي للبحث على الويب.',
  whiteboard: 'وصلت للحد اليومي لأدوات السبورة البيضاء بالذكاء الاصطناعي.',
};

const CAP_RENEWAL = 'الحد بيتجدد بعد منتصف الليل بتوقيت UTC.';

/**
 * The refusal a member sees: their own ceiling, in the unit the cap counts, and how much of it is
 * left today.
 */
export function buildCapMessage(kind: AiCapKind, cap: number, used: number): string {
  const remaining = Math.max(0, cap - used);
  return `${CAP_LEADS[kind]} (${cap} ${CAP_UNITS[kind]} في اليوم). استخدمت ${used} وفاضلك ${remaining} النهاردة. ${CAP_RENEWAL}`;
}

/** Shown when a fail-closed cap cannot read its counter: a retry, never a charge or a ban. */
export const AI_CAP_UNAVAILABLE_MESSAGE =
  'تعذر التحقق من حد الاستخدام اليومي دلوقتي بسبب مشكلة مؤقتة عندنا، فمش هننفذ الطلب ومفيش حاجة اتخصمت منك. حاول تاني بعد دقيقة.';

/**
 * One shape with optional fields rather than a discriminated union: this file is typechecked by more
 * than one config, and a union only narrows under strictNullChecks. Reading `cap.message` has to be
 * legal wherever it is compiled.
 */
export interface AiCapVerdict {
  ok: boolean;
  /** How many the account had used today, when the counter could be read. */
  used?: number | null;
  /** Present only when ok is false. */
  status?: number;
  code?: string;
  message?: string;
  /** The ceiling this request was judged against, and the plan it came from (null: unreadable). */
  cap?: number;
  plan?: AiPlanTier | null;
}

function startOfUtcDay(now = new Date()): string {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate())).toISOString();
}

/** One exact-count read against a PostgREST table, or null when it cannot be read. */
async function countRows(env: Env, table: string, filters: string): Promise<number | null> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  const url = `${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/${table}?select=id&${filters}`;
  try {
    const response = await fetch(url, {
      headers: { apikey: key, Authorization: `Bearer ${key}`, Prefer: 'count=exact', Range: '0-0' },
    });
    if (!response.ok) return null;
    const total = Number((response.headers.get('content-range') || '').split('/')[1]);
    return Number.isFinite(total) ? total : null;
  } catch (error) {
    console.error('ai daily cap count threw', { table, error });
    return null;
  }
}

async function countToday(env: Env, userId: string, kind: AiCapKind): Promise<number | null> {
  const operations = OPERATIONS_BY_KIND[kind];
  const filter = operations.length === 1 ? `eq.${operations[0]}` : `in.(${operations.join(',')})`;
  const since = encodeURIComponent(startOfUtcDay());
  const logged = countRows(
    env,
    'ai_performance_logs',
    `user_id=eq.${encodeURIComponent(userId)}&operation=${encodeURIComponent(filter)}&created_at=gte.${since}&status=neq.error`,
  );
  if (kind !== 'generation') return logged;
  // Jobs count from the moment they are created, not from when they finish (see the header).
  // A job that ended in error is refunded: the owner's rule is that an AI failure costs the person
  // nothing. In-flight jobs still count, so a burst of simultaneous jobs is still bounded.
  const [loggedCount, jobCount] = await Promise.all([
    logged,
    countRows(env, 'extraction_jobs', `user_id=eq.${encodeURIComponent(userId)}&created_at=gte.${since}&status=neq.error&or=(origin.is.null,origin.neq.create_flow)`),
  ]);
  if (loggedCount === null || jobCount === null) return null;
  return loggedCount + jobCount;
}

/**
 * Refuses a request that would go over its daily cap. Fails closed, loudly, when it cannot count:
 * a retryable Arabic 503, no provider call, and no deduction (see the header).
 */
/**
 * Accounts listed in AI_CAP_BYPASS_USER_IDS skip the cap entirely. It is configuration, not a rule
 * about a person: the ids live in the Worker's environment, so no account id is in the source and a
 * real user's ceiling is exactly what it was. A test account that spends hundreds of model calls a
 * day would otherwise hit a limit meant for one member's bill.
 */
function isCapBypassed(env: Env, userId: string): boolean {
  const list = String(env.AI_CAP_BYPASS_USER_IDS || '')
    .split(',')
    .map(entry => entry.trim())
    .filter(Boolean);
  return list.includes(userId);
}

export async function checkAiDailyCap(
  env: Env,
  userId: string,
  kind: AiCapKind,
  options: { failClosed?: boolean } = {},
): Promise<AiCapVerdict> {
  if (isCapBypassed(env, userId)) return { ok: true, used: null };
  // The plan is only read for the kinds that scale with it; a flat kind ignores it entirely.
  const scalesWithPlan = Boolean(PLAN_SCALED_CAPS[kind]);
  const [used, tier] = await Promise.all([
    countToday(env, userId, kind),
    scalesWithPlan ? readMemberPlanTier(env, userId) : Promise.resolve(null),
  ]);
  const cap = dailyCapFor(kind, tier);
  if (used === null) {
    void options;
    console.error('ai daily cap unavailable, refusing the request (fail-closed)', { user_id: userId, kind });
    return { ok: false, used: null, status: 503, code: `${kind}_cap_unavailable`, message: AI_CAP_UNAVAILABLE_MESSAGE, cap, plan: tier };
  }
  if (used >= cap) {
    return { ok: false, status: 429, code: `${kind}_daily_limit`, message: buildCapMessage(kind, cap, used), cap, plan: tier };
  }
  return { ok: true, used, cap, plan: tier };
}
