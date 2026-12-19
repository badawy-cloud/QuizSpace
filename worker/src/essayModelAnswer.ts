/**
 * The model answer an essay is graded against, read from the server's own copy.
 *
 * The answer key lives in `private.quiz_answer_keys`, and the public quiz payload has it stripped, so
 * the browser cannot be the source of it. It used to be: the grading request carried `modelAnswer`,
 * which meant a taker could post their own text as the reference answer and be graded against it —
 * and once the key was stripped from the public payload, every honest request carried an empty one
 * and the grader quietly fell back to inventing a reference answer.
 *
 * The lookup is a SECURITY DEFINER function in the public schema so it can be reached with the
 * service role over the same REST surface as everything else, while the private table stays closed
 * to every other role. It matches the question by its text, which is what the caller already sends,
 * so nothing about the client contract has to change for this to take effect.
 */
import type { Env } from './platform';

/** The stored model answer for one essay question, or '' when the sheet has none stored. */
export async function resolveEssayModelAnswer(
  env: Env,
  quizId: string,
  question: string,
): Promise<string> {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!key || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return '';
  try {
    const url = `${env.SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/essay_model_answer`;
    const response = await fetch(url, {
      method: 'POST',
      headers: {
        apikey: key,
        Authorization: `Bearer ${key}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ p_quiz_id: quizId, p_question_text: question }),
    });
    if (!response.ok) {
      console.warn('essay model answer lookup failed', { status: response.status, quizId });
      return '';
    }
    const value = await response.json() as unknown;
    const answer = typeof value === 'string' ? value : '';
    // The function returns the row value directly; an empty result is a quiz with no stored key.
    return answer.trim().slice(0, 4_000);
  } catch (error) {
    console.warn('essay model answer lookup threw', { error, quizId });
    return '';
  }
}
