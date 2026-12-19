import React from 'react';
import { AlertTriangle } from 'lucide-react';
import CosmicLoader from '../components/CosmicLoader';
import SupportContactLinks from '../components/SupportContactLinks';
import { hardReload, isChunkLoadError } from '../lib/chunkReload';
import { MAX_IMPORT_ATTEMPTS, isRouteLoadFailure, recoverRouteLoad } from '../lib/routeLoadRecovery';
import { loadChunkWithRecovery, requireLoadedModule } from '../lib/lazyChunk';
import { translations } from '../lib/i18n';

// One screen's worth of code that failed to load, and the screen a person sees when it does.
//
// This lives apart from AppRoutes so the recovery can be exercised on its own: the boundary, its
// buttons and the import behind a route are the part that has to keep working when everything else
// on the page is broken.

// Routes and component-level lazy loads share one recovery path: a chunk that will not load moves
// the page to the deployed build once, and only a failure that survives that shows the screen.
//
// The import is created per route key and kept for the life of the module.
//
// It was created per mount for a while, memoized inside the component that renders it. That cannot
// work: a `React.lazy` suspends on its first render, and the component that renders it is the one
// that suspends, so it never commits, so React throws its hooks state away. Every retry mounted it
// fresh, the memo had nothing cached, a brand new lazy was created, and that new lazy suspended
// again. The route could never commit and the Suspense boundary around it showed its skeleton for
// the life of the tab, on every screen in the app.
//
// Holding the lazy here gives the retry the same lazy back on its second render, whose payload has
// resolved by then, so the route commits. "Try again" still asks the server again: it drops the
// entry with resetLazyRoutes(), so the remount behind the button builds a genuinely new import
// instead of re-throwing the rejection React cached on the old one.
const routeResetters = new Set<() => void>();

/** Forget the imported routes, so the next mount imports them from the server again. */
export function resetLazyRoutes(): void {
  routeResetters.forEach((reset) => reset());
}

export function lazyWithRetry<T extends React.ComponentType<any>>(loader: () => Promise<{ default: T }>, routeKey: string) {
  // One lazy per route, held for the life of the module rather than per mount. The state belongs to
  // this wrapper (one is created per route at module scope), not to a render of it.
  let cached: React.ComponentType<any> | null = null;
  const reset = () => { cached = null; };
  routeResetters.add(reset);

  function LazyRoute(props: React.ComponentProps<T>) {
    if (!cached) {
      cached = React.lazy(() =>
        loadChunkWithRecovery(loader, routeKey).then((loaded) => requireLoadedModule(loaded, routeKey)),
      );
    }
    return React.createElement(cached, props as any);
  }
  LazyRoute.displayName = `LazyRoute(${routeKey})`;
  return LazyRoute;
}

type RouteBoundaryState = { hasError: boolean; kind: 'build' | 'unexpected'; code: string; attempt: number; reloading: boolean };
type RouteBoundaryProps = React.PropsWithChildren<{ lang: 'ar' | 'en'; resetKey?: string; onGoHome?: () => void }>;

export class LazyRouteErrorBoundary extends React.Component<RouteBoundaryProps, RouteBoundaryState> {
  state: RouteBoundaryState = { hasError: false, kind: 'unexpected', code: '', attempt: 0, reloading: false };
  private mounted = false;

  componentDidMount() {
    this.mounted = true;
  }

  componentWillUnmount() {
    this.mounted = false;
  }

  static getDerivedStateFromError(error: unknown): Partial<RouteBoundaryState> {
    const raw = typeof error === 'string' ? error : (error as { message?: string } | null)?.message || '';
    return {
      hasError: true,
      kind: isRouteLoadFailure(error) ? 'build' : 'unexpected',
      code: raw.replace(/\s+/g, ' ').slice(0, 120) || 'UNKNOWN_ERROR',
      // A chunk that would not load is not a fault in the page: it is a tab that is one deploy
      // behind. The page is on its way to the deployed build, so hold a loading state instead of
      // showing the error card while that happens.
      reloading: isChunkLoadError(error),
    };
  }

  componentDidCatch(error: unknown, info: React.ErrorInfo) {
    console.error('[QuizSpace] route render failed', error, info.componentStack);
    // The message is kept for whoever reads a report, never shown as the page's explanation.
    try {
      const raw = typeof error === 'string' ? error : (error as { message?: string } | null)?.message || '';
      window.localStorage.setItem('quizspace_last_route_error', JSON.stringify({ code: raw.slice(0, 180), at: new Date().toISOString() }));
    } catch {
      // Diagnostics must never create a second failure.
    }
    // Covers the lazy loads this boundary did not wrap itself, such as a component-level import.
    // A render fault on a page that is running an older build than the server serves is the same
    // stale build seen from inside the app ("reading 'default' of undefined"), so this asks the
    // recovery in both cases: it only reloads into a build the server actually serves, and only
    // while this tab has a reload to spend. When it cannot, the screen is the honest answer and the
    // loading state stops so the card can show.
    const chunkError = isChunkLoadError(error);
    if (!chunkError) this.setState({ reloading: true });
    void recoverRouteLoad(MAX_IMPORT_ATTEMPTS, { isChunkError: chunkError }).then(recovery => {
      if (this.mounted && recovery === 'give-up') this.setState({ reloading: false });
    });
  }

