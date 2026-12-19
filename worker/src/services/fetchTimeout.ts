/**
 * fetch with a hard deadline. Several worker calls (performance logging, quota
 * counts, web search, STT polling) are awaited on the request path: without a
 * deadline one hung upstream hangs the student's answer with it, and the
 * fail-open / error handling around those calls never gets to run.
 */
export async function fetchWithTimeout(
  input: string,
  init: RequestInit,
  timeoutMs: number,
): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  // The timer stays armed after the headers arrive so a body that stalls
  // mid-read is bounded too; unref (where it exists) keeps it from holding
  // the isolate open once the caller is done with the response.
  (timer as { unref?: () => void }).unref?.();
  return fetch(input, { ...init, signal: controller.signal });
}
