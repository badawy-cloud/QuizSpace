/**
 * Save the quiz a handed-off Cosmo job produced, on the server.
 *
 * A job that finishes holds its questions on the job row and nothing else: the browser has always been
 * the thing that turned them into a quiz. That is the gap the handoff exists to close - a member who
 * closed the tab got a job with a quiz inside it and no quiz.
 *
 * Three rules, and they are the whole design:
 *   - It only touches a job this feature created. The guard is the idempotency key prefix
 *     `cosmo-quiz:`, which is NOT NULL with a length constraint and is the same fact the handoff's
 *     idempotency rests on. A job from any other path is left exactly as it is.
 *   - It is idempotent on the job. The quiz id is derived from the job id, so a second run - a retry, a
 *     re-claim after a lease expiry, the vision path finishing twice - collides on the primary key and
 *     is reported as already done instead of making a second quiz.
 *   - It never loses the work. Every failure is logged and returned, the job keeps its questions, and
 *     the browser can still save them the old way. A failed handoff must look like today, never like a
 *     lost quiz.
 *
 * The row it writes is the row the browser writes: same fields, same defaults, same owner, the same
 * badge snapshot, and the same follow-ups (the reward trigger fires on the insert itself, the follower
 * notifications go through the same RPC the client calls, and classification is the same
 * best-effort call with the same cap - the sweep remains the guarantee).
 */
import { checkAiDailyCap } from './aiDailyCaps';
import type { Env } from './platform';
import { classifyQuizById, loadQuizForClassification } from './quizClassification';
import type { ExtractionJobRow } from './types';

export const COSMO_QUIZ_JOB_PREFIX = 'cosmo-quiz:';

export type CosmoQuizPersistResult = 'inserted' | 'exists' | 'skipped' | 'failed';

function baseUrl(env: Env): string {
  return env.SUPABASE_URL.replace(/\/$/, '');
}

function serviceHeaders(env: Env, extra: Record<string, string> = {}): Record<string, string> | null {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return null;
  return { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', ...extra };
}

/** Whether this job is one the handoff created. The prefix is the guard, not a hint. */
export function isCosmoQuizJob(job: Pick<ExtractionJobRow, 'idempotency_key'>): boolean {
  return String(job?.idempotency_key || '').startsWith(COSMO_QUIZ_JOB_PREFIX);
}

/** The quiz id a job owns: derived, so a second run cannot make a second quiz. */
export function cosmoQuizIdForJob(jobId: string): string {
  return `quiz-${jobId}`;
}

/** The creator's own row, for the badge snapshot the browser copies onto every quiz it saves. */
async function readCreator(env: Env, userId: string): Promise<{
  name: string;
  badgeTier: string;
  badgeColor: string;
  nameColor: string;
}> {
  const headers = serviceHeaders(env);
  const fallback = { name: 'Cosmo AI user', badgeTier: 'none', badgeColor: 'blue', nameColor: 'default' };
  if (!headers) return fallback;
  try {
    const response = await fetch(
      `${baseUrl(env)}/rest/v1/users?uid=eq.${encodeURIComponent(userId)}&select=name,badge_tier,badge_color,name_color,is_premium&limit=1`,
      { headers },
    );
    if (!response.ok) return fallback;
    const rows = await response.json() as Array<Record<string, unknown>>;
    const row = rows[0];
    if (!row) return fallback;
    const premium = row.is_premium === true;
    return {
      name: String(row.name || '').trim() || fallback.name,
      badgeTier: premium ? String(row.badge_tier || 'none') : 'none',
      badgeColor: premium ? String(row.badge_color || 'blue') : 'blue',
      nameColor: premium ? String(row.name_color || 'default') : 'default',
    };
  } catch {
    return fallback;
  }
}

async function notifyFollowers(env: Env, quizId: string, title: string): Promise<void> {
  const headers = serviceHeaders(env);
  if (!headers) return;
  try {
    const response = await fetch(`${baseUrl(env)}/rest/v1/rpc/notify_followers_about_quiz`, {
      method: 'POST',
      headers,
      body: JSON.stringify({ p_quiz_id: quizId, p_quiz_title: title }),
    });
    if (!response.ok) {
      console.warn('Cosmo quiz handoff: follower notifications were refused', { status: response.status });
    }
  } catch (error) {
    console.warn('Cosmo quiz handoff: follower notifications failed', error);
  }
}

async function classify(env: Env, quizId: string, userId: string): Promise<void> {
  try {
    const row = await loadQuizForClassification(env, quizId, userId);
    if (!row || row.category_source) return;
    const quota = await checkAiDailyCap(env, userId, 'quiz_classify');
    if (!quota.ok) return; // the sweep files it later, exactly as it does for a browser save
    await classifyQuizById(env, row);
  } catch (error) {
    console.warn('Cosmo quiz handoff: classification failed', error);
  }
}

/**
 * Turn a finished handoff job into a real quiz. Safe to call on every completion path and more than
 * once per job; anything that is not a handoff job returns 'skipped' without a single request.
 */
export async function persistCosmoQuizForJob(
  env: Env,
  job: ExtractionJobRow,
): Promise<CosmoQuizPersistResult> {
  if (!isCosmoQuizJob(job)) return 'skipped';
  const questions = Array.isArray(job.questions_json) ? job.questions_json : [];
  if (!questions.length) return 'skipped';
  const headers = serviceHeaders(env);
  if (!headers) return 'failed';

  const quizId = cosmoQuizIdForJob(job.id);
  const title = String(job.quiz_title || '').trim() || 'اختبار من كوزمو';
  const description = String(job.quiz_description || '').trim();
  const creator = await readCreator(env, job.user_id);

  let created: Response;
  try {
    created = await fetch(`${baseUrl(env)}/rest/v1/quizzes`, {
      method: 'POST',
      headers: { ...headers, Prefer: 'return=representation' },
      body: JSON.stringify({
        id: quizId,
        title,
        description,
        questions,
        creator_id: job.user_id,
        creator_name: creator.name,
        creator_badge_tier: creator.badgeTier,
        creator_badge_color: creator.badgeColor,
        creator_name_color: creator.nameColor,
        time_limit: 0,
        category: 'Cosmo AI',
        tags: [],
        classroom_id: null,
        distribution_routing: 'public',
        essay_grading_mode: 'manual',
      }),
    });
  } catch (error) {
    // The job keeps its questions; the browser can still save them the old way.
    console.warn('Cosmo quiz handoff: quiz insert threw', { jobId: job.id, error });
    return 'failed';
  }

  if (!created.ok) {
    const detail = await created.text().catch(() => '');
    // 23505 on the primary key: this job's quiz is already there. That is success, not a failure.
    if (created.status === 409 || /23505/.test(detail)) return 'exists';
    console.warn('Cosmo quiz handoff: quiz insert was refused', {
      jobId: job.id,
      status: created.status,
      detail: detail.slice(0, 300),
    });
    return 'failed';
  }

  // The follow-ups the browser runs after its own insert, in the same order and with the same
  // best-effort treatment: neither can fail the quiz that already exists.
  await notifyFollowers(env, quizId, title);
  await classify(env, quizId, job.user_id);
  return 'inserted';
}
