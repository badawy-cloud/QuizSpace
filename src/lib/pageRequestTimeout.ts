/**
 * A ceiling on one scan-page request.
 *
 * A page whose request never settles holds the whole run open: the last run sat
 * at 43% for four minutes with nothing in flight, which is worse for the reader
 * than a run that misses rows. A page that has not answered inside
 * [PAGE_REQUEST_TIMEOUT_MS] is treated as a failed page, which the caller already
 * knows how to handle - it retries that page once, and if it fails again the page
 * is counted as failed and the run ends with a draft or a visible error.
 *
 * The request itself is not cancelled: it has no abort signal to give, and a late
 * answer is harmless because the caller has already moved on. What changes is
 * that the run no longer waits for it.
 */
export const PAGE_REQUEST_TIMEOUT_MS = 90_000;

export class PageRequestTimeoutError extends Error {
  constructor(label: string, ms: number = PAGE_REQUEST_TIMEOUT_MS) {
    super(`${label}: لم تُجب خلال ${Math.round(ms / 1000)} ثانية.`);
    this.name = 'PageRequestTimeoutError';
  }
}

export function withPageTimeout<T>(
  promise: Promise<T>,
  label: string,
  ms: number = PAGE_REQUEST_TIMEOUT_MS,
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new PageRequestTimeoutError(label, ms)), ms);
    promise.then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      (error) => {
        clearTimeout(timer);
        reject(error);
      },
    );
  });
}
