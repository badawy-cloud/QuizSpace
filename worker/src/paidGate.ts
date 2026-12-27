/**
 * The paid boundary for the assistant, in one place.
 *
 * /api/ai/explain has had a server-side membership check since it was written; /api/ai/chat, the
 * assistant itself, never did, so a Free account could use the paid product by copying its own
 * token out of devtools. This is the single list that decides. Anything that costs a model call on
 * the assistant side goes here; making a quiz, taking a quiz and grading an essay stay free.
 *
 * A path that is not in this set is free by design. When a new paid endpoint is added, it has to be
 * added here too - that is the whole point of keeping the list in one file.
 */
import type { Env } from './platform';
import { getPaidMembershipVerdict } from './auth';
import { logAiRefusal } from './services/aiLogger';
import { json, routePath } from './routes';

export const PAID_AI_PATHS: ReadonlySet<string> = new Set([
  '/api/ai/generate-from-transcription',
  '/api/ai/chat',
  '/api/ai/chat/stream',
  '/api/ai/cosmo-file',
  '/api/ai/cosmo-file-status',
  '/api/ai/cosmo-ocr',
  '/api/ai/search',
  '/api/ai/groq',
  '/api/ai/explain',
  // The whiteboard's model calls. Reading, listing and deleting a lesson the
  // member already made stays open to any signed-in account: a lapsed plan keeps
  // the work, it only stops new work.
  '/api/ai/lesson-generate',
  '/api/ai/lesson-generate/stream',
  '/api/ai/lesson-followup',
  '/api/ai/lesson-plan',
  '/api/ai/lesson-step-repair',
  '/api/ai/lesson-tts',
  '/api/ai/lesson-stt',
]);

/**
 * Creation is paid; the rest of the extraction surface is not.
 *
 * This is the one place where adding a path to PAID_AI_PATHS would be the wrong fix. That path also
 * serves GET list/read and the control POSTs (pause, resume, cancel, retry-failed), so gating it by
 * path would lock a lapsed member out of the job they already have and out of cancelling it - the
 * same rule the whiteboard comment above protects: a lapsed plan keeps the work, it only stops new
 * work. Only a POST that creates a new job spends model work, so only that is gated here.
 *
 * Ordering matters and is not an accident: this runs in index.ts before the routes are dispatched, so
 * a refused create is refused before the daily cap is counted and before any job row or model call
 * exists. A refused create costs nothing.
 */
const PAID_AI_CREATE_PATHS: ReadonlySet<string> = new Set([
  '/api/ai/extraction-jobs',
]);

/** A path is paid if it is on the list, or if it is a create on a path that only pays for creates. */
function isPaidRequest(request: Request, path: string): boolean {
  if (PAID_AI_PATHS.has(path)) return true;
  return request.method === 'POST' && PAID_AI_CREATE_PATHS.has(path);
}

/** Not a member: say what the feature costs, not that something went wrong. */
export const PLAN_REQUIRED_TEXT =
  'مساعد كوزمو والمميزات المدفوعة متاحة لأصحاب الباقات فقط. جدّد باقتك أو اشترك من صفحة الاشتراك، وكل حاجة مجانية في الموقع هتفضل شغالة زي ما هي.';

/** A member whose plan we could not read: tell them to try again, never to pay again. */
export const PLAN_UNVERIFIED_TEXT =
  'تعذر التحقق من باقتك دلوقتي بسبب مشكلة مؤقتة عندنا. حالتك لم تتغير ومحتاج تحاول تاني بعد دقيقة. لو استمرت المشكلة كلم الدعم.';

/**
 * Returns a refusal Response when the caller may not use a paid endpoint, or null when they may.
 * The two refusals are deliberately different: plan_required means "not a member", plan_unverified
 * means "we could not tell", and only the first one is the user's to act on.
 */
export async function requirePaidAssistant(
  request: Request,
  env: Env,
  headers: HeadersInit,
  userId: string,
): Promise<Response | null> {
  const path = routePath(request);
  if (!isPaidRequest(request, path)) return null;
  const verdict = await getPaidMembershipVerdict(request, env, userId);
  if (verdict === 'paid') return null;
  const unverified = verdict === 'unverified';
  const code = unverified ? 'plan_unverified' : 'plan_required';
  await logAiRefusal(env, { kind: code, path, userId });
  return json(
    { error: unverified ? PLAN_UNVERIFIED_TEXT : PLAN_REQUIRED_TEXT, code },
    unverified ? 503 : 403,
    headers,
  );
}
