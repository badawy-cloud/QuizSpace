import { supabase, isSupabaseConfigured } from './supabaseClient';
import {
  enqueueOfflineEvent,
  isOnline,
  registerOfflineHandler,
  type OfflineEvent,
  type OfflineFlushOutcome,
} from './offlineQueue';

/**
 * Outbox handlers for the account housekeeping that used to be
 * fire-and-forget: notification read/dismiss, bookmarks, notification
 * preferences. Every one of these writes is naturally idempotent —
 * marking read twice, deleting a bookmark twice, upserting the same
 * preferences twice all land in the same state — so a replay after a
 * lost response is safe by construction, and the server (RLS own-row
 * policies) remains the arbiter of whose rows they are.
 *
 * Importing this module registers the handlers; OfflineBanner does,
 * so they exist before the first flush of a visit.
 */

function outcomeFor(error: { code?: string } | null): OfflineFlushOutcome {
  if (!error) return 'done';
  // No session yet (flush raced sign-in): wait, do not drop.
  if (error.code === 'PGRST301' || error.code === '401') return 'retry-counted';
  return isOnline() ? 'retry-counted' : 'retry';
}

async function run(write: () => PromiseLike<{ error: { code?: string } | null }>): Promise<OfflineFlushOutcome> {
  if (!isSupabaseConfigured) return 'drop';
  try {
    const { error } = await write();
    return outcomeFor(error);
  } catch {
    return isOnline() ? 'retry-counted' : 'retry';
  }
}

const str = (event: OfflineEvent, key: string) => String(event.payload[key] || '');

registerOfflineHandler('notification_read', (event) =>
  run(() => supabase.from('notifications').update({ is_read: true }).eq('id', str(event, 'notification_id'))),
);

registerOfflineHandler('notification_read_all', (event) =>
  run(() =>
    supabase
      .from('notifications')
      .update({ is_read: true })
      .eq('user_id', str(event, 'user_id'))
      .eq('is_read', false),
  ),
);

registerOfflineHandler('notification_dismiss', (event) =>
  run(() => supabase.rpc('dismiss_own_notification', { p_id: str(event, 'notification_id') })),
);

registerOfflineHandler('bookmark_add', (event) =>
  run(async () => {
    const { error } = await supabase
      .from('bookmarks')
      .insert({ id: crypto.randomUUID(), user_id: str(event, 'user_id'), quiz_id: str(event, 'quiz_id') });
    // Already bookmarked is the state the member asked for.
    return { error: error && error.code !== '23505' ? error : null };
  }),
);

registerOfflineHandler('bookmark_remove', (event) =>
  run(() =>
    supabase.from('bookmarks').delete().eq('user_id', str(event, 'user_id')).eq('quiz_id', str(event, 'quiz_id')),
  ),
);

registerOfflineHandler('notification_prefs', (event) =>
  run(() =>
    supabase.from('user_notification_preferences').upsert(
      {
        user_id: str(event, 'user_id'),
        email_alerts: event.payload.email_alerts !== false,
        rank_updates: event.payload.rank_updates !== false,
        weekly_reports: event.payload.weekly_reports === true,
        push_enabled: event.payload.push_enabled !== false,
        ...(event.payload.offer_emails === undefined ? {} : { offer_emails: event.payload.offer_emails !== false }),
        updated_at: new Date().toISOString(),
      },
      { onConflict: 'user_id' },
    ),
  ),
);

/**
 * Queue-or-send helpers for callers that currently write directly
 * (NotificationCenter marks read/dismiss inline). They resolve once
 * the intent is durable — sent, or queued for the background flush —
 * so the UI can update optimistically without losing the write when
 * the connection is dead.
 */
export function queueNotificationRead(notificationId: string): void {
  enqueueOfflineEvent('notification_read', {
    notification_id: notificationId,
    dedupe_key: `notification_read_${notificationId}`,
  });
}

export function queueNotificationReadAll(userId: string): void {
  enqueueOfflineEvent('notification_read_all', {
    user_id: userId,
    dedupe_key: `notification_read_all_${userId}`,
  });
}

export function queueNotificationDismiss(notificationId: string): void {
  enqueueOfflineEvent('notification_dismiss', {
    notification_id: notificationId,
    dedupe_key: `notification_dismiss_${notificationId}`,
  });
}
