/**
 * The text Cosmo read out of an uploaded file, kept with the message that carried it.
 *
 * Without this the file exists only in the tab that uploaded it: the browser's device copy expires after 24 hours and
 * never leaves that device, so a follow-up the next day is answered by an assistant that has forgotten the file. The
 * text is stored on the user's own message row, so a later turn in the same conversation can read it back.
 *
 * Retention (owner's order, 2026-12-28): a Cosmo chat file lives at most three days so the agent can
 * reach it, then it is deleted completely — and the extracted text is the file, for privacy purposes.
 * It is stamped with an expiry when stored, refused on read once expired (even before the sweep runs),
 * and stripped from the row by deleteExpiredCosmoAttachmentText on the quarter-hour cron. Rows stored
 * before the stamp existed expire by their message age, so nothing legacy lives forever either.
 */
import type { Env } from './platform';
import { rest } from './notificationEmails';
import { COSMO_CHAT_FILE_RETENTION_MS } from './cosmoRetention';

export { COSMO_CHAT_FILE_RETENTION_MS };

/** Long enough for a real document, short enough that one upload cannot fill a row. */
export const MAX_STORED_ATTACHMENT_CHARS = 60_000;

export interface StoredAttachmentText {
  fileName: string;
  text: string;
}

const isRealUser = (userId: string) => Boolean(userId) && userId !== 'guest' && userId !== 'placeholder-user';

/**
 * Save the extracted text on the user's message. Best effort by design: a failure here never fails the answer the
 * person is waiting for, it only means the next turn has to ask for the file again.
 */
export async function rememberCosmoAttachmentText(
  env: Env,
  params: { userId: string; conversationId: string; clientMessageId?: string; fileName: string; text: string; now?: number },
): Promise<boolean> {
  const { userId, conversationId, clientMessageId } = params;
  const text = (params.text || '').trim();
  if (!isRealUser(userId) || !conversationId || !text) return false;
  try {
    const filter = [
      `user_id=eq.${encodeURIComponent(userId)}`,
      `conversation_id=eq.${encodeURIComponent(conversationId)}`,
      clientMessageId ? `client_message_id=eq.${encodeURIComponent(clientMessageId)}` : 'role=eq.user',
    ];
    const found = await rest(env, `cosmo_messages?${filter.join('&')}&select=id,metadata&order=created_at.desc&limit=1`);
    if (!found.ok) return false;
    const rows = (await found.json()) as Array<{ id?: string; metadata?: Record<string, unknown> | null }>;
    const row = Array.isArray(rows) ? rows[0] : null;
    if (!row?.id) return false;
    const metadata = {
      ...(row.metadata || {}),
      attachmentText: text.slice(0, MAX_STORED_ATTACHMENT_CHARS),
      attachmentFileName: params.fileName || 'attachment',
      attachmentStoredAt: new Date(params.now ?? Date.now()).toISOString(),
      attachmentExpiresAt: new Date((params.now ?? Date.now()) + COSMO_CHAT_FILE_RETENTION_MS).toISOString(),
    };
    const patched = await rest(env, `cosmo_messages?id=eq.${encodeURIComponent(row.id)}`, {
      method: 'PATCH',
      headers: { Prefer: 'return=minimal' },
      body: JSON.stringify({ metadata }),
    });
    return patched.ok;
  } catch (error) {
    console.warn('Cosmo attachment text could not be stored:', error);
    return false;
  }
}

/** The most recent file text stored in this conversation, or null when the conversation never carried one. */
export async function loadCosmoAttachmentText(
  env: Env,
  userId: string,
  conversationId: string,
  now = Date.now(),
): Promise<StoredAttachmentText | null> {
  if (!isRealUser(userId) || !conversationId) return null;
  try {
    const filter = [
      `user_id=eq.${encodeURIComponent(userId)}`,
      `conversation_id=eq.${encodeURIComponent(conversationId)}`,
      'role=eq.user',
      'metadata->>attachmentText=not.is.null',
    ];
    const response = await rest(env, `cosmo_messages?${filter.join('&')}&select=metadata,created_at&order=created_at.desc&limit=1`);
    if (!response.ok) return null;
    const rows = (await response.json()) as Array<{ metadata?: Record<string, unknown> | null; created_at?: string }>;
    const metadata = Array.isArray(rows) ? rows[0]?.metadata : null;
    const text = typeof metadata?.attachmentText === 'string' ? metadata.attachmentText : '';
    if (!text.trim()) return null;
    // Expired file text is refused on read, sweep or no sweep: three days is
    // the promise, and a follow-up after it must ask for the file again.
    const expiresAt = typeof metadata?.attachmentExpiresAt === 'string'
      ? Date.parse(metadata.attachmentExpiresAt)
      : Date.parse(String(rows[0]?.created_at || '')) + COSMO_CHAT_FILE_RETENTION_MS;
    if (!Number.isFinite(expiresAt) || now >= expiresAt) return null;
    return { fileName: typeof metadata?.attachmentFileName === 'string' ? metadata.attachmentFileName : 'attachment', text };
  } catch (error) {
    console.warn('Cosmo attachment text could not be read back:', error);
    return null;
  }
}

/**
 * Deletes the stored file text from every Cosmo message past the three-day
 * window, completely: the attachment keys are stripped from the row's
 * metadata, the message itself (the member's own words) stays. Runs on the
 * quarter-hour cron beside the other Cosmo file sweeps. Returns how many
 * rows were cleaned; a row that cannot be patched is left for the next run
 * and still refused on read by loadCosmoAttachmentText.
 */
export async function deleteExpiredCosmoAttachmentText(
  env: Env,
  now = Date.now(),
): Promise<number> {
  if (!env.SUPABASE_SERVICE_ROLE_KEY || !env.SUPABASE_URL || env.SUPABASE_URL.includes('placeholder')) return 0;
  const cutoff = new Date(now - COSMO_CHAT_FILE_RETENTION_MS).toISOString();
  try {
    const response = await rest(
      env,
      `cosmo_messages?metadata->>attachmentText=not.is.null&created_at=lt.${encodeURIComponent(cutoff)}&select=id,metadata&order=created_at.asc&limit=100`,
    );
    if (!response.ok) return 0;
    const rows = (await response.json()) as Array<{ id?: string; metadata?: Record<string, unknown> | null }>;
    let cleaned = 0;
    for (const row of Array.isArray(rows) ? rows : []) {
      if (!row?.id) continue;
      const metadata = { ...(row.metadata || {}) };
      delete metadata.attachmentText;
      delete metadata.attachmentFileName;
      delete metadata.attachmentStoredAt;
      delete metadata.attachmentExpiresAt;
      const patched = await rest(env, `cosmo_messages?id=eq.${encodeURIComponent(row.id)}`, {
        method: 'PATCH',
        headers: { Prefer: 'return=minimal' },
        body: JSON.stringify({ metadata }),
      }).catch(() => null);
      if (patched?.ok) cleaned += 1;
    }
    return cleaned;
  } catch (error) {
    console.warn('Cosmo attachment text cleanup failed:', error);
    return 0;
  }
}
