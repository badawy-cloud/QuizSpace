import { StrictMode } from 'react';
import { App as CapacitorApp } from '@capacitor/app';
import { Capacitor } from '@capacitor/core';
import { createRoot } from 'react-dom/client';
import { installChunkReloadHandler } from './lib/chunkReload';
import { startBuildWatcher } from './lib/buildVersion';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { AuthProvider } from './context/AuthContext.tsx';
import { ThemeProvider } from './context/ThemeContext';
import { LocaleProvider } from './context/LocaleContext';
import App from './App.tsx';
import { recordPushNotificationOpen } from './lib/db';
import { supabase } from './lib/supabaseClient';
import { ServiceWorkerUpdatePrompt } from './components/ServiceWorkerUpdatePrompt.tsx';
import { NativeAppUpdatePrompt } from './components/NativeAppUpdatePrompt.tsx';
import { AppRuntimeBoundary } from './components/AppRuntimeBoundary.tsx';
import './index.css';
import { installMediaProtection } from './lib/mediaProtection';
import { queryRetryDelayMs, shouldRetryQuery } from './lib/queryRetry';

async function completeNativeAuthCallback(rawUrl: string) {
  try {
    const callbackUrl = new URL(rawUrl);
    const trustedHosts = new Set(['quiz-space.live', 'www.quiz-space.live', 'quiz-space-app.pages.dev', 'quiz-space-share.pages.dev']);
    if (trustedHosts.has(callbackUrl.hostname.toLowerCase())) {
      const hashQuiz = callbackUrl.hash.match(/^#\/?quiz\/([A-Za-z0-9_-]{1,256})/i)?.[1];
      const sharedQuiz = callbackUrl.hostname.toLowerCase() === 'quiz-space-share.pages.dev'
        ? callbackUrl.searchParams.get('quiz')
        : null;
      const quizId = hashQuiz || (sharedQuiz && /^[A-Za-z0-9_-]{1,256}$/.test(sharedQuiz) ? sharedQuiz : null);
      if (quizId) {
        window.history.pushState(null, '', `/quiz/${encodeURIComponent(quizId)}`);
        return;
      }
    }

    const code = callbackUrl.searchParams.get('code');
    if (code) {
      const { error } = await supabase.auth.exchangeCodeForSession(code);
      if (error) throw error;
    } else {
      const hash = callbackUrl.hash.replace(/^#/, '');
      const params = new URLSearchParams(hash);
      const accessToken = params.get('access_token');
      const refreshToken = params.get('refresh_token');
      if (accessToken && refreshToken) {
        const { error } = await supabase.auth.setSession({ access_token: accessToken, refresh_token: refreshToken });
        if (error) throw error;
      }
    }
    window.history.pushState(null, '', '/');
  } catch (error) {
    console.error('Native auth callback could not be completed', error instanceof Error ? error.message : 'unknown');
  }
}

if (Capacitor.isNativePlatform()) {
  void CapacitorApp.addListener('appUrlOpen', ({ url }) => completeNativeAuthCallback(url));
  void CapacitorApp.getLaunchUrl().then((launch) => {
    if (launch?.url) return completeNativeAuthCallback(launch.url);
    return undefined;
  });
}

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      // Data fetched with React Query is reused for 60 s (no refetch on every focus or remount) and refreshed in the background after that.
      staleTime: 60_000,
      refetchOnWindowFocus: true,
      // One retry, and none for an answer that will not change by asking again. The library default
      // is three, which on a polling query is four attempts a minute for the same failure, and each
      // attempt of a heavy read costs the database its disk before it gives up.
      retry: shouldRetryQuery,
      retryDelay: queryRetryDelayMs,
    },
  },
});


const pushQuery = window.location.search.slice(1) || window.location.hash.split('?')[1] || '';
const pushEventId = new URLSearchParams(pushQuery).get('pushEventId');
if (pushEventId) void recordPushNotificationOpen(pushEventId);

installMediaProtection();
installChunkReloadHandler();
// A tab left open across a deploy moves to the new build by itself instead of breaking on a dead chunk.
startBuildWatcher();

const appRoot = createRoot(document.getElementById('root')!);
appRoot.render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <ThemeProvider>
          <LocaleProvider>
            <AppRuntimeBoundary>
              <App />
              <ServiceWorkerUpdatePrompt />
              <NativeAppUpdatePrompt />
            </AppRuntimeBoundary>
          </LocaleProvider>
        </ThemeProvider>
      </AuthProvider>
    </QueryClientProvider>
  </StrictMode>,
);

// The inline guard in index.html reloads once when the entry chunk is gone; a booted app tells it
// to stand down so the watchdog never fires on a page that is already running.
(window as unknown as { __qsBooted?: () => void }).__qsBooted?.();
