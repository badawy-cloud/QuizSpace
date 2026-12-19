/**
 * One slow heartbeat for the checks that only have to be roughly current.
 *
 * Two independent 30-second polls used to run on a visible page: the suspension check in
 * AuthContext and the platform-settings refresh in App. On a tab left open and visible that is two
 * requests a minute, 240 an hour, for a member who is not doing anything - and neither check is the
 * enforcement. Suspension is enforced in the database (RLS + auth ban), and a maintenance-mode read
 * only decides what the next screen says.
 *
 * So the cadence follows the person: 30 s while they are interacting, 2 minutes after a minute of
 * quiet, 5 minutes after five. Any pointer, key, touch, scroll or return to the tab resets it, and
 * coming back to the tab runs the checks immediately, which is the case that catches a suspension
 * that landed while the tab was away. The checks share one cycle, so a cycle costs one pass instead
 * of two timers drifting apart.
 */
export type PulseCheck = () => void | Promise<void>;

export const PULSE_ACTIVE_MS = 30_000;
export const PULSE_IDLE_MS = 120_000;
export const PULSE_DEEP_IDLE_MS = 300_000;
const ACTIVE_WINDOW_MS = 60_000;
const IDLE_WINDOW_MS = 5 * 60_000;

/** How long to wait before the next cycle, from how long the tab has been quiet. Pure, for tests. */
export function pulseDelayFor(now: number, lastActivityAt: number): number {
  const quietFor = now - lastActivityAt;
  if (quietFor < ACTIVE_WINDOW_MS) return PULSE_ACTIVE_MS;
  if (quietFor < IDLE_WINDOW_MS) return PULSE_IDLE_MS;
  return PULSE_DEEP_IDLE_MS;
}

const checks = new Set<PulseCheck>();
let timer: number | undefined;
let listening = false;
let lastActivityAt = 0;

export function noteUserActivity(now = Date.now()): void {
  lastActivityAt = now;
}

function scheduleNext(): void {
  if (typeof window === 'undefined') return;
  if (timer !== undefined) window.clearTimeout(timer);
  timer = window.setTimeout(runCycle, pulseDelayFor(Date.now(), lastActivityAt));
}

function runCycle(): void {
  if (typeof document !== 'undefined' && document.hidden) {
    scheduleNext();
    return;
  }
  const cycle = Array.from(checks).map((check) => Promise.resolve().then(check).catch(() => {}));
  void Promise.all(cycle).then(scheduleNext, scheduleNext);
}

function ensureStarted(): void {
  if (listening || typeof window === 'undefined') return;
  listening = true;
  lastActivityAt = Date.now();
  const activity = () => noteUserActivity();
  (['pointerdown', 'keydown', 'touchstart', 'scroll'] as const).forEach((event) => {
    window.addEventListener(event, activity, { passive: true });
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) return;
    // Back in the tab: the checks are due now, not on the next tick of a long idle timer.
    noteUserActivity();
    runCycle();
  });
  scheduleNext();
}

/** Registers one check with the shared heartbeat. Returns the unregister function. */
export function registerPulseCheck(check: PulseCheck): () => void {
  checks.add(check);
  ensureStarted();
  return () => { checks.delete(check); };
}

/** Test seam: run every registered check once, right now. */
export function runPulseCycleNow(): void {
  runCycle();
}
