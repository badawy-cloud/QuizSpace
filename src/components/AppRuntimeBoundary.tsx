import { Component, type ErrorInfo, type ReactNode } from 'react';
import { MAX_IMPORT_ATTEMPTS, recoverRouteLoad } from '../lib/routeLoadRecovery';
import SupportContactLinks from './SupportContactLinks';
import { hardReload } from '../lib/chunkReload';

type Props = { children: ReactNode; lang?: 'ar' | 'en' };
type State = { hasError: boolean; errorMessage: string };

function safeRuntimeErrorCode(message: string): string {
  const normalized = message.trim().replace(/\s+/g, ' ').slice(0, 180);
  return normalized || 'UNKNOWN_RUNTIME_ERROR';
}

export class AppRuntimeBoundary extends Component<Props, State> {
  state: State = { hasError: false, errorMessage: '' };

  static getDerivedStateFromError(error: Error): State {
    return { hasError: true, errorMessage: safeRuntimeErrorCode(error?.message || '') };
  }

  componentDidCatch(error: Error, info: ErrorInfo) {
    const errorCode = safeRuntimeErrorCode(error?.message || '');
    try {
      window.localStorage.setItem('quizspace_last_runtime_error', JSON.stringify({ errorCode, at: new Date().toISOString() }));
    } catch {
      // Diagnostics must never create a second runtime failure.
    }
    console.error('QuizSpace runtime error', errorCode, info.componentStack);
    // The same stale-build case the route boundary handles, one level up: a page running an older
    // build than the server serves can crash anywhere, not only inside a route. The recovery only
    // reloads into a build the server actually serves and only while this tab has a reload to
    // spend, so a real crash still ends on this screen with its code.
    void recoverRouteLoad(MAX_IMPORT_ATTEMPTS, { isChunkError: false });
  }

  private retry = () => {
    // A reload is the real retry at this level: it fetches the code and the data again, instead of
    // re-rendering the same crash into the same screen. Dropping the cached build first is what makes
    // it work when a stale chunk caused the crash.
    void hardReload();
  };

  render() {
    if (!this.state.hasError) return this.props.children;

    const isAr = (this.props.lang || 'ar') === 'ar';
    // Theme-aware, and no raw JavaScript on screen: the message is kept in localStorage and the
    // console for whoever looks at a report, and the person gets a next step they can take, including
    // two ways to reach a human that do not depend on this app rendering anything.
    return (
      <main dir={isAr ? 'rtl' : 'ltr'} className="min-h-[100dvh] w-full bg-white px-6 py-10 text-slate-900 dark:bg-[#080d1c] dark:text-slate-100" style={{ fontFamily: 'Cairo, sans-serif' }}>
        <section className="mx-auto flex min-h-[70vh] max-w-md flex-col items-center justify-center text-center" role="alert">
          <h1 className="text-2xl font-black">{isAr ? 'حصل عطل مؤقت' : 'Something went wrong'}</h1>
          <p className="mt-3 text-sm leading-7 text-slate-600 dark:text-slate-300">
            {isAr
              ? 'الصفحة وقعت وهي بتحاول تجهّز نفسها. اضغط إعادة المحاولة، وتأكد إن الإنترنت شغال. ولو استمر العطل كلّمنا على واتساب أو ابعتلنا إيميل.'
              : 'The page stopped while it was setting itself up. Try again, and check your connection. If it keeps happening, message us on WhatsApp or email us.'}
          </p>
          <button
            type="button"
            onClick={this.retry}
            className="mt-6 min-h-12 rounded-2xl bg-[#6d5dfc] px-6 py-3 text-base font-bold text-white transition-colors hover:bg-[#5b4ce0]"
          >
            {isAr ? 'إعادة المحاولة' : 'Try again'}
          </button>
          <SupportContactLinks lang={isAr ? 'ar' : 'en'} className="mt-5" />
        </section>
      </main>
    );
  }
}
