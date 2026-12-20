import React from 'react';
import { Minus, Wifi, WifiOff } from 'lucide-react';
import { isOnline, startOfflineSync, subscribePendingOffline } from '../lib/offlineQueue';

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
  const [folded, setFolded] = React.useState(false);
  const [showBackOnline, setShowBackOnline] = React.useState(false);

  React.useEffect(() => {
    startOfflineSync();
    const goOnline = () => {
      setOnline(true);
      setShowBackOnline(true);
    };
    const goOffline = () => {
      setOnline(false);
      setFolded(false);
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

  return (
    <div
      className="pointer-events-none fixed inset-x-0 bottom-24 z-[9998] flex justify-center px-4 md:bottom-6"
      dir={ar ? 'rtl' : 'ltr'}
      role="status"
      aria-live="polite"
    >
      {offline && folded ? (
        <button
          type="button"
          onClick={() => setFolded(false)}
          className="pointer-events-auto flex items-center gap-2 rounded-full border border-amber-500/60 bg-stone-900 px-3.5 py-2 text-xs font-bold text-amber-50 shadow-[0_4px_0_rgba(0,0,0,0.35)]"
          aria-label={ar ? 'بدون اتصال — اضغط لعرض التفاصيل' : 'Offline — tap for details'}
        >
          <WifiOff className="h-4 w-4 text-amber-400" aria-hidden />
          {ar ? 'بدون اتصال' : 'Offline'}
          {pending > 0 ? <span className="rounded-full bg-amber-500 px-1.5 text-[11px] font-black text-stone-950">{pending}</span> : null}
        </button>
      ) : (
        <div className="pointer-events-auto flex max-w-xl items-center gap-3 rounded-2xl border border-amber-500/60 bg-stone-900 px-4 py-3 shadow-[0_4px_0_rgba(0,0,0,0.35)]">
          {offline ? (
            <WifiOff className="h-5 w-5 shrink-0 text-amber-400" aria-hidden />
          ) : (
            <Wifi className="h-5 w-5 shrink-0 text-amber-400" aria-hidden />
          )}
          <p className="text-[13px] font-semibold leading-6 text-amber-50">{message}</p>
          {offline ? (
            <button
              type="button"
              onClick={() => setFolded(true)}
              className="shrink-0 rounded-full p-1.5 text-amber-50/80 transition hover:bg-white/10 hover:text-amber-50"
              aria-label={ar ? 'تصغير التنبيه' : 'Minimize notice'}
              title={ar ? 'تصغير التنبيه' : 'Minimize notice'}
            >
              <Minus className="h-4 w-4" aria-hidden />
            </button>
          ) : null}
        </div>
      )}
    </div>
  );
}
