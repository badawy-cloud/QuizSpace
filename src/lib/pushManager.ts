import { savePushSubscription, removeCurrentDevicePushSubscription } from './db';

const PRIMARY_PUSH_HOST = 'www.quiz-space.live';
/** Old QuizSpace web origins (pages.dev, dashboard.*) must not hold their own push subscription, or the device gets every message once per origin. */
function isLegacyQuizSpaceOrigin(): boolean {
  const host = typeof location !== 'undefined' ? location.hostname : '';
  return host !== PRIMARY_PUSH_HOST && /quiz-space/.test(host);
}
import { PUSH_DISPATCH_FUNCTION_CANDIDATES } from './pushConfig';
import { registerQuizSpaceServiceWorker } from './serviceWorker';

export async function registerPushNotifications(userId: string): Promise<'granted' | 'denied' | 'default'> {
  if (typeof window === 'undefined' || !('serviceWorker' in navigator) || !('Notification' in window)) {
    return 'default';
  }

  if (isLegacyQuizSpaceOrigin()) {
    await removeCurrentDevicePushSubscription();
    return 'default';
  }

  try {
    const registration = await registerQuizSpaceServiceWorker();
    if (!registration) return 'default';

    // Android Capacitor WebView may not expose the browser Notification
    // constructor. Use the guarded window property only after the feature
    // detection above; never reference the global name directly.
    let permission = window.Notification?.permission || 'default';

    if (permission === 'default' && window.Notification) {
      permission = await window.Notification.requestPermission();
    }

    if (permission === 'granted') {
      try {
        // Prefer the key the server actually sends with, so build-time and secret keys can't drift.
        const vapidKey = (await fetchServerVapidKey()) || (import.meta as any).env?.VITE_VAPID_PUBLIC_KEY || localStorage.getItem('quiz_vapid_public_key') || '';
        if (!vapidKey) {
          console.warn('Push permission granted, but VAPID public key is not configured.');
          localStorage.setItem('push_permission', permission);
          return permission;
        }
        const keyArray = urlBase64ToUint8Array(vapidKey);
        let existingSubscription = await registration.pushManager.getSubscription();
        // A subscription created with a different VAPID key can never receive our pushes.
        const currentKey = existingSubscription?.options?.applicationServerKey;
        if (existingSubscription && currentKey) {
          const have = Array.from(new Uint8Array(currentKey)).join(',');
          const want = Array.from(keyArray).join(',');
          if (have !== want) {
            await existingSubscription.unsubscribe().catch(() => false);
            existingSubscription = null;
          }
        }
        const subscription = existingSubscription || await registration.pushManager.subscribe({
          userVisibleOnly: true,
          applicationServerKey: keyArray as any,
        });

        // Device-level history belongs to one account only.
        if (localStorage.getItem('quizspace_push_history_owner') !== userId) {
          localStorage.removeItem('quizspace_push_notification_history');
          localStorage.setItem('quizspace_push_history_owner', userId);
        }
        const subJson = subscription.toJSON();
        if (subJson) {
          localStorage.setItem(`push_sub_${userId}`, JSON.stringify(subJson));
          await savePushSubscription(userId, subJson);
        }
      } catch (subError) {
        console.warn('Push subscription failed:', subError);
      }
    }

    localStorage.setItem('push_permission', permission);
    return permission;
  } catch (err) {
    console.warn('Push registration failed:', err);
    return 'default';
  }
}

function urlBase64ToUint8Array(base64String: string): Uint8Array {
  const padding = '='.repeat((4 - (base64String.length % 4)) % 4);
  const base64 = (base64String + padding).replace(/-/g, '+').replace(/_/g, '/');
  const raw = atob(base64);
  return Uint8Array.from(raw, (char) => char.charCodeAt(0));
}

async function fetchServerVapidKey(): Promise<string> {
  const base = (import.meta as any).env?.VITE_SUPABASE_URL as string | undefined;
  if (!base) return '';
  for (const slug of PUSH_DISPATCH_FUNCTION_CANDIDATES) {
    try {
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), 5000);
      const res = await fetch(`${base}/functions/v1/${slug}`, {
        method: 'GET',
        headers: { apikey: (import.meta as any).env?.VITE_SUPABASE_ANON_KEY || '' },
        signal: ctrl.signal,
      });
      clearTimeout(timer);
      if (!res.ok) continue; // 404 etc.: try the next slug, then fall back to the build key
      const data = await res.json();
      const key = typeof data?.publicKey === 'string' ? data.publicKey.trim() : '';
      if (key) return key;
    } catch {
      // try next slug
    }
  }
  return '';
}
