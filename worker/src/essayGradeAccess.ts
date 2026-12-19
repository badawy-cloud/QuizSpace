/**
 * Who may spend a model call on essay grading.
 *
 * The taker's own browser calls /api/ai/grade-essay while the quiz is still open, before any attempt
 * row exists, so a check for "has a completion on this quiz" would refuse the very flow the endpoint
 * exists for. What is checked instead is that the caller can read the quiz at all, through their own
 * session and the quizzes RLS policy. That is a speed bump: anyone signed in can read a public quiz.
 * The daily cap in aiDailyCaps.ts is what actually bounds the bill, and every successful grade is
 * logged so the cap has something to count.
 */
import type { Env } from './platform';

/**
 * True when the caller's own session can read this quiz. Uses the caller's Authorization header, so
 * the quizzes RLS policy decides, and a private or classroom-only quiz stays closed to an outsider.
 * Fails closed: an unreadable quiz is a refusal, not a pass.
 */
export async function canReadQuizForEssayGrade(
  env: Env,
  authHeader: string,
  quizId: string,
): Promise<boolean> {
  if (!env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return false;
  try {
    const url = `${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/quizzes?select=id&id=eq.${encodeURIComponent(quizId)}&limit=1`;
    const response = await fetch(url, {
      headers: { apikey: env.SUPABASE_ANON_KEY, Authorization: authHeader },
    });
    if (!response.ok) return false;
    const rows = await response.json() as unknown;
    return Array.isArray(rows) && rows.length > 0;
  } catch (error) {
    console.error('essay grade access check failed', { error });
    return false;
  }
}
