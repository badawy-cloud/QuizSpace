import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import {
  buildGeneralFcmMessage,
  readFcmServiceAccount,
  sendFcmMessages,
} from '../_shared/fcmPush.ts';
import * as webpushModule from 'npm:web-push';

const PRIMARY_PUSH_ORIGIN = 'https://www.quiz-space.live';
// A device can hold one subscription per web origin, so a device that also subscribed from an old origin
// (pages.dev, koomn1.github.io) or before the origin column existed (origin null) would get every message twice.
// Send to the primary origin only. Legacy rows are kept in the table, they are just never selected.
// deno-lint-ignore no-explicit-any
const isPrimaryOrigin = (s: any) => s.origin === PRIMARY_PUSH_ORIGIN;
// npm:web-push is CommonJS: depending on the Deno build the API is on `default` or on the namespace itself.
// deno-lint-ignore no-explicit-any
const webpush: any = (webpushModule as any).default ?? webpushModule;

// Called by the Postgres trigger on public.notifications (via pg_net).
// Auth: shared secret header, not a user JWT.
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

function safeUrl(value: unknown): string {
  if (typeof value !== 'string' || !value.startsWith('/') || value.startsWith('//') || value.length > 2048) return '/';
  return value;
}

const MAX_SUBS = 8;
const SEND_TIMEOUT_MS = 4000;
const MAX_FAILS = 3;

const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info' };


// ---------------------------------------------------------------------------
// Native devices (FCM HTTP v1, shared sender in _shared/fcmPush.ts). Web Push
// above stays the path for browsers; this is the same notification delivered
// to the Flutter app's registered devices. The credential is a Google
// service account (FCM_SERVICE_ACCOUNT_JSON), NOT the Supabase service role
// key; without it device push reports no_service_account and web push is
// unaffected.
//
// Login-approval ("security") notifications are excluded here on purpose:
// account-security sends those itself, targeted only at tokens bound to
// trusted device sessions and never the requesting device. Sending them
// through this untargeted path too would duplicate the push and deliver it
// to the very phone asking to sign in.
// ---------------------------------------------------------------------------
const MAX_DEVICES = 20;

