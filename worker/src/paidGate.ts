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
import { FILE_USE_MAX_SUBSTEPS, reserveFileUse, validFileUseKey } from './fileUseGate';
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
 * File work is not paid-only: the site promises a Free member 3 file uses a
 * day, extraction included. Creating an extraction job therefore does not
 * belong on this list at all — the file-use ledger (fileUseGate) reserves one
 * use per run in the route, for every plan, and the rest of the extraction
 * surface (list/read, pause, resume, cancel) stays open so a member keeps
 * and can cancel the work they already have.
 *
 * Two paths on the paid list are also sub-steps of one file run: the scanned
 * pipeline reads pages through /api/ai/cosmo-ocr and composes through
 * /api/ai/generate-from-transcription. A caller presenting the run's file-use
 * key (X-QS-File-Use-Key) claims a bounded sub-step on that reservation
 * instead of a plan, so a Free member's 3 uses actually finish; a caller
 * with no key is still judged by plan alone, so these routes never become
 * the uncapped way around the file-use limit.
 */
const FILE_USE_SUBSTEP_PATHS: ReadonlySet<string> = new Set([
  '/api/ai/cosmo-ocr',
  '/api/ai/generate-from-transcription',
]);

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
  if (!PAID_AI_PATHS.has(path)) return null;
  const verdict = await getPaidMembershipVerdict(request, env, userId);
  if (verdict === 'paid') return null;
  if (FILE_USE_SUBSTEP_PATHS.has(path)) {
    const useKey = validFileUseKey(request.headers.get('X-QS-File-Use-Key'));
    if (useKey) {
      const claim = await reserveFileUse(env, userId, useKey, path === '/api/ai/cosmo-ocr' ? 'cosmo_ocr' : 'transcription', {
        maxSubsteps: FILE_USE_MAX_SUBSTEPS,
      });
      if (claim.ok) return null;
      await logAiRefusal(env, { kind: claim.code || 'file_use_daily_limit', path, userId });
      return json({ error: claim.message, code: claim.code }, claim.status ?? 429, headers);
    }
  }
  const unverified = verdict === 'unverified';
  const code = unverified ? 'plan_unverified' : 'plan_required';
  await logAiRefusal(env, { kind: code, path, userId });
  return json(
    { error: unverified ? PLAN_UNVERIFIED_TEXT : PLAN_REQUIRED_TEXT, code },
    unverified ? 503 : 403,
    headers,
  );
}
