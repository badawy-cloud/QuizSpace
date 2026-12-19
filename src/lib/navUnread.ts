import { supabase } from './supabaseClient';

/**
 * Sidebar unread dots.
 *
 * A dot means "something arrived in this tab since you last opened it". The server owns the
 * answer: get_nav_unread() returns every key in one call, so the sidebar costs a single
 * request no matter how many tabs carry a dot, and mark_nav_seen() records the open so the
 * dot stays cleared across reloads and devices.
 */

export type NavUnread = Record<string, boolean>;

const NAV_SEEN_EVENT = 'quizspace-nav-seen';

export async function fetchNavUnread(): Promise<NavUnread> {
  try {
    const { data, error } = await supabase.rpc('get_nav_unread');
    if (error || !Array.isArray(data)) return {};
    const next: NavUnread = {};
    for (const row of data as Array<{ nav_key?: string; has_new?: boolean }>) {
      if (row?.nav_key) next[row.nav_key] = Boolean(row.has_new);
    }
    return next;
  } catch {
    return {};
  }
}

/** Records that a tab was opened. Never throws and never blocks navigation. */
export function markNavSeen(key: string): void {
  if (!key) return;
  window.dispatchEvent(new CustomEvent(NAV_SEEN_EVENT, { detail: key }));
  void supabase.rpc('mark_nav_seen', { p_key: key }).then(
    () => undefined,
    () => undefined,
  );
}

/** Clears a key in the UI as soon as it is opened, without waiting for the server. */
export function subscribeNavSeen(handler: (key: string) => void): () => void {
  const listener = (event: Event) => {
    const key = (event as CustomEvent<string>).detail;
    if (key) handler(key);
  };
  window.addEventListener(NAV_SEEN_EVENT, listener);
  return () => window.removeEventListener(NAV_SEEN_EVENT, listener);
}
