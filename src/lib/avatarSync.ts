/**
 * What to show, and what to save, for a member's avatar.
 *
 * The auth sync used to treat "the users row did not come back" as "the row has no photo" and
 * wrote a preset avatar over photo_url. On a slow or failed read that is destructive: a member
 * who had uploaded an avatar got the preset back, and the row itself was rewritten, so a reload
 * could not recover it. Measured live: an upload wrote the storage object correctly (13,498
 * bytes webp) and the row still held a preset path minutes later.
 *
 * The rule is: a failed read is unknown, not empty. Show something so the page is not broken,
 * but leave the row alone. Only a row that was actually read, and that has no photo at all,
 * may be given a default.
 */
export interface AvatarSyncInput {
  /** photo_url from the users row, only meaningful when rowRead is true. */
  rowPhoto?: string | null;
  /** True only when the users row was read successfully. */
  rowRead: boolean;
  /** The avatar the auth provider carries in user metadata, if any. */
  metaPhoto?: string | null;
  /** The preset to display when there is nothing else to show. */
  fallback: string;
}

export interface AvatarSyncDecision {
  /** What this session should display. */
  photoURL: string;
  /** The value to persist, or null when the row must be left untouched. */
  write: string | null;
}

export function resolveAvatarSync(input: AvatarSyncInput): AvatarSyncDecision {
  const rowPhoto = (input.rowPhoto || '').trim();
  const metaPhoto = (input.metaPhoto || '').trim();

  if (!input.rowRead) {
    // Unknown, not empty: display a photo, write nothing.
    return { photoURL: rowPhoto || metaPhoto || input.fallback, write: null };
  }
  if (rowPhoto) {
    // A photo the member already has is never replaced by a default.
    return { photoURL: rowPhoto, write: null };
  }
  if (metaPhoto) {
    // Their provider avatar is theirs; use it without rewriting the row.
    return { photoURL: metaPhoto, write: null };
  }
  return { photoURL: input.fallback, write: input.fallback };
}
