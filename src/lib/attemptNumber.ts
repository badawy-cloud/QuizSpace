/**
 * Whether a completion row is the solver's first attempt on a quiz.
 *
 * Only a first attempt may notify the creator. A missing or non-numeric
 * attempt_number must fail closed: `Number(undefined) > 1` is false, so the
 * old inline check treated an absent value as "not a retake" and notified on
 * every attempt whenever the RPC stopped returning the column.
 */
export function isFirstAttemptNumber(value: unknown): boolean {
  if (value === null || value === undefined || value === '') return false;
  const attempt = Number(value);
  return Number.isFinite(attempt) && attempt === 1;
}
