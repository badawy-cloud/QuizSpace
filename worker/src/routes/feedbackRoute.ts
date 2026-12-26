import { json, isAuthenticated, routePath, type RouteContext, type RouteResult } from '../routes';
import { checkRateLimit, readBodyWithinLimit } from '../security/rateLimiter';
import { deliverFeedback, validateFeedback } from '../feedback';
import { checkFeedbackDailyCap } from '../feedbackDailyCap';

const MAX_BODY_BYTES = 8 * 1024;
/** Six messages a minute per member and per address: a person writing feedback never hits it. */
const PER_MINUTE = 6;

/**
 * POST /api/feedback — the member's bug, idea or note.
 *
 * The pack shipped a Next route; this app is a Vite SPA on Cloudflare, so the same contract lives
 * here on the Worker that already holds the Supabase service key and the Resend key.
 */
export async function handleFeedbackRoutes(context: RouteContext): Promise<RouteResult> {
  if (routePath(context.request) !== '/api/feedback') return null;
  if (context.request.method !== 'POST') return json({ error: 'Method not allowed' }, 405, context.headers);
  if (!isAuthenticated(context.userId)) return json({ error: 'Authentication required' }, 401, context.headers);

  const bounded = await readBodyWithinLimit(context.request, MAX_BODY_BYTES);
  if (!bounded.ok) return json({ error: 'Invalid request.' }, 413, context.headers);

  let body: Record<string, unknown> | null = null;
  try {
    body = (await bounded.request.json()) as Record<string, unknown>;
  } catch {
    return json({ error: 'Invalid request.' }, 400, context.headers);
  }

  const ip =
    context.request.headers.get('cf-connecting-ip') ||
    context.request.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ||
    'unknown';
  if (!checkRateLimit(`feedback:ip:${ip}`, PER_MINUTE) || !checkRateLimit(`feedback:user:${context.userId}`, PER_MINUTE)) {
    return json({ error: 'Too many messages. Try again in a minute.' }, 429, context.headers);
  }

  // The per-minute limit above lives in this isolate's memory, so it cannot stop a distributed flood -
  // and every accepted message is a real email. The daily count is read from the archive instead, which
  // every isolate agrees on. It fails open: an unreadable counter must not silence a member.
  const daily = await checkFeedbackDailyCap(context.env, context.userId);
  if (!daily.ok) {
    return json(
      { error: 'وصلت للحد اليومي من الرسائل. الحد بيتجدد بعد منتصف الليل بتوقيت UTC.', code: 'feedback_daily_limit' },
      429,
      context.headers,
    );
  }

  const checked = validateFeedback(body ?? {});
  // === false, not !checked.ok: this project typechecks without strictNullChecks, where a negated
  // boolean discriminant does not narrow the union and `checked.reason` is a type error.
  if (checked.ok === false) {
    // A filled honeypot answers like a success so a bot learns nothing from the reply.
    if (checked.reason === 'spam') return json({ ok: true }, 200, context.headers);
    const message = checked.reason === 'email' ? 'That email address looks wrong.' : 'Write a little more first.';
    return json({ error: message, code: checked.reason }, 400, context.headers);
  }

  const delivered = await deliverFeedback(context.env, context.userId, checked.value);
  if (!delivered.stored && delivered.mailed) {
    // Mail landed, archive did not: the member is told it arrived, and this line is how we find out.
    // (When neither path landed the route answers 502, and the store and mail failures log themselves.)
    console.error('feedback delivered by mail only', {
      user_id: context.userId,
      stored: delivered.stored,
      mailed: delivered.mailed,
    });
  }
  if (!delivered.stored && !delivered.mailed) {
    return json({ error: 'Feedback could not be delivered right now.' }, 502, context.headers);
  }
  return json({ ok: true, stored: delivered.stored, mailed: delivered.mailed }, 200, context.headers);
}
