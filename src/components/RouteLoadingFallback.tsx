import React from 'react';
import { RefreshCw } from 'lucide-react';
import PageSkeleton from './PageSkeleton';

// What a route shows while its code is on its way.
//
// The skeleton alone is not a settled state. Measured on the live site with a browser that had never
// fetched the site before, Explore stayed on it for 59 s before rendering at 67 s, because it pulls
// eleven chunks before its first paint and each of them took 12-18 s on that connection. A visitor
// on a cold phone has no way to tell that apart from a page that has died, and no way to act.
//
// So after a normal wait the skeleton gains one honest line and a button. The line does not claim
// anything failed, because nothing has: the route is still loading and still replaces this the moment
// its chunks land. The button asks for the code again for real - the caller drops the routes' cached
// imports and remounts the screen - so it is not a button that re-renders the same stuck skeleton.
export const SLOW_ROUTE_NOTICE_MS = 12_000;

interface RouteLoadingFallbackProps {
  lang?: 'ar' | 'en';
  /** Re-imports the route's code. Without it the notice is a line of text with no action. */
  onRetry?: () => void;
}

export default function RouteLoadingFallback({ lang = 'ar', onRetry }: RouteLoadingFallbackProps) {
  const [slow, setSlow] = React.useState(false);
  const isAr = lang === 'ar';

  React.useEffect(() => {
    const timer = setTimeout(() => setSlow(true), SLOW_ROUTE_NOTICE_MS);
    return () => clearTimeout(timer);
  }, []);

  return (
    <div>
      <PageSkeleton lang={lang} />
      {slow && (
        <section role="status" aria-live="polite" className="mx-auto -mt-4 mb-10 flex max-w-md flex-col items-center gap-3 px-6 text-center">
          <p className="text-sm font-bold text-slate-600 dark:text-slate-300">
            {isAr
              ? 'الصفحة بتاخد وقت أطول من المعتاد، ولسه بنحمّلها. لو مش ظهرت، جرّب تحمّلها تاني.'
              : 'This page is taking longer than usual and is still loading. If it does not appear, try loading it again.'}
          </p>
          {onRetry && (
            <button
              type="button"
              onClick={onRetry}
              className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-slate-300 px-4 py-2.5 text-sm font-bold text-slate-700 transition-colors hover:bg-slate-100 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800"
            >
              <RefreshCw className="h-4 w-4" aria-hidden="true" />
              {isAr ? 'إعادة المحاولة' : 'Try again'}
            </button>
          )}
        </section>
      )}
    </div>
  );
}
