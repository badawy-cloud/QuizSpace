export interface WaitHandle {
  cancel(): void;
}

interface WaitOptions {
  /** Give up after this long, when the page never showed the element. */
  timeoutMs: number;
  /** Called once, the moment a matching element exists. */
  onFound: (el: HTMLElement) => void;
  /** Called once if nothing matched before the ceiling. */
  onTimeout?: () => void;
}

/**
 * Call `onFound` as soon as one of these selectors matches an element, by watching the document while
 * it mounts instead of asking again on a fixed clock. A lazy tab therefore gets its guide when it is
 * actually ready, and a tab that never mounts is given up on at `timeoutMs` rather than left waiting.
 */
export function waitForAnyElement(selectors: string[], { timeoutMs, onFound, onTimeout }: WaitOptions): WaitHandle {
  let settled = false;
  let timer = 0;
  let poll = 0;
  let observer: MutationObserver | null = null;

  const stop = () => {
    if (observer) { observer.disconnect(); observer = null; }
    if (timer) { window.clearTimeout(timer); timer = 0; }
    if (poll) { window.clearInterval(poll); poll = 0; }
  };
  const settle = (fn?: () => void) => {
    if (settled) return;
    settled = true;
    stop();
    fn?.();
  };
  const match = (): HTMLElement | null => {
    for (const selector of selectors) {
      const el = document.querySelector<HTMLElement>(selector);
      if (el) return el;
    }
    return null;
  };

  if (selectors.length === 0) {
    settle();
    return { cancel: () => settle() };
  }
  const now = match();
  if (now) {
    settle(() => onFound(now));
    return { cancel: () => settle() };
  }

  timer = window.setTimeout(() => settle(onTimeout), timeoutMs);

  if (typeof MutationObserver !== 'undefined' && document.documentElement) {
    observer = new MutationObserver(() => {
      const el = match();
      if (el) settle(() => onFound(el));
    });
    observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true });
  } else {
    // No observer on this browser: fall back to a light poll so the guide still arrives.
    poll = window.setInterval(() => {
      const el = match();
      if (el) settle(() => onFound(el));
    }, 250);
  }

  return { cancel: () => settle() };
}
