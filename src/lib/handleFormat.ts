/**
 * The @handle (users.custom_id) rule, one place for every web surface.
 * The server enforces the same alphabet on change (trigger
 * users_validate_custom_id, 31 Dec 2026) and the app/Edge already used
 * 3-24; the web's old 3-20 was the odd one out. Reserved platform words
 * mirror the Edge list. An unchanged legacy handle is never judged here:
 * callers pass the current value so its owner can keep saving.
 */
export const RESERVED_HANDLES = new Set([
  'admin', 'administrator', 'support', 'quizspace', 'quiz_space', 'cosmo',
  'system', 'root', 'null', 'undefined', 'profile', 'explore', 'settings',
  'login', 'register', 'official', 'moderator', 'staff', 'help',
]);

export function normalizeHandle(raw: string): string {
  return raw.trim().replace(/^@/, '').toLowerCase();
}

/** Arabic refusal for a new/changed handle, or null when it may be saved. */
export function handleFormatError(raw: string, currentHandle?: string | null): string | null {
  const handle = normalizeHandle(raw);
  if (!handle) return null;
  if (currentHandle && handle === normalizeHandle(currentHandle)) return null;
  if (!/^[a-z0-9_]{3,24}$/.test(handle)) {
    return 'المعرف لازم يكون من ٣ لـ ٢٤ حرفًا إنجليزيًا صغيرًا أو رقمًا أو _.';
  }
  if (RESERVED_HANDLES.has(handle)) {
    return 'المعرف ده محجوز للمنصة. جرّب معرفًا تاني.';
  }
  return null;
}
