/**
 * What a profile save actually has to say.
 *
 * A save is not a statement that something changed; most calls carry the whole profile because the
 * caller happens to have it. Sending that as an update rewrites every column, bumps updated_at,
 * and - on a page nobody is touching - turns into a write loop: measured live, eight saves in one
 * idle minute, each one a users read plus an update.
 *
 * So compare first. A field the caller did not intend to change, or intended to set to the value it
 * already has, is not part of the write. When nothing is left, there is no write at all.
 */
const IGNORED = new Set(['uid', 'id', 'updated_at']);

function normalise(value: unknown): string {
  if (value === undefined || value === null) return '';
  if (typeof value === 'boolean') return value ? 'true' : 'false';
  return String(value);
}

export function changedProfileFields(
  intended: Record<string, unknown>,
  existing: Record<string, unknown> | null | undefined,
): Record<string, unknown> {
  const changed: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(intended)) {
    if (IGNORED.has(key)) continue;
    if (value === undefined) continue;
    if (existing && normalise(existing[key]) === normalise(value)) continue;
    changed[key] = value;
  }
  return changed;
}

/**
 * One profile sync per account per page load. `syncedFor` is the account already written this load.
 */
export function shouldSyncProfileRow(syncedFor: string | null, userId: string | null | undefined): boolean {
  if (!userId) return false;
  return syncedFor !== userId;
}
