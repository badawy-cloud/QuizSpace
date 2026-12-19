/**
 * The text Cosmo read out of an uploaded file, kept with the message that carried it.
 *
 * Without this the file exists only in the tab that uploaded it: the browser's device copy expires after 24 hours and
 * never leaves that device, so a follow-up the next day is answered by an assistant that has forgotten the file. The
 * text is stored on the user's own message row, so a later turn in the same conversation can read it back.
 */
import type { Env } from './platform';
import { rest } from './notificationEmails';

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
  params: { userId: string; conversationId: string; clientMessageId?: string; fileName: string; text: string },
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
): Promise<StoredAttachmentText | null> {
  if (!isRealUser(userId) || !conversationId) return null;
  try {
    const filter = [
      `user_id=eq.${encodeURIComponent(userId)}`,
      `conversation_id=eq.${encodeURIComponent(conversationId)}`,
      'role=eq.user',
      'metadata->>attachmentText=not.is.null',
    ];
    const response = await rest(env, `cosmo_messages?${filter.join('&')}&select=metadata&order=created_at.desc&limit=1`);
    if (!response.ok) return null;
    const rows = (await response.json()) as Array<{ metadata?: Record<string, unknown> | null }>;
    const metadata = Array.isArray(rows) ? rows[0]?.metadata : null;
    const text = typeof metadata?.attachmentText === 'string' ? metadata.attachmentText : '';
    if (!text.trim()) return null;
    return { fileName: typeof metadata?.attachmentFileName === 'string' ? metadata.attachmentFileName : 'attachment', text };
  } catch (error) {
    console.warn('Cosmo attachment text could not be read back:', error);
    return null;
  }
}
