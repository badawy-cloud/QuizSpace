import { useCommandPaletteShortcut, useXpRefresh } from './hooks/useAppGlobalListeners';
import { markNavSeen } from './lib/navUnread';
import { clearLocalSession, ownsCachedClassroom } from './lib/appSession';
import CosmicLoader from "./components/CosmicLoader";
import BootstrapErrorScreen from "./components/BootstrapErrorScreen";
import { hardReload } from "./lib/chunkReload";
/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import React from 'react';
import { useSearchParams } from './hooks/useSearchParams';
import { Quiz, UserStats, getUserRoleAndPlan } from './types';
import { AVATAR_PRESETS, getDefaultAvatar, resolveProfileImageUrl } from './constants/profileAssets';
import { supabase } from './lib/supabaseClient';
import Header from './components/Header';
import Sidebar from './components/Sidebar';
import { playChimeSound } from './lib/chime';
import ShareModal from './components/ShareModal';
import OnboardingTour from './components/OnboardingTour';
import { GuideEntry } from './components/guide/GuideEntry';
import { OfferPopup } from './components/OfferPopup';
import { PublicOffer, getPublishedOffers, getSeenOfferIds, markOfferSeen, pickUnseenOffer } from './lib/offers';
import { runWhenIdle } from './lib/runWhenIdle';
import WelcomeAuthOverlay from './components/WelcomeAuthOverlay';
import PopupBlockedModal from './components/PopupBlockedModal';
import NetworkFailedModal from './components/NetworkFailedModal';
import OfflineBanner from './components/OfflineBanner';
import { PostRegisterOnboardingModal } from './components/PostRegisterOnboardingModal';
import OverlayPortal from './components/OverlayPortal';
import DailyQuizCard from './components/DailyQuizCard';
import {ToastHost, showAppMessage} from './components/Toast';
import { SecurityApprovalPrompt } from './components/SecurityGate';
import CommandPalette from './components/CommandPalette';
import { PremiumCursor } from './components/PremiumCursor';
import ProcessingCenterBanner from './components/ProcessingCenterBanner';
import { Star, Edit, Compass, Info, XCircle, Award, Volume2, Globe, Bell, AlertTriangle, ExternalLink, User, Bot, Zap, MessageCircle } from 'lucide-react';

import { clearCachedProfileStats, removeCurrentDevicePushSubscription, resetAdminNotificationCache, saveUserProfile, deleteQuiz, getUserProfileStats, getRecentCompletions, getPlatformSettings, prefetchPlayerQuiz } from './lib/db';
import { playNotificationSound } from './lib/sound';
import { translations } from './lib/i18n';
import { getApiUrl } from './lib/origin';
import { lazyWithChunkRecovery } from './lib/lazyChunk';

// Two components the shell draws only on an event, never on first paint: the sign-in dialog and the
// reward reveal. Both carry real weight, and neither can appear before the first question, so they
// load on their own chunk when the event happens.
const AuthModal = lazyWithChunkRecovery(
  () => import('./components/AuthModal').then(m => ({ default: m.AuthModal })),
  'auth-modal',
);
const LoginPage = lazyWithChunkRecovery(
  () => import('./pages/Login').then(m => ({ default: m.default })),
  'login-page',
);
const DailyBoxReveal = lazyWithChunkRecovery(
  () => import('./components/rewards/DailyBoxReveal').then(m => ({ default: m.DailyBoxReveal })),
  'daily-box-reveal',
);
import { generateCoolStudentName } from './lib/nameGenerator';
import { getOrCreateGuestIdentity } from './lib/guestIdentity';
import { startWebVitalsReporting } from './lib/performanceTelemetry';
import { getOnboardingTourStorageKey, shouldShowOnboardingTour } from './lib/onboardingState';
import { useAuth } from './context/AuthContext';
import { useTheme } from './context/ThemeContext';
import { useLocale } from './context/LocaleContext';
import { useAppBootstrap, useQuizCatalog } from './hooks/useAppBootstrap';
import { useAuthBootstrap } from './hooks/useAuthBootstrap';
import { useNotificationsRealtime } from './hooks/useNotificationsRealtime';
import { useAppUiEffects } from './hooks/useAppUiEffects';
import { useAdminPaymentAlerts } from './hooks/useAdminPaymentAlerts';
import { AdminPaymentNotificationToast } from './components/AdminPaymentNotificationToast';

import { useSessionPulse } from './hooks/useSessionPulse';
import AppRoutes from './app/AppRoutes';
import AppShell from './app/AppShell';
import AppFeedback from './components/feedback/AppFeedback';
import ShaderSweep, { type ShaderSweepHandle } from './components/motion/ShaderSweep';
import { DailyBoxWidget, type DailyBoxOpenPayload } from './components/rewards/DailyBoxWidget';
import SEO from './components/SEO';
import { decideTabAccess } from './lib/tabAccess';
import { hasWhiteboardAccess } from './lib/whiteboard/access';
import { useDelayedUnmount } from './hooks/useDelayedUnmount';
import { resolveAppBasePath, resolveActiveTab, resolveActiveQuizId, resolveUrlProfileId, resolveOfferSlug, usesSharedFrameTab, readLocationParams, KNOWN_TABS, canonicalPathForTab } from './lib/appRoute';

function normalizeUserPhoto(value: unknown): string | null {
  const raw = String(value || '').trim();
  return raw ? resolveProfileImageUrl(raw) : null;
}


// A navigation must never end in a bare "?", which happens whenever the query is
// empty: "#/dashboard/landing?" is what a student sees after finishing a quiz.
function withQuery(path: string, params: URLSearchParams): string {
  const query = params.toString();
  return query ? `${path}?${query}` : path;
}

