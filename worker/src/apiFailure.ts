/**
 * A refusal from PostgREST or Supabase Storage explains itself in the response body - the constraint,
 * the column, the permission, the SQLSTATE - and a bare status throws that away. The extraction job
 * create path reported only "409", so a foreign key that refused every insert looked like a duplicate
 * job and the app could only say 409; the same shape of blindness cost three lanes an afternoon on
 * the feedback bug.
 */

const DETAIL_LIMIT = 300;

const tidy = (text: string): string => text.replace(/\s+/g, ' ').trim().slice(0, DETAIL_LIMIT);

export interface ApiFailureDetail {
  status: number;
  /** PostgREST's SQLSTATE, e.g. 23505 for a unique violation or 23503 for a missing foreign key. */
  code: string | null;
  message: string | null;
  body: string;
}

/** Read a failure response once: the SQLSTATE, the message, and the raw body. */
export async function readApiFailureDetail(response: Response): Promise<ApiFailureDetail> {
  let body = '';
  try {
    body = await response.text();
  } catch {
    // A body that cannot be read must not replace the error with a second failure.
  }
  let code: string | null = null;
  let message: string | null = null;
  try {
    const parsed = JSON.parse(body) as Record<string, unknown>;
    if (typeof parsed.code === 'string') code = parsed.code;
    if (typeof parsed.message === 'string') message = parsed.message;
  } catch {
    // Not JSON: the raw body is still the answer.
  }
  return { status: response.status, code, message, body };
}

/** `label: status CODE detail`, with the empty parts left out. */
export function formatApiFailure(label: string, detail: ApiFailureDetail): string {
  const parts = [`${label}: ${detail.status}`];
  if (detail.code) parts.push(detail.code);
  const text = tidy(detail.message || detail.body || '');
  if (text) parts.push(text);
  return parts.join(' ');
}

/** `label: status detail`, for a body that has already been read. */
export function apiFailure(label: string, status: number, body: string | null | undefined): string {
  return formatApiFailure(label, { status, code: null, message: null, body: body || '' });
}

/** The same, reading the body from the response. Call it on a throw path, before anything else reads it. */
export async function apiFailureFrom(label: string, response: Response): Promise<string> {
  return formatApiFailure(label, await readApiFailureDetail(response));
}
