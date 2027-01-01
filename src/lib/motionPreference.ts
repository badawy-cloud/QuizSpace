export type MotionPreference = 'auto' | 'full' | 'reduced' | 'off';
export type MotionLevel = 'full' | 'reduced' | 'off';
const KEY = 'quiz_motion_preference';
export function readMotionPreference(): MotionPreference {
  try { const v = localStorage.getItem(KEY); if (v==='auto'||v==='full'||v==='reduced'||v==='off') return v; } catch {}
  return 'auto';
}
export function detectLiteDevice(): boolean {
  if (typeof window === 'undefined') return false;
  const nav = navigator as any;
  const cores = nav.hardwareConcurrency || 8;
  const mem = nav.deviceMemory || 8;
  const conn = nav.connection;
  const coarse = window.matchMedia?.('(pointer: coarse)').matches;
  const small = window.innerWidth <= 820;
  const slowNet = conn?.saveData || ['slow-2g','2g','3g'].includes(conn?.effectiveType);
  return Boolean(slowNet || cores <= 4 || mem <= 4 || (coarse && small && (cores <= 6 || mem <= 6)));
}
export function resolveMotion(pref: MotionPreference = readMotionPreference()): MotionLevel {
  if (pref !== 'auto') return pref;
  if (typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return 'reduced';
  return detectLiteDevice() ? 'reduced' : 'full';
}
export function applyMotionPreference(pref: MotionPreference = readMotionPreference()): MotionLevel {
  const level = resolveMotion(pref);
  if (typeof document !== 'undefined') {
    document.documentElement.dataset.motion = level;
    document.documentElement.dataset.motionPreference = pref;
    document.documentElement.classList.toggle('qs-lite', level !== 'full');
  }
  return level;
}
export function setMotionPreference(pref: MotionPreference) {
  try { localStorage.setItem(KEY, pref); } catch {}
  const level = applyMotionPreference(pref);
  window.dispatchEvent(new CustomEvent('quizspace-motion-updated', { detail: { preference: pref, level } }));
  return level;
}
export function motionReduced(): boolean {
  if (typeof document !== 'undefined' && document.documentElement.dataset.motion) return document.documentElement.dataset.motion !== 'full';
  return resolveMotion() !== 'full';
}
/** Auto only: if frames are consistently slow, downgrade for this session. */
export function startFrameProbe() {
  if (typeof window === 'undefined' || readMotionPreference() !== 'auto' || resolveMotion() !== 'full') return () => {};
  let frames = 0, slow = 0, last = performance.now(), raf = 0, stopped = false;
  const tick = (t: number) => {
    if (stopped) return;
    const d = t - last; last = t;
    if (frames > 5 && d > 34) slow++;
    if (++frames >= 90) {
      if (slow > 25) { document.documentElement.dataset.motion = 'reduced'; document.documentElement.classList.add('qs-lite'); window.dispatchEvent(new CustomEvent('quizspace-motion-updated',{detail:{preference:'auto',level:'reduced'}})); }
      return;
    }
    raf = requestAnimationFrame(tick);
  };
  raf = requestAnimationFrame(tick);
  return () => { stopped = true; cancelAnimationFrame(raf); };
}
