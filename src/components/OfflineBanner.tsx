import React from 'react';
import { Wifi, WifiOff } from 'lucide-react';
import { isOnline, startOfflineSync, subscribePendingOffline } from '../lib/offlineQueue';
// Registers the housekeeping outbox handlers (notifications, bookmarks,
// preferences) before the first flush of the visit.
import '../lib/syncHandlers';

/**
 * The offline notice that rides over every page without blocking any of
 * them: «أنت تتجول بدون اتصال بالإنترنت — لن يُحفظ أي شيء على الموقع
 * إلا عند عودة الاتصال». It folds down to a small persistent pill,
 * says how many results are waiting in this browser to sync, and
 * confirms once when the connection returns. Mounting it also starts
 * the outbox watcher, so a previous visit's results sync on arrival.
 */
export default function OfflineBanner({ lang }: { lang: 'ar' | 'en' }) {
  const ar = lang === 'ar';
  const [online, setOnline] = React.useState<boolean>(() => isOnline());
  const [pending, setPending] = React.useState(0);
  const [showBackOnline, setShowBackOnline] = React.useState(false);

  React.useEffect(() => {
    startOfflineSync();
    const goOnline = () => {
      setOnline(true);
      setShowBackOnline(true);
    };
    const goOffline = () => {
      setOnline(false);
      setShowBackOnline(false);
    };
    window.addEventListener('online', goOnline);
    window.addEventListener('offline', goOffline);
    const unsubscribe = subscribePendingOffline(setPending);
    return () => {
      window.removeEventListener('online', goOnline);
      window.removeEventListener('offline', goOffline);
      unsubscribe();
    };
  }, []);

  React.useEffect(() => {
    if (!showBackOnline) return;
    const timer = window.setTimeout(() => setShowBackOnline(false), 4000);
    return () => window.clearTimeout(timer);
  }, [showBackOnline]);

  const offline = !online;
  if (!offline && !showBackOnline) return null;

  const message = offline
    ? ar
      ? `أنت تتجول بدون اتصال بالإنترنت — لن يُحفظ أي شيء على الموقع إلا عند عودة الاتصال.${pending > 0 ? ` عندك ${pending} نتيجة محفوظة على الجهاز وهتتزامن تلقائيًا.` : ''}`
      : `You're browsing offline — nothing will be saved to the site until the connection returns.${pending > 0 ? ` ${pending} result${pending === 1 ? '' : 's'} saved on this device will sync automatically.` : ''}`
    : ar
      ? 'رجع الاتصال بالإنترنت — بنزامن نتائجك المحفوظة على الجهاز.'
      : "You're back online — syncing your saved results.";

  // Icon only, pinned at the top (Youssef, Dec 28): the old bottom
  // banner covered content underneath it. Full text lives in the
  // tooltip / accessible label.
  return (
    <div
      className="pointer-events-none fixed start-3 top-3 z-[9998]"
      dir={ar ? 'rtl' : 'ltr'}
      role="status"
      aria-live="polite"
    >
      <span
        className="pointer-events-auto relative flex h-9 w-9 items-center justify-center rounded-full border border-amber-500/60 bg-stone-900 shadow-[0_3px_0_rgba(0,0,0,0.35)]"
        title={message}
        aria-label={message}
      >
        {offline ? (
          <WifiOff className="h-4.5 w-4.5 text-amber-400" aria-hidden />
        ) : (
          <Wifi className="h-4.5 w-4.5 animate-pulse text-amber-400" aria-hidden />
        )}
        {pending > 0 ? (
          <span className="absolute -end-1 -top-1 rounded-full bg-amber-500 px-1 text-[10px] font-black leading-4 text-stone-950">{pending}</span>
        ) : null}
      </span>
    </div>
  );
}
