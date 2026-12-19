import type React from 'react';
import { useEffect, useRef } from 'react';
import { PLACEHOLDER_AVATAR } from '../constants/profileAssets';
import { getUserProfileStats, readCachedProfileStats, readMembershipOnce, saveUserProfile } from '../lib/db';
import { shouldSyncProfileRow } from '../lib/profileWriteGuard';
import { generateCoolStudentName } from '../lib/nameGenerator';
import { getOrCreateGuestIdentity } from '../lib/guestIdentity';
import { playNotificationSound } from '../lib/sound';
import { pushNotificationsManager } from '../lib/pushNotifications';
import { registerPushNotifications } from '../lib/pushManager';
import { supabase } from '../lib/supabaseClient';
import { isBootstrapTimeout, withBootstrapTimeout } from '../lib/bootstrapTimeout';
import type { UserStats } from '../types';

const BOOTSTRAP_REQUEST_TIMEOUT_MS = 5_000;
/**
 * How long the first paint waits for the heavy stats read before releasing the shell.
 *
 * This is a paint budget, not a read deadline: the read itself keeps running and paints when it
 * lands (see the catch below). A cold bundle on this page takes five to nine seconds, so 800 ms
 * could never be the read's deadline - treating it as one threw away numbers that arrived a
 * second later and left the profile on dashes for three loads in a row.
 */
const STATS_BOOTSTRAP_BUDGET_MS = 800;
/**
 * The whole account bootstrap, from the auth event to the stats it fills in. Nothing may wait on it
 * longer than this: past the deadline the shell shows an error with a retry instead of its skeleton.
 */
const STATS_BOOTSTRAP_DEADLINE_MS = 60_000;

/** Stops one slow request from holding the loading screen; the request itself keeps running. */
export { withBootstrapTimeout };

/**
 * Retries a read with backoff inside one total budget. A slow network is then slow, not
 * broken: the timeout only surfaces once every attempt in the budget is spent.
 */
export async function withRetryBudget<T>(
  run: () => Promise<T>,
  budgetMs = BOOTSTRAP_REQUEST_TIMEOUT_MS,
  delays: number[] = [200, 500, 1_200],
): Promise<T> {
  const deadline = Date.now() + budgetMs;
  let lastError: unknown;
  for (let attempt = 0; ; attempt += 1) {
    const remaining = deadline - Date.now();
    if (remaining <= 0) break;
    try {
      return await withBootstrapTimeout(run(), remaining);
    } catch (e) {
      lastError = e;
      const wait = delays[Math.min(attempt, delays.length - 1)];
      if (Date.now() + wait >= deadline) break;
      await new Promise((resolve) => setTimeout(resolve, wait));
    }
  }
  throw lastError instanceof Error ? lastError : new Error('BOOTSTRAP_REQUEST_TIMEOUT');
}

type Setter<T> = (value: T | ((current: T) => T)) => void;

export interface AuthBootstrapOptions {
  lang: 'ar' | 'en';
  getAppBasePath: () => string;
  authRedirectQuizIdRef: React.MutableRefObject<string | null>;
  loginRedirectTabRef: React.MutableRefObject<string | null>;
  setLoginRedirectTab: (value: string | null) => void;
  setActiveTab: (value: string) => void;
  setUrlProfileId: (value: string | null) => void;
  setActiveQuizId: (value: string | null) => void;
  setAuthRedirectQuizId: (value: string | null) => void;
  setUserId: (value: string) => void;
  setUserName: (value: string) => void;
  setUserEmail: (value: string | null) => void;
  setUserPhoto: (value: string | null) => void;
  setUserCustomId: (value: string | null) => void;
  setIsUserPremium: (value: boolean) => void;
  setUserPlanName: (value: string) => void;
  setIsGuestSandbox: (value: boolean) => void;
  setIsStatsLoaded: (value: boolean) => void;
  /** Called when the account bootstrap could not finish, so the shell can offer a retry. */
  setStatsBootstrapError: (message: string | null) => void;
  setUserStats: (value: UserStats | null) => void;
  setCompletions: Setter<any[]>;
  setShowPushBanner: (value: boolean) => void;
  setShowPostRegisterModal: (value: boolean) => void;
  normalizeUserPhoto: (value: unknown) => string | null;
}