// deno-lint-ignore no-explicit-any
async function sendToDevices(admin: any, notification: any, url: string): Promise<{ sent: number; removed: number; skipped: string }> {
  if (notification.type === 'security') return { sent: 0, removed: 0, skipped: 'security_targeted_elsewhere' };
  const account = readFcmServiceAccount();
  if (!account) return { sent: 0, removed: 0, skipped: 'no_service_account' };
  const { data: devices, error } = await admin.from('device_tokens').select('id,token').eq('user_id', notification.user_id).order('last_seen_at', { ascending: false }).limit(MAX_DEVICES);
  if (error) throw error;
  if (!devices?.length) return { sent: 0, removed: 0, skipped: 'no_devices' };
  const result = await sendFcmMessages(account, devices, (device) => buildGeneralFcmMessage({
    token: device.token,
    title: String(notification.title ?? 'QuizSpace'),
    body: String(notification.body ?? ''),
    link: url,
    category: String(notification.type ?? 'info'),
    notificationId: String(notification.id ?? ''),
  }));
  if (result.deadIds.length) await admin.from('device_tokens').delete().in('id', result.deadIds);
  if (result.sentIds.length) await admin.from('device_tokens').update({ last_seen_at: new Date().toISOString() }).in('id', result.sentIds);
  if (result.failed) console.warn('fcm send failures', result.failed);
  return { sent: result.sentIds.length, removed: result.deadIds.length, skipped: '' };
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  // Public: the app asks the server which VAPID public key to subscribe with,
  // so the subscription key can never differ from the key used to send.
  if (req.method === 'GET') {
    return new Response(JSON.stringify({ publicKey: Deno.env.get('VAPID_PUBLIC_KEY') ?? '' }), {
      headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
    });
  }
  if (req.method !== 'POST') return json({ error: 'method' }, 405);
  const expected = Deno.env.get('PUSH_DISPATCH_SECRET') ?? '';
  const got = req.headers.get('x-push-dispatch-secret') ?? '';
  if (!expected || got !== expected) return json({ error: 'unauthorized' }, 401);

  try {
    const { notification_id, diag } = await req.json();
    if (diag === true) {
      const { count } = await createClient(Deno.env.get('SUPABASE_URL') ?? '', Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '')
        .from('push_subscriptions').select('id', { count: 'exact', head: true });
      return json({ ok: true, vapidPublicKey: Deno.env.get('VAPID_PUBLIC_KEY') ?? null, hasPrivateKey: Boolean(Deno.env.get('VAPID_PRIVATE_KEY')), vapidSubject: Deno.env.get('VAPID_SUBJECT') ?? null, subscriptions: count ?? 0, fcmServiceAccount: Boolean(readFcmServiceAccount()) });
    }
    if (typeof notification_id !== 'string' || !notification_id) return json({ error: 'notification_id required' }, 400);

    const admin = createClient(Deno.env.get('SUPABASE_URL') ?? '', Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '');
    const { data: n, error } = await admin.from('notifications').select('id,user_id,type,title,body,link').eq('id', notification_id).maybeSingle();
    if (error) throw error;
    if (!n || !n.user_id) { console.warn('dispatch: notification not found or not targeted', notification_id); return json({ sent: 0, reason: 'no targeted notification' }); }

    // The member's own switch: turning notifications off in settings saved
    // push_enabled=false, but no sender ever read it, so pushes kept
    // arriving. Security approvals are exempt (account-security sends
    // those itself, targeted at trusted devices).
    if (n.type !== 'security') {
      const { data: prefs } = await admin.from('user_notification_preferences')
        .select('push_enabled').eq('user_id', n.user_id).maybeSingle();
      if (prefs && prefs.push_enabled === false) {
        return json({ sent: 0, reason: 'push disabled by member' });
      }
    }

    // Newest subscriptions first, capped: old accounts can hold dozens of dead endpoints.
    let { data: subs, error: subErr } = await admin.from('push_subscriptions').select('*').eq('user_id', n.user_id).order('updated_at', { ascending: false }).limit(MAX_SUBS);
    if (subErr) throw subErr;
    subs = (subs ?? []).filter(isPrimaryOrigin);
    const { count: deviceCount } = await admin.from('device_tokens').select('id', { count: 'exact', head: true }).eq('user_id', n.user_id);
    if (!subs?.length && !deviceCount) {
      console.warn('dispatch: user has no push targets', n.user_id);
      return json({ sent: 0, reason: 'no push targets for user', user_id: n.user_id });
    }

    webpush.setVapidDetails(
      Deno.env.get('VAPID_SUBJECT') ?? 'mailto:admin@quiz-space.live',
      Deno.env.get('VAPID_PUBLIC_KEY') ?? '',
      Deno.env.get('VAPID_PRIVATE_KEY') ?? '',
    );
    const payload = JSON.stringify({
      title: String(n.title ?? 'QuizSpace').slice(0, 120),
      body: String(n.body ?? '').slice(0, 400),
      url: safeUrl(n.link),
      category: n.type ?? 'info',
      tag: `${n.type ?? 'info'}-${n.id}`,
    });

    const work = async () => {
      const failures: { status?: number; body?: string }[] = [];
      const expired: string[] = [];
      const okIds: string[] = [];
      const failedIds: { id: string; n: number }[] = [];
      await Promise.all(subs.map(async (s) => {
        try {
          await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, payload, { timeout: SEND_TIMEOUT_MS, TTL: 3600 });
          okIds.push(s.id);
        } catch (e) {
          const code = (e as { statusCode?: number })?.statusCode;
          const prev = Number((s as { fail_count?: number }).fail_count ?? 0);
          if (code === 404 || code === 410 || code === 401 || code === 403 || prev + 1 >= MAX_FAILS) expired.push(s.id);
          else failedIds.push({ id: s.id, n: prev + 1 });
          failures.push({ status: code, body: String((e as { body?: string })?.body ?? e).slice(0, 200) });
        }
      }));
      let devices: { sent: number; removed: number; skipped: string } | null = null;
      try {
        devices = await sendToDevices(admin, n, safeUrl(n.link));
      } catch (e) { console.warn('dispatch: device push failed', String(e)); }
      try {
        if (expired.length) await admin.from('push_subscriptions').delete().in('id', expired);
        if (okIds.length) await admin.from('push_subscriptions').update({ fail_count: 0 }).in('id', okIds);
        for (const f of failedIds) await admin.from('push_subscriptions').update({ fail_count: f.n }).eq('id', f.id);
      } catch (e) { console.warn('dispatch: cleanup failed', String(e)); }
      console.log('dispatch result', JSON.stringify({ user: n.user_id, subs: subs.length, sent: okIds.length, removed: expired.length, failures, devices }));
    };
    // Respond right away; keep sending in the background so pg_net never times out.
    // deno-lint-ignore no-explicit-any
    const rt = (globalThis as any).EdgeRuntime;
    if (rt?.waitUntil) { rt.waitUntil(work()); return json({ accepted: true, subscriptions: subs.length }, 202); }
    await work();
    return json({ ok: true, subscriptions: subs.length });
  } catch (e) {
    console.error(e);
    return json({ error: String(e) }, 500);
  }
});
