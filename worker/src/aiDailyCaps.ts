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
 * When the counter cannot be read the request is allowed and the failure is logged loudly, the same
 * trade the Cosmo cap makes: an unreachable counter must not take the product down for everyone.
 * The expensive routes (extraction job creation, generate-from-transcription, image generation)
 * pass failClosed instead: there the cost of one uncounted request is a whole document or image
 * job, so an unreadable counter refuses with a retryable 503 rather than spending blind.
 */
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
  generation: ['generation', 'extraction_text', 'extraction_text_streaming', 'extraction_streaming'],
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

export const AI_CAP_MESSAGES: Record<AiCapKind, string> = {
  generation:
    `وصلت للحد اليومي لإنشاء الاختبارات واستخراج الأسئلة بالذكاء الاصطناعي (${AI_DAILY_CAPS.generation} طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.`,
  explain:
    'وصلت للحد اليومي لشرح الأسئلة بالذكاء الاصطناعي (150 طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  essay_grade:
    'وصلت للحد اليومي لتصحيح الأسئلة المقالية بالذكاء الاصطناعي (60 طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  answer_review:
    'وصلت للحد اليومي لمراجعة إجابات الاختبارات بالذكاء الاصطناعي (200 طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  image_generate:
    'وصلت للحد اليومي لإنشاء الصور بالذكاء الاصطناعي (20 صورة في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  quiz_title:
    'وصلت للحد اليومي لاقتراح عناوين الاختبارات بالذكاء الاصطناعي (100 طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  quiz_classify:
    'وصلت للحد اليومي لتصنيف الاختبارات بالذكاء الاصطناعي (100 طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  web_search:
    'وصلت للحد اليومي للبحث على الويب (100 بحث في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
  whiteboard:
    'وصلت للحد اليومي لأدوات السبورة البيضاء بالذكاء الاصطناعي (60 طلب في اليوم). الحد بيتجدد بعد منتصف الليل بتوقيت UTC.',
};

/** Shown when a fail-closed cap cannot read its counter: a retry, never a charge or a ban. */
export const AI_CAP_UNAVAILABLE_MESSAGE =
  'تعذر التحقق من حد الاستخدام اليومي دلوقتي بسبب مشكلة مؤقتة عندنا. حاول تاني بعد دقيقة.';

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
 * Refuses a request that would go over its daily cap. Fails open, loudly, when it cannot count,
 * unless the caller passes failClosed for an expensive route (see the header).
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
  const used = await countToday(env, userId, kind);
  if (used === null) {
    if (options.failClosed) {
      console.error('ai daily cap unavailable, refusing the expensive request (fail-closed)', { user_id: userId, kind });
      return { ok: false, used: null, status: 503, code: `${kind}_cap_unavailable`, message: AI_CAP_UNAVAILABLE_MESSAGE };
    }
    console.error('ai daily cap unavailable, allowing the request (fail-open)', { user_id: userId, kind });
    return { ok: true, used: null };
  }
  if (used >= AI_DAILY_CAPS[kind]) {
    return { ok: false, status: 429, code: `${kind}_daily_limit`, message: AI_CAP_MESSAGES[kind] };
  }
  return { ok: true, used };
}
