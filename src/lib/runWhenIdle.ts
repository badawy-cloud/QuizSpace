/**
 * Runs a read once the page has loaded and the browser is idle.
 *
 * The badge counts and the telemetry are worth having, but nothing on the first screen
 * waits for them: sending them at boot put them in the same queue as the profile and the
 * feed, where each of them cost seconds. This keeps them out of that window.
 */
export function runWhenIdle(task: () => void): void {
  if (typeof window === 'undefined') return;
  const run = () => {
    const idle = (window as unknown as { requestIdleCallback?: (cb: () => void, opts?: { timeout: number }) => void })
      .requestIdleCallback;
    if (typeof idle === 'function') idle(() => task(), { timeout: 4000 });
    else window.setTimeout(task, 2000);
  };
  if (document.readyState === 'complete') run();
  else window.addEventListener('load', run, { once: true });
}
