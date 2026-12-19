/**
 * When a failed query is tried again, and when it is not tried at all.
 *
 * The query library's default is three retries. On a polling query that is four attempts a minute
 * for the same answer, and when the database is the thing that is struggling it is the opposite of
 * what the page should do: a statement timeout (57014) has already spent its time and its disk
 * before it gives up, a refused statement (42501) is refused again identically, a missing relation
 * (42P01) does not appear between attempts, and a full connection pool (53300) is made worse by
 * asking more often. Those answers are final, so they are not retried.
 *
 * Anything else - a dropped connection, a 5xx from the gateway, a fetch that never settled - gets
 * one retry after a short wait: enough to ride out a blip, not enough to become a ladder.
 */
const FINAL_ANSWERS = new Set([
  '57014', // statement timeout: the work was done and thrown away
  '42501', // insufficient privilege, including an RLS refusal
  '42P01', // undefined table
  '53300', // too many connections
  '53400', // configuration limit reached
]);

/** How many retries a query gets after its first failure. */
export const QUERY_RETRY_LIMIT = 1;

function errorCode(error: unknown): string {
  const code = (error as { code?: unknown } | null)?.code;
  return typeof code === 'string' ? code : '';
}

/** Whether one more attempt is worth making. */
export function shouldRetryQuery(failureCount: number, error: unknown): boolean {
  if (FINAL_ANSWERS.has(errorCode(error))) return false;
  return failureCount < QUERY_RETRY_LIMIT;
}

/** The wait before the next attempt: 1 s, then 2 s, capped at 8 s. */
export function queryRetryDelayMs(failureCount: number): number {
  return Math.min(1_000 * 2 ** Math.max(0, failureCount), 8_000);
}