/**
 * Whether an auth event should read the profile stats again.
 *
 * A cold load fires several auth events for the same signed-in account, and each one used to start
 * the whole stats bundle again: enhanced profile, membership, badge, quizzes, completions, follows.
 * The read belongs to the account, not to the event, so it runs once per page load per user id. A
 * different id is a real identity change and still reads.
 */
export function shouldReadProfileStats(lastReadUserId: string | null, nextUserId: string | null | undefined): boolean {
  return Boolean(nextUserId) && nextUserId !== lastReadUserId;
}

export function useAuthBootstrap(options: AuthBootstrapOptions) {
  const {
    lang, getAppBasePath, authRedirectQuizIdRef, loginRedirectTabRef, setLoginRedirectTab,
    setActiveTab, setUrlProfileId, setActiveQuizId, setAuthRedirectQuizId, setUserId, setUserName,
    setUserEmail, setUserPhoto, setUserCustomId, setIsUserPremium, setUserPlanName, setIsGuestSandbox,
    setIsStatsLoaded, setStatsBootstrapError, setUserStats, setCompletions, setShowPushBanner,
    setShowPostRegisterModal, normalizeUserPhoto,
  } = options;

  // Which account the stats read has already been spent on this page load. A ref, not state: the
  // guard must hold across the auth callbacks without causing a render.
  const statsReadForUserRef = useRef<string | null>(null);

  // Which account's row this page load has already written. Supabase reports an auth event for
  // reasons that have nothing to do with the profile (a token refresh, a restored session, a
  // session broadcast), and every one of them used to reach the same profile write below. Measured
  // live on an untouched page: eight writes in one idle minute. The row holds the account's name and
  // email, which cannot drift while the page sits there, so one write per account per page load is
  // the whole job.
  const profileSyncedForRef = useRef<string | null>(null);

  // Sync Google Auth State changes
  useEffect(() => {
    // Settling is one-way and idempotent: whichever path finishes first releases the shell, and the
    // deadline below guarantees that something always does, even if no auth event ever arrives.
    let statsSettled = false;
    let statsDeadline = 0;
    const settleStats = () => {
      if (statsSettled) return;
      statsSettled = true;
      window.clearTimeout(statsDeadline);
      setIsStatsLoaded(true);
    };
    setStatsBootstrapError(null);
    statsDeadline = window.setTimeout(() => {
      if (statsSettled) return;
      console.error('[QuizSpace] the account bootstrap did not finish in time');
      setStatsBootstrapError('stats');
      settleStats();
    }, STATS_BOOTSTRAP_DEADLINE_MS);

    const localUserId = localStorage.getItem('quiz_userId');
    const isLocalSandbox = localStorage.getItem('quiz_isLocalSandbox') === 'true';
    const localAuthToken = localStorage.getItem('local_auth_token');

    // Only the explicitly-marked read-only sandbox may restore local state.
    // A legacy browser token is not a Supabase session and must never unlock
    // server-backed features, balances, classrooms, or daily challenges.
    if (localAuthToken) localStorage.removeItem('local_auth_token');
    if (localUserId && isLocalSandbox && localUserId.startsWith('user-guest-')) {
      setIsGuestSandbox(true);
      const savedName = localStorage.getItem('quiz_userName') || generateCoolStudentName(lang);
      const savedEmail = localStorage.getItem('quiz_userEmail') || 'local.student@spacequiz.local';
      setUserId(localUserId);
      setUserName(savedName);
      setUserEmail(savedEmail);
      
      const savedPhoto = localStorage.getItem('quiz_userPhoto');
      if (savedPhoto) {
        const normalizedPhoto = normalizeUserPhoto(savedPhoto);
        setUserPhoto(normalizedPhoto);
        if (normalizedPhoto && normalizedPhoto !== savedPhoto) localStorage.setItem('quiz_userPhoto', normalizedPhoto);
      }

      // Async load their actual Postgres statistics
      getUserProfileStats(localUserId).then(stats => {
        if (stats) {
          setUserStats(stats);
          setIsUserPremium(!!stats.isPremium);
          setUserPlanName(stats.planName || '');
          if (stats.photoURL) {
            const normalizedPhoto = normalizeUserPhoto(stats.photoURL);
            setUserPhoto(normalizedPhoto);
            if (normalizedPhoto) localStorage.setItem('quiz_userPhoto', normalizedPhoto);
          }
          if (stats.customId) {
            setUserCustomId(stats.customId);
          }
          if (stats.completions) {
            setCompletions(stats.completions);
          }
        }
      }).catch(e => {
        console.warn('Error loading custom local stats:', e);
      }).finally(() => {
        settleStats();
      });
      return;
    }

    let authSyncGeneration = 0;
    const { data: authListener } = supabase.auth.onAuthStateChange((_event, session) => {
      const generation = ++authSyncGeneration;
      // Never await Supabase/database work directly inside onAuthStateChange.
      // Holding the auth callback lock can make native signInWithIdToken appear
      // to hang immediately after the Google account picker returns.
      window.setTimeout(() => {
        void (async () => {
          try {
          if (generation !== authSyncGeneration) return;
          const user = session?.user as any;
      const isEmailIdentity = Boolean(
        user?.app_metadata?.provider === 'email' ||
        user?.identities?.some((identity: any) => identity.provider === 'email'),
      );
      if (user && !user.email_confirmed_at && isEmailIdentity) {
        await supabase.auth.signOut({ scope: 'local' });
        settleStats();
        return;
      }
      if (user) {
        // Authenticated user
        setIsGuestSandbox(false);
        let finalName = user.user_metadata?.name || user.user_metadata?.full_name;
        if (!finalName) {
          const emailPrefix = user.email?.split('@')[0] || '';
          const hasAlphanumericOnly = /^[a-zA-Z0-9._%+-]+$/.test(emailPrefix);
          const containsDeveloperKeywords = 
            emailPrefix.toLowerCase().includes('jobadawy') || 
            emailPrefix.toLowerCase().includes('badawy') || 
            emailPrefix.toLowerCase().includes('youssef') || 
            emailPrefix.toLowerCase().includes('yousef') ||
            emailPrefix.toLowerCase().includes('yo01009950871');
          
          const localSavedName = localStorage.getItem('quiz_userName');
          if (localSavedName && localSavedName !== 'طالب متميز' && localSavedName !== 'طالب زائر' && !localSavedName.toLowerCase().includes('jobadawy') && !localSavedName.toLowerCase().includes('badawy')) {
            finalName = localSavedName;
          } else if (emailPrefix && !hasAlphanumericOnly && !containsDeveloperKeywords) {
            finalName = emailPrefix;
          } else {
            // Generate a cool Arabic/English random student name instead of email prefix or ID
            finalName = generateCoolStudentName(lang);
          }
        }

        setUserId(user.id);
        setUserName(finalName);
        setUserEmail(user.email || null);
        // Don't set photo from auth metadata here — wait for getUserProfileStats
        // to load the user's actual chosen photo from the DB
        const savedLocalPhoto = localStorage.getItem('quiz_userPhoto');
        if (savedLocalPhoto) {
          const normalizedPhoto = normalizeUserPhoto(savedLocalPhoto);
          setUserPhoto(normalizedPhoto);
          if (normalizedPhoto && normalizedPhoto !== savedLocalPhoto) localStorage.setItem('quiz_userPhoto', normalizedPhoto);
        }
        localStorage.setItem('quiz_userId', user.id);
        localStorage.setItem('quiz_userName', finalName);

        let onboarded = localStorage.getItem(`quiz_profile_onboarded_${user.id}`);
        if (!onboarded) {
          try {
            const { data: userRow } = await withBootstrapTimeout(supabase.from('users').select('onboarded').eq('uid', user.id).maybeSingle());
            if (userRow?.onboarded) {
              localStorage.setItem(`quiz_profile_onboarded_${user.id}`, 'true');
              onboarded = 'true';
            }
          } catch (e) {
            console.error("Error checking onboarding status:", e);
          }
        }
        
        // The onboarding modal is opened only after the authenticated profile
        // and initial stats have finished loading. Rendering it during the
        // auth callback can mask a valid login with a runtime/bootstrap error.

        // Success logged in chime sound (explicit sign-in only, not cold page refresh)
        if (_event === 'SIGNED_IN') {
          playNotificationSound('chime');
        }

        const basePath = getAppBasePath();
        // Check if there was a quiz click waiting for login
        const pendingQuizId = authRedirectQuizIdRef.current;
        if (pendingQuizId && pendingQuizId !== 'login-trigger') {
          authRedirectQuizIdRef.current = null;
          setAuthRedirectQuizId(null);
          setActiveQuizId(pendingQuizId);
          window.history.pushState(null, '', `${basePath}#/quiz/${pendingQuizId}`);
        } else if (pendingQuizId === 'login-trigger') {
          authRedirectQuizIdRef.current = null;
          setAuthRedirectQuizId(null);
        }

        // Check if there was a tab switch waiting for login
        const pendingTab = loginRedirectTabRef.current;
        if (pendingTab) {
          loginRedirectTabRef.current = null;
          setLoginRedirectTab(null);
          setActiveTab(pendingTab);
          if (pendingTab === 'profile') {
            setUrlProfileId(user.id);
            window.history.pushState(null, '', `${basePath}#/profile/${user.id}`);
          } else {
            setUrlProfileId(null);
            window.history.pushState(null, '', basePath);
          }
        }

        // Sync the profile row, but never hold the first paint for it. On a cold Supabase
        // start this write alone ran past the 5 s bootstrap limit and the loading screen
        // stayed up waiting for it. The write still happens; nothing waits on it now.
        if (shouldSyncProfileRow(profileSyncedForRef.current, user.id)) {
          profileSyncedForRef.current = user.id;
          void withBootstrapTimeout(saveUserProfile(user.id, finalName, undefined, user.email || undefined))
            .catch((e) => console.error('Error setting user profile: ', e));
        }

        // The full stats read is the heavy one (several queries). Give it a short budget so
        // a cold start cannot hold the screen; the fallback below fills the real numbers in
        // the background when it overruns.
        // Paint the last profile we saw before asking for a fresh one, so a slow row never
        // means an empty header. The fresh read below replaces these numbers when it lands.
        const cachedStats = readCachedProfileStats(user.id);
        if (cachedStats) {
          setUserStats(cachedStats);
          setIsUserPremium(!!cachedStats.isPremium);
          setUserPlanName(cachedStats.planName || '');
        }

        const shouldReadStats = shouldReadProfileStats(statsReadForUserRef.current, user.id);

        // Started once, outside the race, so the read that misses the paint budget can still paint.
        const statsRead = shouldReadStats ? getUserProfileStats(user.id) : null;
        // Stamped when the read starts, not when it lands. The read belongs to the account for this
        // page load, and the shared copy only holds it for a short window: an auth event that arrived
        // after that window (a token refresh on a long-lived tab) used to start the whole bundle
        // again. A read that actually fails clears the stamp in the catch below, so a real failure
        // still gets its retry.
        if (statsRead) statsReadForUserRef.current = user.id;
        try {
          const stats = statsRead
            ? await withBootstrapTimeout(statsRead, STATS_BOOTSTRAP_BUDGET_MS, 'profile-stats')
            : null;
          if (stats) {
            // Stamped only once a read came back with data. A read that threw or ran out of budget
            // leaves the ref alone, so the next auth event tries again - and with the shared read and
            // the kept failure entry that retry joins the read already in flight instead of paying
            // for the bundle again. Stamping up front would turn one slow load into a page that shows
            // empty stats until someone reloads.
            statsReadForUserRef.current = user.id;
            setUserStats(stats);
            setIsUserPremium(!!stats.isPremium);
            setUserPlanName(stats.planName || '');
            if (stats.photoURL) {
            const normalizedPhoto = normalizeUserPhoto(stats.photoURL);
            setUserPhoto(normalizedPhoto);
            if (normalizedPhoto) localStorage.setItem('quiz_userPhoto', normalizedPhoto);
          } else if (user.user_metadata?.avatar_url) {
            // Fallback: use Google/GitHub avatar if user hasn't set a custom one
            const normalizedPhoto = normalizeUserPhoto(user.user_metadata.avatar_url);
            setUserPhoto(normalizedPhoto);
            if (normalizedPhoto) localStorage.setItem('quiz_userPhoto', normalizedPhoto);
          } else {
            // The photo is unknown, not absent: show one fixed placeholder and do not save it,
            // so a slow read cannot turn their avatar into a random cartoon or outlive the read.
            setUserPhoto(normalizeUserPhoto(PLACEHOLDER_AVATAR));
          }
            if (stats.customId) {
              setUserCustomId(stats.customId);
            }
            if (stats.completions) {
              setCompletions(stats.completions);
            }
          }
        } catch (e) {
          // A miss of the paint budget is not a failure. The read is still running and paints below;
          // the budget is a few hundred milliseconds and the bundle is several round trips, so a
          // miss is what a healthy cold load looks like. Logging it as an error is what made a
          // working page read as broken in the console.
          if (isBootstrapTimeout(e)) {
            console.info('[QuizSpace] profile stats did not make the first paint; painting when they land');
          } else {
            console.error("Error getting user profile stats: ", e);
            // The read itself failed, so these numbers are not on their way: let the next auth event
            // ask again instead of waiting for a page reload.
            statsReadForUserRef.current = null;
          }
          // The read missed the paint budget; it is still running. Paint it when it lands instead of
          // asking for it again: a second call inside the single-flight's failure backoff is answered
          // with the previous rejection, which is how a retry ladder here could never recover.
          if (statsRead) {
            void statsRead.then((late) => {
              // A newer auth event owns the screen now. Its numbers are fresher than this promise's,
              // so the older result loses: generation is the counter the callback took at entry and
              // every later event increments it.
              if (!late || generation !== authSyncGeneration) return;
              statsReadForUserRef.current = user.id;
              setUserStats(late);
              setIsUserPremium(!!late.isPremium);
              setUserPlanName(late.planName || '');
              if (late.completions) setCompletions(late.completions);
              if (late.photoURL) {
                const normalizedPhoto = normalizeUserPhoto(late.photoURL);
                setUserPhoto(normalizedPhoto);
                if (normalizedPhoto) localStorage.setItem('quiz_userPhoto', normalizedPhoto);
              }
            }).catch(() => { /* the dashes and the next auth event's read still stand */ });
          }
          // The plan is one light call and decides what a paying member sees, so it is worth asking
          // for on its own rather than waiting for the heavy bundle.
          void (async () => {
            try {
              const { data: membershipData } = await readMembershipOnce(user.id);
              const membership = Array.isArray(membershipData) ? membershipData[0] : membershipData;
              if (membership && !membership.is_expired) {
                setIsUserPremium(!!membership.is_premium);
                setUserPlanName(membership.plan_name || '');
              }
            } catch { /* the late paint above still applies */ }
          })();
        } finally {
          registerPushNotifications(user.id).then((permission) => {
            pushNotificationsManager.setPermissionStatus(permission);
            if (permission === 'granted') {
              setShowPushBanner(false);
            }
          });
          settleStats();
          if (!onboarded) setShowPostRegisterModal(true);
        }
          } else {
            // Signed out: forget which account the stats were read for, so signing back in during the
            // same page load reads the profile again instead of showing what was left in memory.
            statsReadForUserRef.current = null;
            setIsUserPremium(false);
            setUserPlanName('');
            setUserPhoto(null);
            setIsGuestSandbox(true);
            // Signed out: the next sign-in is a different session and earns its own sync.
            profileSyncedForRef.current = null;
        // Guest user fallback - do not reuse a real account id without an
        // active Supabase session, otherwise writes can fail or look signed in.
        let storedUserId = localStorage.getItem('quiz_userId');
        let storedUserName = localStorage.getItem('quiz_userName');
        const guestIdentity = getOrCreateGuestIdentity(lang);
        if (!storedUserId || !/^user-guest-[A-HJ-NP-Z2-9]{6}$/i.test(storedUserId)) {
          storedUserId = guestIdentity.id;
          localStorage.setItem('quiz_userId', storedUserId);
        }
        if (!storedUserName || storedUserName === 'طالب متميز' || storedUserName === 'طالب زائر') {
          storedUserName = guestIdentity.name;
          localStorage.setItem('quiz_userName', storedUserName);
        }
            setUserId(storedUserId);
            setUserName(storedUserName);
            settleStats();
          }
          } catch (error) {
            // Anything that goes wrong in here used to leave the shell on its skeleton for good.
            console.error('[QuizSpace] the account bootstrap failed', error instanceof Error ? error.message : 'unknown');
            setStatsBootstrapError('stats');
          } finally {
            settleStats();
          }
        })();
            }, 0);
    });
    return () => {
      window.clearTimeout(statsDeadline);
      authListener.subscription.unsubscribe();
    };
  }, []);  // Initialize Account and check URL routes on start
}
