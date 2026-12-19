import { supabase } from './supabaseClient';
import type { GuideState } from './appGuide';

/**
 * The guide's "already told them" record, kept per person on the server so it survives a new
 * browser or a cleared one. Guests have no account and keep using browser storage only.
 *
 * Every call here fails soft: if the database is unreachable the guide falls back to what the
 * browser remembers, and a person may see a tab's intro twice rather than never seeing it.
 */

const SERVER_TIMEOUT_MS = 2500;

/** Guest identities are local only (`user-guest-...`); they have no row to read or write. */
export function hasGuideAccount(userId: string | null | undefined): boolean {
  return Boolean(userId) && !String(userId).startsWith('user-');
}

function readIds(value: unknown): string[] {
  return Array.isArray(value) ? value.filter((item): item is string => typeof item === 'string') : [];
}

export async function loadServerGuideState(userId: string | null | undefined): Promise<GuideState | null> {
  if (!hasGuideAccount(userId)) return null;
  try {
    const call = supabase.rpc('get_app_guide_progress');
    const timeout = new Promise<null>((resolve) => window.setTimeout(() => resolve(null), SERVER_TIMEOUT_MS));
    const result = await Promise.race([call, timeout]);
    if (!result) return null;
    const { data, error } = result as { data: unknown; error: { message?: string } | null };
    if (error || !data || typeof data !== 'object') return null;
    const row = data as { intro_tabs?: unknown; told_updates?: unknown };
    return { intro: readIds(row.intro_tabs), updates: readIds(row.told_updates) };
  } catch {
    return null;
  }
}

/** Record what the robot just said. Never removes anything, so a late failure is harmless. */
export async function recordGuideShown(tab: string | null, updateIds: string[]): Promise<void> {
  try {
    await supabase.rpc('mark_app_guide_shown', { p_tab: tab, p_update_ids: updateIds });
  } catch {
    // The browser copy already recorded it; the next successful call merges the rest.
  }
}
