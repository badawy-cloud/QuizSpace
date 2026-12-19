import { useSyncExternalStore } from 'react';

/** True while the tab guide is on screen, so the games hub card steps aside and the app never shows two robots at once. */
let open = false;
const listeners = new Set<() => void>();

export function setGuideOverlayOpen(value: boolean): void {
  if (open === value) return;
  open = value;
  listeners.forEach((l) => l());
}

export function useGuideOverlayOpen(): boolean {
  return useSyncExternalStore(
    (cb) => { listeners.add(cb); return () => { listeners.delete(cb); }; },
    () => open,
    () => false,
  );
}