export default function App() {
  const mainContainerRef = React.useRef<HTMLElement>(null);

  const authContext = useAuth();
  // The app's page-level sweep (theme change, whiteboard entry); null until the overlay mounts.
  const sweepRef = React.useRef<ShaderSweepHandle>(null);
  const { darkMode, setDarkMode: applyDarkMode, colorTheme, setColorTheme } = useTheme();
  // The theme flips under the sweep, never before it: the member sees the new colours revealed.
  // Kept in a ref so a second tap inside the same sweep still computes from the value it just set.
  const darkModeRef = React.useRef(darkMode);
  React.useEffect(() => {
    darkModeRef.current = darkMode;
  }, [darkMode]);
  const setDarkMode = React.useCallback(
    (next: boolean | ((previous: boolean) => boolean)) => {
      const target = typeof next === 'function' ? next(darkModeRef.current) : next;
      darkModeRef.current = target;
      const commit = () => applyDarkMode(target);
      if (sweepRef.current) sweepRef.current.run(commit, 'theme');
      else commit();
    },
    [applyDarkMode],
  );
  const { lang, setLang } = useLocale();
  const [platformMaintenanceActive, setPlatformMaintenanceActive] = React.useState(false);

  const [isQuizLocked, setIsQuizLocked] = React.useState(false);
  const [userId, setUserId] = React.useState('');
  const [userName, setUserName] = React.useState('');
  const [userEmail, setUserEmail] = React.useState<string | null>(null);
  const [userPhoto, setUserPhoto] = React.useState<string | null>(null);
  const [userCustomId, setUserCustomId] = React.useState<string | null>(null);
  const [isUserPremium, setIsUserPremium] = React.useState(false);
  // True only for the unauthenticated local trial mode (activateLocalSandboxMode).
  // Never true for a real Supabase Auth session. Used to block writes that require
  // a verified account: creating classrooms, posting to community, uploading files,
  // premium activation, leaderboard entries.
  const [isGuestSandbox, setIsGuestSandbox] = React.useState(false);
  const [userPlanName, setUserPlanName] = React.useState('');
  const [quizToEdit, setQuizToEdit] = React.useState<any | null>(null);
  const [isStatsLoaded, setIsStatsLoaded] = React.useState(false);
  // Set when the account bootstrap could not finish. The shell shows this instead of a skeleton that
  // waits forever, and its button starts the whole bootstrap again.
  const [statsBootstrapError, setStatsBootstrapError] = React.useState<string | null>(null);
  const [userStats, setUserStats] = React.useState<UserStats | null>(null);
  const [isCommandPaletteOpen, setIsCommandPaletteOpen] = React.useState(false);
  // The server-backed is_admin column is the only client-side signal used for
  // administrative UI. Database policies independently enforce every privileged write.
  // Server-authoritative check (current_user_is_admin RPC) so the admin entry never depends on the
  // profile payload alone; it only reveals UI, privileged writes stay enforced by database policies.
  const [serverIsAdmin, setServerIsAdmin] = React.useState(false);
  // True while the server admin check for the current user has not answered yet, so a direct link to the
  // admin tab waits for the answer instead of being treated as "not an admin".
  const [adminCheckPending, setAdminCheckPending] = React.useState(false);
  const adminNavWaitingRef = React.useRef(false);
  React.useEffect(() => {
    let active = true;
    if (!userId || userId.startsWith('user-')) { setServerIsAdmin(false); setAdminCheckPending(false); return; }
    setAdminCheckPending(true);
    void supabase.rpc('current_user_is_admin').then(({ data }) => {
      if (!active) return;
      setServerIsAdmin(data === true);
      setAdminCheckPending(false);
    });
    return () => { active = false; };
  }, [userId]);
  const isAdminUser = userStats?.isAdmin === true || serverIsAdmin;

  const {
    pendingCount: pendingPaymentCount,
    latestAlert: paymentAlert,
    alerts: paymentAlerts,
    dismissAlert: dismissPaymentAlert,
    dismissAlertById: dismissPaymentAlertById,
  } = useAdminPaymentAlerts({
    isAdmin: isAdminUser,
    onNavigateToPayments: () => {
      handleSetTab('admin');
      window.location.hash = '#/admin/subscriptions';
    },
  });

  React.useEffect(() => {
    if (!authContext.user) return;
    const u = authContext.user;
    setUserId(u.uid);
    setUserName(u.name || '');
    setUserEmail(u.email || null);
    setUserPhoto(normalizeUserPhoto(u.photoURL));
    setUserCustomId(u.customId || null);
    setIsUserPremium(!!u.isPremium);
    setUserPlanName(u.planName || '');
  }, [authContext.user?.uid, authContext.user?.name, authContext.user?.photoURL, authContext.user?.customId, authContext.user?.isPremium, authContext.user?.planName]);

  React.useEffect(() => {
    if (!authContext.user?.uid) return;
    startWebVitalsReporting();
  }, [authContext.user?.uid]);

  React.useEffect(() => {
    if (!authContext.passwordRecovery) return;
    setAuthModalMode('login');
    setIsAuthModalOpen(true);
  }, [authContext.passwordRecovery]);

  // States for Forced Welcome-Login on Quiz
  const [authRedirectQuizId, setAuthRedirectQuizId] = React.useState<string | null>(null);
  const authRedirectQuizIdRef = React.useRef<string | null>(null);

  const [loginRedirectTab, _setLoginRedirectTab] = React.useState<string | null>(null);
  const loginRedirectTabRef = React.useRef<string | null>(null);
  const setLoginRedirectTab = (val: string | null) => {
    loginRedirectTabRef.current = val;
    _setLoginRedirectTab(val);
  };

  // General tab navigation
  const [searchParams, setSearchParams] = useSearchParams();

  const activeTab = React.useMemo(() => resolveActiveTab(searchParams, window.location), [searchParams]);

  const activeQuizId = React.useMemo(() => resolveActiveQuizId(searchParams, window.location), [searchParams]);

  // The player's own read starts here, as soon as the route names a quiz, instead of waiting for the
  // security gate to hand AuthContext a userId. The gate still decides whether the question draws.
  React.useEffect(() => {
    if (activeQuizId) prefetchPlayerQuiz(activeQuizId);
  }, [activeQuizId]);

  const offerSlug = activeTab === 'offer' ? resolveOfferSlug(window.location) : null;

  // One-time offer popup: the first published offer this device has not seen yet.
  const [popupOffer, setPopupOffer] = React.useState<PublicOffer | null>(null);

  React.useEffect(() => {
    let active = true;
    // Someone arriving through an offer link is already looking at an offer: no popup.
    if (resolveOfferSlug(window.location)) return;
    // The offer popup is not first paint: it waits for idle instead of taking a slot in
    // the boot burst beside the profile and the feed.
    runWhenIdle(() => {
      getPublishedOffers()
        .then((rows) => {
          if (!active) return;
          const unseen = pickUnseenOffer(rows, getSeenOfferIds());
          if (unseen) setPopupOffer(unseen);
        })
        .catch(() => undefined);
    });
    return () => { active = false; };
  }, []);

  const handleDismissOfferPopup = React.useCallback(() => {
    setPopupOffer((current) => {
      if (current) markOfferSeen(current.id);
      return null;
    });
  }, []);

  const urlProfileId = React.useMemo(() => resolveUrlProfileId(searchParams, window.location), [searchParams]);

  // Read view mode state from ?view= parameter, default to 'grid'
  const viewMode = (searchParams.get('view') as 'grid' | 'list') || 'grid';

  // Read showAssistant state from ?showAssistant= parameter, default to false
  const showAssistant = searchParams.get('showAssistant') === 'true';

  const getAppBasePath = React.useCallback(
    () => resolveAppBasePath(window.location.pathname, window.location.hostname, import.meta.env.BASE_URL || '/'),
    [],
  );

  const setActiveTab = React.useCallback((tab: string) => {
    const basePath = getAppBasePath();
    const nextParams = readLocationParams(window.location);

    if (tab === 'landing') {
      nextParams.delete('tab');
      nextParams.delete('quizId');
      nextParams.delete('profileId');
      const queryString = nextParams.toString();
      const targetUrl = queryString ? `${basePath}?${queryString}` : basePath;
      window.history.pushState(null, '', targetUrl);
      setSearchParams(nextParams);
      return;
    }

    // Clean canonical address: /quizzes, /pricing, /help... (management keeps
    // /dashboard/<tab>). The tab lives in the path, not in ?tab=.
    nextParams.delete('tab');
    nextParams.delete('quizId'); // Clear active quiz when changing tabs

    const isProfile = tab === 'profile';
    if (isProfile) {
      const profileId = nextParams.get('profileId') || userId || '';
      nextParams.delete('profileId');
      window.history.pushState(null, '', withQuery(`${basePath}profile/${profileId}`, nextParams));
    } else {
      nextParams.delete('profileId');
      window.history.pushState(null, '', withQuery(`${basePath}${canonicalPathForTab(tab)}`, nextParams));
    }
  }, [userId, getAppBasePath, setSearchParams]);

  const setActiveQuizId = React.useCallback((quizId: string | null) => {
    const nextParams = readLocationParams(window.location);
    const basePath = getAppBasePath();
    if (quizId) {
      nextParams.delete('quizId');
      nextParams.delete('tab');
      window.history.pushState(null, '', withQuery(`${basePath}quizzes/${quizId}`, nextParams));
    } else {
      nextParams.delete('quizId');
      nextParams.delete('tab');
      window.history.pushState(null, '', withQuery(basePath, nextParams));
    }
  }, [getAppBasePath]);

  const setUrlProfileId = React.useCallback((profileId: string | null) => {
    const nextParams = readLocationParams(window.location);
    const basePath = getAppBasePath();
    if (profileId) {
      nextParams.delete('profileId');
      nextParams.delete('tab');
      window.history.pushState(null, '', withQuery(`${basePath}profile/${profileId}`, nextParams));
    } else {
      nextParams.delete('profileId');
      nextParams.delete('tab');
      window.history.pushState(null, '', withQuery(basePath, nextParams));
    }
  }, [getAppBasePath]);

  const handleToggleViewMode = React.useCallback(() => {
    setSearchParams((prev) => {
      const currentView = prev.get('view') || 'grid';
      const nextView = currentView === 'grid' ? 'list' : 'grid';
      prev.set('view', nextView);
      return prev;
    });
  }, [setSearchParams]);

  const handleToggleAssistant = React.useCallback(() => {
    setSearchParams((prev) => {
      const currentAss = prev.get('showAssistant') === 'true';
      if (currentAss) {
        prev.delete('showAssistant');
      } else {
        prev.set('showAssistant', 'true');
      }
      return prev;
    });
  }, [setSearchParams]);

  const [completions, setCompletions] = React.useState<any[]>([]);
  const [sharingQuiz, setSharingQuiz] = React.useState<{ id: string; title: string; description?: string } | null>(null);

  const [isSidebarOpen, setIsSidebarOpen] = React.useState(false);
  // Keep the sidebar mounted briefly while it plays its exit animation.
  const isSidebarMounted = useDelayedUnmount(isSidebarOpen, 240);
  const sidebarMenuButtonRef = React.useRef<HTMLButtonElement>(null);
  const sidebarPanelRef = React.useRef<HTMLDivElement>(null);
  const sidebarWasOpenRef = React.useRef(false);
  const [showOnboarding, setShowOnboarding] = React.useState(false);
  const [popupBlocked, setPopupBlocked] = React.useState(false);
  const [networkFailedError, setNetworkFailedError] = React.useState(false);
  const [isAuthModalOpen, setAuthModalOpenState] = React.useState(false);
  // Signing in is a page with its own path (/auth), not a dialog over whatever
  // screen the member happened to be on. Every login button in the shell calls
  // this, so the address bar always moves to /auth (register keeps its mode).
  const setIsAuthModalOpen = React.useCallback((open: boolean) => {
    if (!open) { setAuthModalOpenState(false); return; }
    const basePath = getAppBasePath();
    const register = authModalModeRef.current === 'register';
    window.history.pushState(null, '', `${basePath}auth${register ? '?mode=register' : ''}`);
  }, [getAppBasePath]);
  const [authModalMode, setAuthModalModeState] = React.useState<'login' | 'register'>('login');
  const authModalModeRef = React.useRef<'login' | 'register'>('login');
  const setAuthModalMode = React.useCallback((mode: 'login' | 'register') => {
    authModalModeRef.current = mode;
    setAuthModalModeState(mode);
  }, []);

  // /auth (and /login, /register) render the sign-in page itself; see activeTab === 'auth' below.

  const [showPostRegisterModal, setShowPostRegisterModal] = React.useState(false);
  const [navKey, setNavKey] = React.useState(0);

  const { quizzes, isLoadingQuizzes, fetchQuizzesList, removeQuizFromCatalog } = useQuizCatalog();
  const handleQuizDetected = React.useCallback((quizId: string) => {
    authRedirectQuizIdRef.current = quizId;
  }, []);
  useAppBootstrap({ onQuizDetected: handleQuizDetected, fetchQuizzesList, activeTab, activeQuizId });

  const {
    unreadMessagesCount,
    activePush,
    setActivePush,
    showPushBanner,
    setShowPushBanner,
  } = useNotificationsRealtime({ userId, userName, lang });

  const refreshPlatformSettings = React.useCallback(async () => {
    const settings = await getPlatformSettings();
    setPlatformMaintenanceActive(settings.maintenanceMode);
  }, []);
  // Maintenance mode reaches an open tab on the shared heartbeat: at once when the tab returns, then
  // 30 s while it is being used, 2 minutes after a minute of quiet and 5 minutes after five.
  useSessionPulse(refreshPlatformSettings);

  // A membership is active when the server-derived flag says so. The plan label is not a second
  // opinion: the expiry sweep leaves plan_name as it was, so a lapsed Gold still reads "Gold" here and
  // used to keep the paid tabs open. Keep this check centralized so navigation, direct links and
  // rendering agree, and let the Worker be the authority on what a paid account may actually do.
  const hasActiveMembership = Boolean(isUserPremium);

  // The AI whiteboard is a Gold/Diamond feature. Decide it from the server-verified users row (plan,
  // renewal date, suspension) instead of a cached client flag, so the page cannot be opened by editing
  // the app code; the Worker re-checks the same row before it generates or stores a lesson. Before the
  // row lands, the cached plan is the only answer available, exactly like the Cosmo guard.
  const whiteboardAccess = React.useMemo(
    () => hasWhiteboardAccess(
      userStats
        ? {
            isPremium: userStats.isPremium,
            planId: userStats.planId,
            planName: userStats.planName,
            renewalDate: userStats.renewalDate,
            isLifetime: userStats.isLifetime,
            isFounder: userStats.isFounder,
            isSuspended: userStats.isSuspended,
          }
        : (isUserPremium ? { isPremium: true, planName: userPlanName } : null),
    ),
    [userStats, isUserPremium, userPlanName],
  );

  // Cosmo (AIChat) is a full-height app shell only for active members.
  // Guests and free accounts are redirected to the plans page before the chat opens.
  const isCosmoTab = activeTab === 'aichat' && !activeQuizId && hasActiveMembership;

  useAppUiEffects({
    isSidebarOpen,
    isAuthModalOpen,
    authRedirectQuizId,
    isCosmoTab,
    setIsSidebarOpen,
    sidebarWasOpenRef,
    sidebarMenuButtonRef,
    sidebarPanelRef,
    activeTab,
    activeQuizId,
    userId,
    userPhoto,
    userCustomId,
    isStatsLoaded,
  });

  // Trigger the tour only after the account-backed onboarding state has loaded.
  // This prevents an already onboarded user from seeing it again on a new browser.
  React.useEffect(() => {
    const tourCompletedLocally = userId
      ? localStorage.getItem(getOnboardingTourStorageKey(userId)) === 'true'
      : false;
    const shouldShow = shouldShowOnboardingTour({
      userId,
      isGuestSandbox,
      isStatsLoaded,
      serverOnboarded: userStats?.onboarded,
      tourCompletedLocally,
    });

    if (!shouldShow) {
      setShowOnboarding(false);
      return;
    }

    const timer = window.setTimeout(() => setShowOnboarding(true), 1200);
    return () => window.clearTimeout(timer);
  }, [userId, userStats?.onboarded, isGuestSandbox, isStatsLoaded]);

  useAuthBootstrap({
    lang,
    getAppBasePath,
    authRedirectQuizIdRef,
    loginRedirectTabRef,
    setLoginRedirectTab: _setLoginRedirectTab,
    setActiveTab,
    setUrlProfileId,
    setActiveQuizId,
    setAuthRedirectQuizId,
    setUserId,
    setUserName,
    setUserEmail,
    setUserPhoto,
    setUserCustomId,
    setIsUserPremium,
    setUserPlanName,
    setIsGuestSandbox,
    setIsStatsLoaded,
    setStatsBootstrapError,
    setUserStats,
    setCompletions,
    setShowPushBanner,
    setShowPostRegisterModal,
    normalizeUserPhoto,
  });

  React.useEffect(() => {
    if (!userId || userId.startsWith('user-guest')) return;
    const handleFocus = async () => {
      try {
        const stats = await getUserProfileStats(userId);
        if (stats) {
          setIsUserPremium(!!stats.isPremium);
          setUserPlanName(stats.planName || '');
          setUserStats(stats);
          if (stats.photoURL) {
            setUserPhoto(normalizeUserPhoto(stats.photoURL));
          }
        }
      } catch (error) {
        console.debug('Handled storage error:', error);
      }
    };
    window.addEventListener('focus', handleFocus);
    return () => window.removeEventListener('focus', handleFocus);
  }, [userId]);
  // Activate Local Sandbox Simulation Mode to handle network blocks / iframe sandboxing.
  // This is a guest/trial mode only: it must never carry real privileges (premium,
  // class creation, community posting, etc.) since it isn't backed by a Supabase
  // Auth session or a verified database row. Those actions must prompt sign-in.
  const activateLocalSandboxMode = () => {
    if (typeof window !== 'undefined' && window.navigator && window.navigator.onLine === false) {
      showAppMessage(lang === 'ar' ? 'عذراً، التطبيق يحتاج إلى اتصال بالإنترنت للاتصال بقاعدة البيانات ومزامنة الحسابات. يرجى التحقق من الشبكة والمحاولة مرة أخرى.' : 'Offline mode is disabled. Please check your internet connection to sync with Supabase.');
      return;
    }
    const guestIdentity = getOrCreateGuestIdentity(lang);
    const id = guestIdentity.id;
    const generatedName = guestIdentity.name;
    setUserId(id);
    setUserName(generatedName);
    setUserEmail('local.student@spacequiz.local');
    setUserPhoto(null);
    setIsUserPremium(false);
    setUserPlanName(lang === 'ar' ? 'وضع تجربة (زائر)' : 'Guest Trial Mode');
    setIsGuestSandbox(true);
    localStorage.setItem('quiz_userId', id);
    localStorage.setItem('quiz_userName', generatedName);
    localStorage.setItem('quiz_isLocalSandbox', 'true');
    setNetworkFailedError(false);
    playNotificationSound('chime');
    
    const basePath = getAppBasePath();
    // Check if there was a quiz click waiting for login
    const pendingQuizId = authRedirectQuizIdRef.current;
    if (pendingQuizId && pendingQuizId !== 'login-trigger') {
      authRedirectQuizIdRef.current = null;
      setAuthRedirectQuizId(null);
      setActiveQuizId(pendingQuizId);
      window.history.pushState(null, '', `${basePath}quizzes/${pendingQuizId}`);
    } else if (pendingQuizId === 'login-trigger') {
      authRedirectQuizIdRef.current = null;
      setAuthRedirectQuizId(null);
    }

    // Check if there was a tab switch waiting for login
    const pendingTab = loginRedirectTabRef.current;
    if (pendingTab) {
      loginRedirectTabRef.current = null;
      _setLoginRedirectTab(null);
      setActiveTab(pendingTab);
      if (pendingTab === 'profile') {
        setUrlProfileId(id);
        window.history.pushState(null, '', `${basePath}profile/${id}`);
      } else {
        setUrlProfileId(null);
        window.history.pushState(null, '', basePath);
      }
    }
  };

  // Google Sign-In uses the shared AuthContext. On Android this opens the
  // native account picker; the web fallback remains inside AuthContext.
  const handleGoogleLogin = async () => {
    try {
      setPopupBlocked(false);
      setNetworkFailedError(false);
      const signedIn = await authContext.signInWithGoogle();
      if (signedIn) {
        setAuthRedirectQuizId(null);
        setLoginRedirectTab(null);
      }
    } catch (e: any) {
      console.error('Google Sign In Error:', e?.message || 'unknown');
      const message = e?.message || (lang === 'ar' ? 'تعذر تسجيل الدخول بجوجل حالياً.' : 'Google sign-in is unavailable right now.');
      showAppMessage(message);
    }
  };

  // Sign-out
  const handleGoogleLogout = async () => {
    try {
      await removeCurrentDevicePushSubscription();
      resetAdminNotificationCache();
      await supabase.auth.signOut();
      setIsGuestSandbox(false);
      clearLocalSession();
      clearCachedProfileStats();
      setUserId('');
      setUserEmail(null);
      setUserName('طالب زائر');
      setUserPhoto(null);
      setIsUserPremium(false);
      setUserPlanName('');
      playNotificationSound('delete');
    } catch (e: any) {
      console.error('Google Sign Out Error:', e);
    } finally {
      // Leave nothing of the old session on screen: reload the app at the logged-out home. The
      // previous target was `${basePath}/#/dashboard/landing`, which on the primary host builds
      // "//#/dashboard/landing". That is not a valid URL, so the browser never navigated: the
      // signed-out user kept looking at the previous page until they refreshed by hand.
      // The extra query param makes this a real document load instead of a hash-only change.
      window.setTimeout(() => {
        const target = new URL(getAppBasePath(), window.location.origin);
        target.searchParams.set('signed-out', String(Date.now()));
        target.pathname = '/'; target.hash = '';
        window.location.replace(target.toString());
      }, 400);
    }
  };

  // Switch tabs and handle client-side HTML5 route cleanups
  const handleSetTab = (tab: string, bypassAuth = false, overrideProfileId: string | null = null) => {
    playNotificationSound('tap');
    // Opening a tab clears its sidebar dot; the server records the open so it stays cleared.
    markNavSeen(tab);

    if (tab === 'admin' && adminCheckPending && !isAdminUser) {
      adminNavWaitingRef.current = true;
      return;
    }

    // Navigation guard (guests, admin-only, paid Cosmo) lives in lib/tabAccess.ts.
    const access = decideTabAccess({
      tab,
      bypassAuth,
      userId,
      isAuthenticated: authContext.isAuthenticated,
      isAdminUser,
      hasActiveMembership,
      hasWhiteboardAccess: whiteboardAccess,
    });
    if (access === 'admin-denied') {
      const basePath = getAppBasePath();
      const landingParams = new URLSearchParams();
      window.history.replaceState(null, '', withQuery(basePath, landingParams));
      setSearchParams(landingParams);
      return;
    }
    if (access === 'login-required') {
      setLoginRedirectTab('landing');
      setAuthModalMode('login');
      setIsAuthModalOpen(true);
      return;
    }
    if (access === 'billing-required') {
      const basePath = getAppBasePath();
      const billingParams = new URLSearchParams();
      window.history.pushState(null, '', withQuery(`${basePath}pricing`, billingParams));
      setSearchParams(billingParams);
      setActiveTab('billing');
      setNavKey(prev => prev + 1);
      return;
    }

    // The whiteboard arrives behind its own sweep, starting from the tap that opened it. Every
    // other tab navigates straight away: the transition is only worth its frames on that page.
    if (tab === 'whiteboard' && sweepRef.current) {
      sweepRef.current.run(() => commitTabNavigation(tab, overrideProfileId), 'whiteboard');
      return;
    }

    commitTabNavigation(tab, overrideProfileId);
  };

  // The navigation itself, split out of handleSetTab so the entry sweep can hold it until the
  // screen is covered.
  const commitTabNavigation = (tab: string, overrideProfileId: string | null) => {
    const validOverrideId = overrideProfileId && overrideProfileId.trim() !== '';
    const currentParams = readLocationParams(window.location);
    const basePath = getAppBasePath();

    setNavKey(prev => prev + 1);

    if (tab === 'landing') {
      currentParams.delete('tab');
      currentParams.delete('quizId');
      currentParams.delete('profileId');
      const queryString = currentParams.toString();
      const targetUrl = queryString ? `${basePath}?${queryString}` : basePath;
      window.history.pushState(null, '', targetUrl);
      setSearchParams(currentParams);
      return;
    }

    currentParams.delete('tab');
    currentParams.delete('quizId'); // Clear active quiz when changing tabs

    if (tab === 'profile') {
      const targetProfileId = validOverrideId ? overrideProfileId : userId;
      currentParams.delete('profileId');
      window.history.pushState(null, '', withQuery(`${basePath}profile/${targetProfileId}`, currentParams));
    } else {
      currentParams.delete('profileId');
      window.history.pushState(null, '', withQuery(`${basePath}${canonicalPathForTab(tab)}`, currentParams));
    }
  };

  // Offers: a slug opens that offer (#/offer/<slug>); an empty slug goes back to the list.
  const handleOpenOffer = (slug: string) => {
    if (!slug) {
      handleSetTab('offers', true);
      return;
    }
    const basePath = getAppBasePath();
    const params = new URLSearchParams();
    window.history.pushState(null, '', `${basePath}offer/${slug}`);
    setNavKey(prev => prev + 1);
    setSearchParams(params);
  };

  // A direct link to the admin tab that arrived before the server admin check answered: resume it now.
  React.useEffect(() => {
    if (adminCheckPending || !adminNavWaitingRef.current) return;
    adminNavWaitingRef.current = false;
    handleSetTab('admin');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [adminCheckPending, serverIsAdmin]);

  useCommandPaletteShortcut(React.useCallback(() => setIsCommandPaletteOpen(true), []));

  // Direct hash links must follow the same membership rule as sidebar clicks.
  React.useEffect(() => {
    if (activeTab !== 'aichat' || hasActiveMembership || authContext.loading || !isStatsLoaded) return;
    const basePath = getAppBasePath();
    const billingParams = new URLSearchParams();
    window.history.replaceState(null, '', withQuery(`${basePath}pricing`, billingParams));
    setSearchParams(billingParams);
    setActiveTab('billing');
  }, [activeTab, hasActiveMembership, authContext.loading, isStatsLoaded]);

  // Trigger login guard when starting any quiz to track progress
  const handleStartQuiz = (quizId: string) => {
    // User is truly a guest only if: not authenticated via Supabase AND userId is a guest placeholder
    const isRealGuest = !authContext.isAuthenticated && (!userId || userId.startsWith('user-guest'));
    if (isRealGuest) {
      authRedirectQuizIdRef.current = quizId;
      setAuthRedirectQuizId(quizId);
    } else {
      // Logged in user: start quiz directly
      const basePath = getAppBasePath();
      setActiveQuizId(quizId);
      window.history.pushState(null, '', `${basePath}quizzes/${quizId}`);
    }
  };

  useXpRefresh(userId, setUserStats, setCompletions);

  const handleExitQuiz = () => {
    setActiveQuizId(null);
    fetchQuizzesList(); // Refresh dashboards ratings
    
    // Refresh statistics when exiting a quiz to ensure dashboard is up to date
    if (userId) {
      getUserProfileStats(userId).then(stats => {
        if (stats) {
          setUserStats(stats);
          if (stats.completions) {
            setCompletions(stats.completions);
          }
        }
      }).catch(e => console.warn('Error refreshing stats on exit:', e));
    }
  };

  // Direct links can bypass handleSetTab(), so protect the create route during initial render.
  // Rendering QuizCreator without an authenticated user previously left the app blank in this case.
  const isGuestCreateRoute = activeTab === 'create' && !authContext.loading && !authContext.isAuthenticated && !userId;

  // Core sections keep the shared content frame, while independent screens
  // use their own full-screen surface. The global Header remains available
  // on every non-quiz screen so users never lose navigation context.
  const showAppHeader = !activeQuizId;
  const isNotFoundTab = activeTab === 'not-found' && !activeQuizId;
  const usesSharedFrame = usesSharedFrameTab(activeTab, !!activeQuizId);

  React.useEffect(() => {
    if (!isGuestCreateRoute) return;
    setLoginRedirectTab('create');
    setAuthModalMode('register');
    setIsAuthModalOpen(true);
  }, [isGuestCreateRoute]);

  // Signing in has to land on a screen the router can render. A stale guest URL (an unknown tab,
  // or a query left behind by the OAuth callback) used to paint the header over an empty page
  // until the user refreshed by hand. Only the moment of signing in is corrected here, so normal
  // browsing of an unknown link still shows the not-found page.
  const wasAuthenticatedRef = React.useRef(authContext.isAuthenticated);
  React.useEffect(() => {
    const wasAuthenticated = wasAuthenticatedRef.current;
    wasAuthenticatedRef.current = authContext.isAuthenticated;
    if (wasAuthenticated || !authContext.isAuthenticated || activeQuizId) return;
    if ((KNOWN_TABS.has(activeTab) || activeTab === 'offer' || activeTab.startsWith('legal-')) && activeTab !== 'auth') return;
    const basePath = getAppBasePath();
    window.history.replaceState(null, '', basePath);
    setSearchParams(new URLSearchParams());
  }, [authContext.isAuthenticated, activeTab, activeQuizId, getAppBasePath, setSearchParams]);

  const handleShareQuiz = (id: string, title: string, desc?: string) => {
    const isSuperAdmin = isAdminUser;
    const roleAndPlan = getUserRoleAndPlan(userStats);
    const isTeacher = roleAndPlan.role === 'teacher' || userPlanName === 'Gold' || userPlanName === 'Diamond';
    
    const isGroupOwner = ownsCachedClassroom(userId);

    if (isSuperAdmin || isTeacher || isGroupOwner || !!userId) {
      setSharingQuiz({ id, title, description: desc });
    } else {
      showAppMessage(lang === 'ar'
        ? 'عذراً! ميزة مشاركة الاختبارات مخصصة حصرياً لمعلمي المجموعات، ملاك الفصول، والمشرفين الإداريين.'
        : 'Access Restricted! Quiz sharing is a privilege reserved exclusively for Group Owners, Teachers, and Super Admins.'
      );
    }
  };

  // The daily box floats over the app, not in the home feed. It follows a signed-in member from
  // page to page, the rewards page included: the box is the same box wherever it is opened from,
  // and hiding it on one screen made it look broken there. Cosmo is the one page it stays off,
  // because that screen belongs to the composer. A quiz in progress and the auth screens keep it
  // off too, because both take the whole screen.
  // Gated on the member the app actually has, for the same reason the feedback tab is: authContext's
  // isAuthenticated is `!!user && !mfaRequired`, and `user` is null on a restored session even though
  // the member is signed in - so the box never appeared for a signed-in member.
  const showDailyBoxWidget = Boolean(
    userId && !userId.startsWith('user-guest') && !activeQuizId && !isAuthModalOpen && activeTab !== 'aichat' && activeTab !== 'create',
  );

  // The box's reveal is owned here, above the shell switch below: the claim refreshes the profile,
  // and that refresh swaps the shell for the loading screen or the error screen. Inside the shell
  // the reveal was destroyed with it, so a member could open the box and see nothing at all.
  const [boxReveal, setBoxReveal] = React.useState<DailyBoxOpenPayload | null>(null);
  React.useEffect(() => {
    if (!userId) setBoxReveal(null);
  }, [userId]);

  const refreshAfterBoxClaim = React.useCallback(async () => {
    if (!userId) return;
    try {
      const stats = await getUserProfileStats(userId);
      if (stats) setUserStats(stats);
    } catch (error) {
      console.debug('Handled box balance refresh error:', error);
    }
  }, [userId]);

  const bootstrapError = authContext.bootstrapError || statsBootstrapError;
  const bootstrapFailures = Math.max(authContext.bootstrapFailures, statsBootstrapError ? 1 : 0);
  // The retry that actually recovers a stuck tab: drop the service worker and the app caches, then
  // load again. Re-running the same bootstrap in a tab whose worker is still serving the stale shell
  // would fail the same way twice.
  const retryBootstrap = () => { void hardReload(); };
  const isBootstrapLoading = authContext.loading || !isStatsLoaded;
  const bootstrapMessage = authContext.loading
    ? (lang === 'ar' ? 'جارٍ التحقق من جلسة الدخول...' : 'Checking your session...')
    : !isStatsLoaded
      ? (lang === 'ar' ? 'جارٍ تحميل بيانات حسابك...' : 'Loading your account data...')
      : (lang === 'ar' ? 'جارٍ تجهيز الاختبارات والموارد...' : 'Preparing quizzes and assets...');

  return (
        <>
          <ToastHost />
          <SecurityApprovalPrompt lang={lang} />
          <OfflineBanner lang={lang} />
          <SEO activeTab={activeTab} lang={lang} />
          {/* The box's reveal is mounted here, at the top of the app, not inside the shell below:
              the claim refreshes the profile, and that refresh swaps the shell for the loading
              screen or the error screen. Inside the shell the reveal was destroyed with it, so a
              member could open the box and see nothing at all. Nothing here reads isStatsLoaded
              or the bootstrap error. */}
          {boxReveal && (
            <React.Suspense fallback={null}>
              <DailyBoxReveal
                anchor={boxReveal.anchor}
                locked={boxReveal.locked}
                nextAt={boxReveal.nextAt}
                lang={lang}
                onClose={() => setBoxReveal(null)}
                onClaimed={refreshAfterBoxClaim}
              />
            </React.Suspense>
          )}
          {bootstrapError ? (
        <BootstrapErrorScreen lang={lang} failures={bootstrapFailures} onRetry={retryBootstrap} />
      ) : activeTab === 'auth' && !authContext.isAuthenticated ? (
        <React.Suspense fallback={null}>
          <LoginPage />
        </React.Suspense>
      ) : isBootstrapLoading ? (
        <div className="fixed inset-0 z-[9999] flex min-h-screen items-center justify-center bg-slate-50/95 dark:bg-[#031717]/95 px-6 text-center backdrop-blur-xl" dir={lang === 'ar' ? 'rtl' : 'ltr'} role="status" aria-live="polite">
          <CosmicLoader size="lg" message={bootstrapMessage} />
        </div>
      ) : (
        <>
          {platformMaintenanceActive && isStatsLoaded && !isAdminUser && (
            <div className="fixed inset-0 z-[10000] flex items-center justify-center bg-slate-950/95 px-6 text-center backdrop-blur-xl" role="alert" dir={lang === 'ar' ? 'rtl' : 'ltr'}>
              <div className="max-w-md rounded-3xl border border-amber-400/30 bg-slate-900 p-8 shadow-2xl shadow-amber-500/10">
                <div className="mx-auto mb-5 flex h-14 w-14 items-center justify-center rounded-2xl bg-amber-500/15 text-amber-300"><AlertTriangle className="h-7 w-7" /></div>
                <h1 className="text-xl font-black text-white">{lang === 'ar' ? 'المنصة تحت الصيانة حالياً' : 'The platform is currently under maintenance'}</h1>
                <p className="mt-3 text-sm leading-7 text-slate-300">{lang === 'ar' ? 'نعمل على تحسين QuizSpace. يرجى المحاولة مجدداً بعد قليل.' : 'We are improving QuizSpace. Please try again shortly.'}</p>
                <button type="button" onClick={() => window.location.reload()} className="mt-6 rounded-xl bg-amber-500 px-5 py-2.5 text-xs font-black text-slate-950 transition hover:bg-amber-400">{lang === 'ar' ? 'إعادة المحاولة' : 'Try again'}</button>
              </div>
            </div>
          )}
        <AppShell
          showAppHeader={showAppHeader}
          activeTab={activeTab}
          handleSetTab={handleSetTab}
          isQuizLocked={isQuizLocked}
          setIsSidebarOpen={setIsSidebarOpen}
          darkMode={darkMode}
          setDarkMode={setDarkMode}
          colorTheme={colorTheme}
          setColorTheme={setColorTheme}
          userName={userName}
          setUserName={setUserName}
          userId={userId}
          userPhoto={userPhoto}
          setAuthModalMode={setAuthModalMode}
          setIsAuthModalOpen={setIsAuthModalOpen}
          handleGoogleLogout={handleGoogleLogout}
          lang={lang}
          setLang={setLang}
          isUserPremium={isUserPremium}
          isAdminUser={isAdminUser}
          isSidebarOpen={isSidebarOpen}
          sidebarMenuButtonRef={sidebarMenuButtonRef}
          authIsAuthenticated={authContext.isAuthenticated}
          isCommandPaletteOpen={isCommandPaletteOpen}
          setIsCommandPaletteOpen={setIsCommandPaletteOpen}
          isCosmoTab={isCosmoTab}
          showPushBanner={showPushBanner}
          setShowPushBanner={setShowPushBanner}
          activePush={activePush}
          setActivePush={setActivePush}
          setActiveQuizId={setActiveQuizId}
          quizzes={quizzes}
        >
        <AppRoutes
          mainContainerRef={mainContainerRef}
          activeQuizId={activeQuizId}
          activeTab={activeTab}
          userId={userId}
          userName={userName}
          quizToEdit={quizToEdit}
          userEmail={userEmail}
          userPhoto={userPhoto}
          userPlanName={userPlanName}
          isUserPremium={isUserPremium}
          planKnown={authContext.user?.planKnown === true}
          isAdminUser={isAdminUser}
          isGuestSandbox={isGuestSandbox}
          isGuestCreateRoute={isGuestCreateRoute}
          isCosmoTab={isCosmoTab}
          isNotFoundTab={isNotFoundTab}
          offerSlug={offerSlug}
          handleOpenOffer={handleOpenOffer}
          usesSharedFrame={usesSharedFrame}
          isLoadingQuizzes={isLoadingQuizzes}
          navKey={navKey}
          quizzes={quizzes}
          completions={completions}
          userStats={userStats}
          urlProfileId={urlProfileId}
          viewMode={viewMode}
          lang={lang}
          darkMode={darkMode}
          colorTheme={colorTheme}
          hasActiveMembership={hasActiveMembership}
          hasWhiteboardAccess={whiteboardAccess}
          authIsAuthenticated={authContext.isAuthenticated}
          handleSetTab={handleSetTab}
          handleStartQuiz={handleStartQuiz}
          handleExitQuiz={handleExitQuiz}
          handleShareQuiz={handleShareQuiz}
          handleToggleViewMode={handleToggleViewMode}
          fetchQuizzesList={fetchQuizzesList}
          removeQuizFromCatalog={removeQuizFromCatalog}
          setIsQuizLocked={setIsQuizLocked}
          setQuizToEdit={setQuizToEdit}
          setAuthModalMode={setAuthModalMode}
          setIsAuthModalOpen={setIsAuthModalOpen}
          setLoginRedirectTab={setLoginRedirectTab}
          setColorTheme={setColorTheme}
          setDarkMode={setDarkMode}
          setUserName={setUserName}
          setUserPhoto={setUserPhoto}
          setUserCustomId={setUserCustomId}
          setIsUserPremium={setIsUserPremium}
          setUserPlanName={setUserPlanName}
          normalizeUserPhoto={normalizeUserPhoto}
        />
          {/* The widget floats over the page, so the page gets one strip of clearance at
              its end: the last button on a long screen can scroll clear of the box. */}
          {showDailyBoxWidget && <div aria-hidden="true" className="h-20 w-full" />}
          <DailyBoxWidget
            userId={showDailyBoxWidget ? userId : null}
            lang={lang}
            revealOpen={Boolean(boxReveal)}
            onOpenReveal={setBoxReveal}
          />
        </AppShell>

      {/* Entry to the AI whiteboard only: one liquid sweep from the tap, nothing on ordinary tabs. */}
      <ShaderSweep ref={sweepRef} />

      {/* The feedback tab: a bug, an idea or a note reaches the owner from inside the app.
          Gated on the member the app actually has, not on authContext.isAuthenticated: that value is
          `!!user && !mfaRequired`, and `user` is null on a restored session even though the member is
          signed in (userId set, name in the header), so the tab never mounted for a real member. The
          same value also hides the daily box; that one is not mine to change here. */}
      {userId && !userId.startsWith('user-guest') && !isQuizLocked && activeTab !== 'auth' && !activeTab.startsWith('legal-') && (
        <AppFeedback lang={lang} darkMode={darkMode} />
      )}

      {/* One-time offer popup: once per published offer per device */}
        {popupOffer && (
          <OfferPopup
            offer={popupOffer}
            lang={lang}
            onClose={handleDismissOfferPopup}
            onOpen={(slug) => {
              markOfferSeen(popupOffer.id);
              setPopupOffer(null);
              handleOpenOffer(slug);
            }}
          />
        )}

      {/* Onboarding tour guide overlay */}
      
        {showOnboarding && (
          <OnboardingTour
            activeTab={activeTab as any}
            setActiveTab={(tab) => handleSetTab(tab as any, true)}
            onClose={() => {
              setShowOnboarding(false);
              if (userId) {
                localStorage.setItem(getOnboardingTourStorageKey(userId), 'true');
              }
              if (userId && !isGuestSandbox) {
                saveUserProfile(userId, userName, undefined, userEmail || undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined, true);
              }
            }}
          />
        )}

        {/* The robot: explains each tab once, and says what is new when a tab gains a feature. */}
        <GuideEntry tab={activeTab} userId={userId} lang={lang} suppressed={showOnboarding || isQuizLocked || showPostRegisterModal} />
      

      {/* Beautiful Forced/Manual Welcoming Login Screen Overlay - Only for guests */}
        {authRedirectQuizId && !authContext.isAuthenticated && (!userId || userId.startsWith('user-guest')) && (
          <WelcomeAuthOverlay
            authRedirectQuizId={authRedirectQuizId}
            quizzes={quizzes}
            lang={lang}
            userName={userName}
            setUserName={(name) => {
              setUserName(name);
              localStorage.setItem('quiz_userName', name);
            }}
            loginRedirectTab={loginRedirectTab}
            onGoogleLogin={handleGoogleLogin}
            onClose={() => {
              const isAuthQuiz = authRedirectQuizId !== 'login-trigger';
              if (isAuthQuiz && authRedirectQuizId) {
                setActiveQuizId(authRedirectQuizId);
                window.history.pushState(null, '', `${getAppBasePath()}quizzes/${authRedirectQuizId}`);
              }
              authRedirectQuizIdRef.current = null;
              setAuthRedirectQuizId(null);
              setLoginRedirectTab(null);
            }}
            onContinueAsGuest={(quizId) => {
              authRedirectQuizIdRef.current = null;
              setAuthRedirectQuizId(null);
              setLoginRedirectTab(null);
              setActiveQuizId(quizId);
              window.history.pushState(null, '', `${getAppBasePath()}quizzes/${quizId}`);
            }}
          />
        )}
      

      {/* Google Pop-up Blocked Fallback/troubleshooter Modal */}
      
        <PopupBlockedModal
          isOpen={popupBlocked}
          lang={lang}
          onClose={() => setPopupBlocked(false)}
        />
      

      {/* Firebase Network Request Failed Troubleshooter Modal */}
      
        <NetworkFailedModal
          isOpen={networkFailedError}
          lang={lang}
          onClose={() => setNetworkFailedError(false)}
          onActivateLocalSandboxMode={() => {
            setNetworkFailedError(false);
            activateLocalSandboxMode();
          }}
          onRetryConnecting={() => {
            setNetworkFailedError(false);
            handleGoogleLogin();
          }}
        />
      

      {/* Share Modal overlay */}
      
        {sharingQuiz && (
          <ShareModal
            quizId={sharingQuiz.id}
            quizTitle={sharingQuiz.title}
            quizDescription={sharingQuiz.description}
            onClose={() => setSharingQuiz(null)}
          />
        )}
      

      <React.Suspense fallback={null}>
        <AuthModal
          isOpen={isAuthModalOpen}
          onClose={() => {
            authContext.clearPasswordRecovery();
            setIsAuthModalOpen(false);
          }}
          initialMode={authModalMode}
        />
      </React.Suspense>

      
        {isSidebarMounted && !isQuizLocked && (
          <OverlayPortal>
            {/* Backdrop */}
            <div 
              
              
              
              className={`quizspace-sidebar-backdrop fixed inset-0 z-[9998] cursor-pointer bg-black/35 ${isSidebarOpen ? 'is-open' : 'is-closing'}`}
              onClick={() => setIsSidebarOpen(false)} 
            />

            {/* Sidebar Slide-in Panel */}
            <div
              id="quizspace-primary-sidebar"
              ref={sidebarPanelRef}
              role="dialog"
              aria-modal="true"
              aria-label={lang === 'ar' ? 'القائمة الرئيسية' : 'Primary navigation'}
              tabIndex={-1}
              className={`liquid-sidebar quizspace-sidebar-panel fixed inset-y-0 ${lang === 'ar' ? 'right-0' : 'left-0'} z-[9999] w-64 h-[100dvh] flex flex-col overflow-hidden transform-gpu shadow-2xl ${isSidebarOpen ? 'is-open' : 'is-closing'}`}
              style={{
                backfaceVisibility: 'hidden',
                isolation: 'isolate',
                ['--sidebar-start-x' as string]: lang === 'ar' ? '100%' : '-100%',
              }}
            >
              <Sidebar 
                currentTab={activeTab} 
                setTab={(tab) => { handleSetTab(tab); setIsSidebarOpen(false); }} 
                lang={lang} 
                onLogout={handleGoogleLogout} 
                userName={userName} 
                unreadMessagesCount={unreadMessagesCount} 
                isPremium={isUserPremium}
                planName={userPlanName}
                canUseWhiteboard={whiteboardAccess}
                userEmail={userEmail}
                photoUrl={userPhoto}
                isAdmin={isAdminUser}
                pendingPaymentCount={pendingPaymentCount}
                badgeTier={(userStats as any)?.badgeTier}
                nameColor={(userStats as any)?.nameColor}
                badgeColor={(userStats as any)?.badgeColor}
                onClose={() => setIsSidebarOpen(false)}
              />
            </div>
          </OverlayPortal>
        )}
      

      {/* Support button removed as requested */}
      
        <PostRegisterOnboardingModal
          isOpen={showPostRegisterModal}
          onClose={() => setShowPostRegisterModal(false)}
          userId={userId}
          initialName={userName}
          onSaveName={(newName) => {
            setUserName(newName);
            localStorage.setItem('quiz_userName', newName);
          }}
          lang={lang}
          onSelectPlan={(plan) => {
            if (plan === 'free') {
              handleSetTab('profile');
            } else {
              handleSetTab('billing');
            }
          }}
        />

        {/* Real-time Admin Payment Alert Toast */}
        {isAdminUser && <AdminPaymentNotificationToast
          alert={paymentAlert}
          alerts={paymentAlerts}
          pendingPaymentCount={pendingPaymentCount}
          onDismiss={dismissPaymentAlert}
          onDismissAlert={dismissPaymentAlertById}
          onNavigateToPayments={() => {
            handleSetTab('admin');
            window.location.hash = '#/admin/subscriptions';
            if (typeof window !== 'undefined') {
              window.dispatchEvent(new CustomEvent('quizspace-navigate-admin-tab', {
                detail: { tab: 'subscriptions', subTab: 'payments' }
              }));
            }
          }}
          lang={lang}
        />}
        </>
      )}
    
    </>
  );
}
