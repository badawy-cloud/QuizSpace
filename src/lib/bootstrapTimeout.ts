// A deadline for every request the app waits on before it can paint.
//
// A request that never answers is indistinguishable from a slow one, and the app used to wait for it
// forever: the session check held every page on "جارٍ التحقق من جلسة الدخول...", and a stats read that
// never settled held the shell on its skeleton, with no error, no retry and no way out but a reload
// that repeated the same dead wait. A wait with a deadline can at least end, and an ended wait can be
// shown to the person and tried again.

// Measured on the live site: a healthy cold boot takes 10-20 s, and one automated read saw no content
// until after 30 s. The deadline has to be longer than the slowest healthy boot, or the error screen
// becomes a new bug on exactly the phones that need patience: 60 s leaves a full margin over the
// worst measurement while still ending a wait that is genuinely dead.
export const BOOTSTRAP_TIMEOUT_MS = 60_000;

export function isBootstrapTimeout(error: unknown): boolean {
  const message = typeof error === 'string' ? error : (error as { message?: string } | null)?.message || '';
  return message.startsWith('BOOTSTRAP_TIMEOUT');
}

/**
 * Resolves with the work, or rejects once the deadline passes. The work itself keeps running; this
 * only stops the app from waiting on it.
 */
export function withBootstrapTimeout<T>(
  work: PromiseLike<T>,
  ms: number = BOOTSTRAP_TIMEOUT_MS,
  label = 'request',
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`BOOTSTRAP_TIMEOUT:${label}`)), ms);
    Promise.resolve(work).then(
      (value) => { clearTimeout(timer); resolve(value); },
      (error) => { clearTimeout(timer); reject(error); },
    );
  });
}
