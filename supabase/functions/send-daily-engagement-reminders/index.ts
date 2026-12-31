import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { buildGeneralFcmMessage, readFcmServiceAccount, sendFcmMessages } from '../_shared/fcmPush.ts';
import * as webpushModule from 'npm:web-push';
import {
  inReminderWindow,
  localDayKey,
  localDayStartUtc,
  localHour,
  REMINDER_WINDOW_END_HOUR,
  REMINDER_WINDOW_START_HOUR,
} from '../_shared/sendWindow.ts';

const PRIMARY_PUSH_ORIGIN = 'https://www.quiz-space.live';
// A device can hold one subscription per web origin, so a device that also subscribed from an old origin
// (pages.dev, koomn1.github.io) or before the origin column existed (origin null) would get every message twice.
// Send to the primary origin only. Legacy rows are kept in the table, they are just never selected.
// deno-lint-ignore no-explicit-any
const isPrimaryOrigin = (s: any) => s.origin === PRIMARY_PUSH_ORIGIN;
// npm:web-push is CommonJS: depending on the Deno build the API is on `default` or on the namespace itself.
// deno-lint-ignore no-explicit-any
const webpush: any = (webpushModule as any).default ?? webpushModule;

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'content-type, x-promotion-cron-secret',
};

const REMINDER_TITLE = 'نقاطك اليومية في انتظارك';
const REMINDER_BODY = 'ادخل QuizSpace اليوم، حافظ على سلسلتك واستفد من عجلة الحظ والسؤال اليومي.';
const REMINDER_URL = 'https://www.quiz-space.live/#/dashboard/motivation';
const REMINDER_CATEGORY = 'system';
const REMINDER_EVENT_TITLE = 'daily_engagement_reminder';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return new Response('Method not allowed', { status: 405, headers: corsHeaders });

  const cronSecret = req.headers.get('x-promotion-cron-secret');
  if (!cronSecret || cronSecret !== Deno.env.get('PROMOTION_CRON_SECRET')) {
    return new Response('Unauthorized', { status: 401, headers: corsHeaders });
  }

  try {
    const now = new Date();
    const localDay = localDayKey(now);
    const localHourNow = localHour(now);
    const window = `${REMINDER_WINDOW_START_HOUR}-${REMINDER_WINDOW_END_HOUR}`;
    // The scheduled fire can land at any hour. Outside the civil window it is a successful no-op:
    // nothing is marked as sent, so the next fire inside the window still delivers today's reminder once.
    if (!inReminderWindow(now)) {
      return new Response(JSON.stringify({ sent: 0, skipped: 0, removed: 0, reason: 'outside_send_window', date: localDay, local_hour: localHourNow, window }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
    }
    // The app writes streak days as UTC dates, so that comparison keeps the UTC date.
    const today = now.toISOString().slice(0, 10);
    // "Already reminded today" is the user's own day, so a fire that arrives hours late still counts as today.
    const dayStart = localDayStartUtc(now).toISOString();
    const adminClient = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
    );

    const [{ data: subscriptionsRaw, error: subscriptionError }, { data: streaks, error: streakError }, { data: devicesRaw }] = await Promise.all([
      adminClient.from('push_subscriptions').select('id, user_id, endpoint, p256dh, auth, origin').limit(5000),
      adminClient.from('user_streaks').select('user_id, last_login_date').limit(5000),
      // App devices too: this sender predated FCM, so app-only members
      // never got the daily reminder.
      adminClient.from('device_tokens').select('id, token, user_id').limit(5000),
    ]);
    const devices = devicesRaw ?? [];
    if (subscriptionError) throw subscriptionError;
    const subscriptions = (subscriptionsRaw ?? []).filter(isPrimaryOrigin);
    if (streakError) throw streakError;

    const userIds = [...new Set([
      ...(subscriptions ?? []).map((row: any) => String(row.user_id)),
      ...devices.map((row: any) => String(row.user_id)),
    ].filter(Boolean))];
    if (!userIds.length) return new Response(JSON.stringify({ sent: 0, skipped: 0, reason: 'no_subscriptions' }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });

    // The member's own notifications switch.
    const { data: memberPrefs } = await adminClient.from('user_notification_preferences')
      .select('user_id, push_enabled').in('user_id', userIds);
    const pushDisabled = new Set((memberPrefs || []).filter((r: any) => r.push_enabled === false).map((r: any) => String(r.user_id)));

    const { data: events, error: eventError } = await adminClient
      .from('push_notification_events')
      .select('user_id')
      .eq('title', REMINDER_EVENT_TITLE)
      .gte('created_at', dayStart)
      .in('user_id', userIds)
      .limit(5000);
    if (eventError) throw eventError;

    const streakByUser = new Map((streaks ?? []).map((row: any) => [String(row.user_id), row.last_login_date ? String(row.last_login_date).slice(0, 10) : null]));
    const alreadyReminded = new Set((events ?? []).map((row: any) => String(row.user_id)));
    // A user can hold several subscriptions (phone, laptop, a second browser). The reminder is
    // once a day per user, but it has to reach every device that user actually has, otherwise the
    // one row picked first wins and the phone can be the one that never hears about it.
    const deliveredUsers = new Set<string>();
    const vapidSubject = Deno.env.get('VAPID_SUBJECT') ?? 'mailto:admin@spacequiz.app';
    webpush.setVapidDetails(vapidSubject, Deno.env.get('VAPID_PUBLIC_KEY') ?? '', Deno.env.get('VAPID_PRIVATE_KEY') ?? '');

    let sent = 0;
    let skipped = 0;
    const expiredIds: string[] = [];
    for (const subscription of subscriptions ?? []) {
      const userId = String(subscription.user_id);
      if (pushDisabled.has(userId) || streakByUser.get(userId) === today || alreadyReminded.has(userId)) { skipped++; continue; }

      try {
        await webpush.sendNotification(
          { endpoint: subscription.endpoint, keys: { p256dh: subscription.p256dh, auth: subscription.auth } },
          JSON.stringify({ title: REMINDER_TITLE, body: REMINDER_BODY, url: REMINDER_URL, category: REMINDER_CATEGORY, tag: 'daily-engagement-spacequiz' }),
        );
        if (!deliveredUsers.has(userId)) {
          await adminClient.from('push_notification_events').insert({
            user_id: userId,
            category: REMINDER_CATEGORY,
            title: REMINDER_EVENT_TITLE,
            body: REMINDER_BODY,
            target_url: REMINDER_URL,
          });
          deliveredUsers.add(userId);
        }
        sent++;
      } catch (error) {
        const statusCode = (error as { statusCode?: number })?.statusCode;
        if (statusCode === 404 || statusCode === 410) expiredIds.push(String(subscription.id));
        console.warn('Daily reminder delivery failed:', statusCode || 'unknown');
      }
    }

    if (expiredIds.length) await adminClient.from('push_subscriptions').delete().in('id', expiredIds);

    // Same reminder to app devices, same once-a-day-per-user event row.
    let deviceSent = 0;
    try {
      const account = readFcmServiceAccount();
      if (account) {
        const eligible = devices.filter((d: any) => {
          const userId = String(d.user_id);
          return !pushDisabled.has(userId) && streakByUser.get(userId) !== today && !alreadyReminded.has(userId);
        });
        if (eligible.length) {
          const result = await sendFcmMessages(account, eligible, (device: any) => buildGeneralFcmMessage({
            token: device.token,
            title: REMINDER_TITLE,
            body: REMINDER_BODY,
            link: '/#/dashboard/motivation',
            category: REMINDER_CATEGORY,
            notificationId: `daily-${localDay}`,
          }));
          deviceSent = result.sentIds.length;
          const sentDeviceIds = new Set(result.sentIds);
          for (const device of eligible) {
            const userId = String(device.user_id);
            if (sentDeviceIds.has(device.id) && !deliveredUsers.has(userId)) {
              await adminClient.from('push_notification_events').insert({
                user_id: userId,
                category: REMINDER_CATEGORY,
                title: REMINDER_EVENT_TITLE,
                body: REMINDER_BODY,
                target_url: REMINDER_URL,
              });
              deliveredUsers.add(userId);
            }
          }
          if (result.deadIds.length) await adminClient.from('device_tokens').delete().in('id', result.deadIds);
        }
      }
    } catch (error) {
      console.warn('Daily reminder device push failed:', error);
    }
    return new Response(JSON.stringify({ sent, deviceSent, users: deliveredUsers.size, skipped, removed: expiredIds.length, date: localDay, local_hour: localHourNow, window }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  } catch (error) {
    console.error('Daily engagement reminder failed:', error instanceof Error ? error.message : 'unknown error');
    return new Response(JSON.stringify({ error: 'daily_reminder_failed' }), { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }
});