  componentDidUpdate(prevProps: Readonly<RouteBoundaryProps>) {
    // Moving to another screen is itself a retry: never keep an error card over the new screen.
    if (this.state.hasError && prevProps.resetKey !== this.props.resetKey) {
      this.setState(state => ({ hasError: false, code: '', reloading: false, attempt: state.attempt + 1 }));
    }
  }

  private retry = () => {
    if (this.state.reloading) return;
    // Trying again asks the server again: the routes' cached imports are dropped first, so the
    // remount below builds a new one and this is not the cached rejection the old button re-threw.
    // When the server has a newer build, the tab moves to it instead, because that is what actually
    // fixes a chunk left behind by a deploy.
    resetLazyRoutes();
    this.setState({ hasError: false, code: '', reloading: true });
    void recoverRouteLoad(MAX_IMPORT_ATTEMPTS, { isChunkError: false }).then(recovery => {
      if (!this.mounted) return;
      if (recovery === 'reload-new-build' || recovery === 'hard-reload') return;
      this.setState(state => ({ hasError: false, code: '', reloading: false, attempt: state.attempt + 1 }));
    });
  };

  render() {
    if (!this.state.hasError) {
      // The attempt key remounts the screen, so "try again" really re-runs the route.
      return <React.Fragment key={this.state.attempt}>{this.props.children}</React.Fragment>;
    }

    const isAr = this.props.lang === 'ar';

    // The code for this screen is being fetched from the build the server serves now. Saying
    // "something went wrong" over a reload that is already happening is what confused people.
    if (this.state.reloading) {
      return (
        <section className="mx-auto flex min-h-[60vh] max-w-md flex-col items-center justify-center px-6 text-center" role="status" aria-live="polite">
          <CosmicLoader />
          <p className="mt-4 text-sm font-bold text-slate-600 dark:text-slate-300">{translations[this.props.lang].loadingLatestVersion}</p>
        </section>
      );
    }

    // The code for this screen could not be fetched at all: the tab is on a build the server no longer
    // serves, or the connection dropped mid-download. A reload is the real answer here.
    if (this.state.kind === 'build') {
      return (
        <section className="mx-auto flex min-h-[60vh] max-w-md flex-col items-center justify-center px-6 text-center" role="alert">
          <div className="mb-4 flex h-14 w-14 items-center justify-center rounded-2xl bg-amber-500/15 text-amber-500"><AlertTriangle className="h-7 w-7" /></div>
          <h2 className="text-xl font-black text-slate-900 dark:text-white">{isAr ? 'تعذر فتح هذه الصفحة' : 'This page could not be opened'}</h2>
          <p className="mt-2 text-sm leading-6 text-slate-600 dark:text-slate-300">{isAr ? 'لم يتم تحميل كود هذه الصفحة، غالباً بعد تحديث المنصة أو بسبب انقطاع الاتصال. أعد التحميل للحصول على الإصدار الأحدث.' : 'The code for this page did not load, usually after a platform update or a dropped connection. Reload to get the latest version.'}</p>
          <button type="button" onClick={() => { void hardReload(); }} className="mt-6 min-h-11 rounded-xl bg-orange-600 px-5 py-2.5 text-sm font-bold text-white transition-colors hover:bg-orange-500">{isAr ? 'إعادة التحميل' : 'Reload page'}</button>
          <p className="mt-6 text-xs font-bold text-slate-500 dark:text-slate-400">{isAr ? 'ولو استمرت المشكلة، إحنا موجودين:' : 'If it keeps happening, reach us:'}</p>
          <SupportContactLinks lang={this.props.lang} className="mt-2" />
        </section>
      );
    }

    // A fault in the page itself. The raw JavaScript message is not shown: it tells the person nothing
    // they can act on. It still reaches the console and localStorage for whoever looks at the report.
    return (
      <section className="mx-auto flex min-h-[60vh] max-w-md flex-col items-center justify-center px-6 text-center" role="alert">
        <div className="mb-4 flex h-14 w-14 items-center justify-center rounded-2xl bg-amber-500/15 text-amber-500"><AlertTriangle className="h-7 w-7" /></div>
        <h2 className="text-xl font-black text-slate-900 dark:text-white">{isAr ? 'حدث خطأ غير متوقع في هذه الصفحة' : 'Something went wrong on this page'}</h2>
        <p className="mt-2 text-sm leading-6 text-slate-600 dark:text-slate-300">{isAr ? 'جرّب إعادة المحاولة، ولو تكرر الخطأ كلّمنا على واتساب أو ابعتلنا إيميل وهنشوف المشكلة معاك.' : 'Try again, and if it keeps happening message us on WhatsApp or email us and we will look into it with you.'}</p>
        <div className="mt-6 flex flex-wrap items-center justify-center gap-3">
          <button type="button" onClick={this.retry} className="min-h-11 rounded-xl bg-orange-600 px-5 py-2.5 text-sm font-bold text-white transition-colors hover:bg-orange-500">{isAr ? 'إعادة المحاولة' : 'Try again'}</button>
          {this.props.onGoHome && (
            <button type="button" onClick={this.props.onGoHome} className="min-h-11 rounded-xl border border-slate-300 px-5 py-2.5 text-sm font-bold text-slate-700 transition-colors hover:bg-slate-100 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800">{isAr ? 'العودة للرئيسية' : 'Back to home'}</button>
          )}
        </div>
        <SupportContactLinks lang={this.props.lang} className="mt-4" />
      </section>
    );
  }
}

