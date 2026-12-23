import { createContext, useCallback, useContext, useEffect, useRef, useState } from 'react';
import { clearCachedProfileStats, readCachedProfileStats, removeCurrentDevicePushSubscription, resetAdminNotificationCache } from '../lib/db';
import { supabase } from '../lib/supabaseClient';
import { PLACEHOLDER_AVATAR, getDefaultAvatar } from '../constants/profileAssets';
import type { Session, User } from '@supabase/supabase-js';
import { isStrongPassword, passwordRequirementMessage } from '../lib/passwordPolicy';
import { getAuthRedirectUrl } from '../lib/authRedirect';
import { reloadOnceAfterSignIn } from '../lib/signInReload';
import { SITE_URL } from '../lib/siteUrl';
import { BOOTSTRAP_TIMEOUT_MS, withBootstrapTimeout } from '../lib/bootstrapTimeout';
import { requestGoogleIdToken } from '../lib/googleIdentity';
import { Capacitor } from '@capacitor/core';
import { ErrorCode, GoogleSignIn } from '@capawesome/capacitor-google-sign-in';
import { useSessionPulse } from '../hooks/useSessionPulse';
import {
  registerDeviceSession,
  verifySecurityCode,
  type RegisterResult,
} from '../lib/accountSecurity';

// The suspension flag is polled on an interval and on every visibility change, and each
// poll is a full round trip to a slow endpoint. Share one request per user for a short
// window so overlapping checks do not stack up.
const suspensionCache = new Map<string, { at: number; promise: Promise<boolean> }>();
function fetchSuspensionFlag(uid: string): Promise<boolean> {
  const now = Date.now();
  const hit = suspensionCache.get(uid);
  if (hit && now - hit.at < 20_000) return hit.promise;
  const promise = Promise.resolve(supabase
    .from('users')
    .select('is_suspended')
    .eq('uid', uid)
    .maybeSingle())
    .then(({ data }) => data?.is_suspended === true)
    .catch(() => false);
  suspensionCache.set(uid, { at: now, promise });
  return promise;
}

export interface AppUser {
  uid: string;
  email: string;
  name: string;
  photoURL?: string;
  customId?: string;
  isPremium?: boolean;
  planName?: string;
  /**
   * False when the plan could not be read and nothing was cached to stand in for
   * it. Undefined means the server answered, so [isPremium] is the truth.
   */
  planKnown?: boolean;
  isSuspended?: boolean;
}

interface AuthContextType {
  user: AppUser | null;
  session: Session | null;
  isAuthenticated: boolean;
  loading: boolean;
  /**
   * Set when the session check could not finish in time. Every page waits on that check, so this is
   * what turns a dead request into a screen with a retry instead of a spinner that never ends.
   */
  bootstrapError: string | null;
  /** How many session checks in a row have failed; the screen says more after the second. */
  bootstrapFailures: number;
  // MFA (2FA) - uses Supabase's built-in TOTP MFA, not a hand-rolled implementation.
  mfaRequired: boolean;
  /** Unified (web+app) second-factor challenge for this browser, when pending. */
  securityChallenge: RegisterResult | null;
  /** Scheduled account deletion the member can still cancel, when present. */
  deletionScheduled: RegisterResult['deletion'];
  refreshSecurity: (force?: boolean) => Promise<RegisterResult | null>;
  accountBlockedMessage: string | null;
  passwordRecovery: boolean;
  clearPasswordRecovery: () => void;
  signUp: (email: string, password: string, name: string) => Promise<void>;
  signIn: (email: string, password: string) => Promise<{ status: 'SUCCESS' | 'MFA_REQUIRED' }>;
  signInWithGoogle: () => Promise<boolean>;
  verifyEmailCode: (email: string, code: string) => Promise<void>;
  resendEmailVerification: (email: string) => Promise<void>;
  verifyRecoveryCode: (email: string, code: string) => Promise<void>;
  requestPasswordReset: (email: string) => Promise<void>;
  updatePassword: (password: string) => Promise<void>;
  verifyMfaCode: (code: string) => Promise<void>;
  enrollMfa: () => Promise<{ qrCode: string; secret: string; factorId: string }>;
  confirmMfaEnrollment: (factorId: string, code: string) => Promise<void>;
  signOut: () => Promise<void>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);
let nativeGoogleInitialized = false;

function withAuthTimeout<T>(promise: Promise<T>, timeoutMs: number, code: string): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = window.setTimeout(() => reject(new Error(code)), timeoutMs);
    promise.then(
      (value) => {
        window.clearTimeout(timer);
        resolve(value);
      },
      (error) => {
        window.clearTimeout(timer);
        reject(error);
      },
    );
  });
}

import { resolveAvatarSync } from '../lib/avatarSync';

const APP_USER_COLUMNS = 'uid, email, name, photo_url, custom_id, is_premium, plan_name, renewal_date, is_lifetime, is_founder';
const ACCOUNT_SUSPENDED_MESSAGE = 'تعذر الوصول إلى هذا الحساب حالياً. تم إيقاف الحساب لمراجعة حالة الاستخدام. إذا كنت ترى أن هذا حدث بالخطأ، تواصل مع الدعم لمساعدتك.';

function accountSuspendedError(): Error & { code: string } {
  const error = new Error(ACCOUNT_SUSPENDED_MESSAGE) as Error & { code: string };
  error.code = 'ACCOUNT_SUSPENDED';
  return error;
}

// Boot, the auth state listener and the visibility re-check can all ask for the same app
// user within a second of each other. Each copy is a separate round trip, and on a slow
// link they stack until the profile screen finally paints. Share one in-flight request.
const appUserInFlight = new Map<string, Promise<AppUser>>();
const appUserResolved = new Map<string, { at: number; user: AppUser }>();
const APP_USER_TTL_MS = 20_000;
function fetchAppUser(authUser: User): Promise<AppUser> {
  const inFlight = appUserInFlight.get(authUser.id);
  if (inFlight) return inFlight;
  const cached = appUserResolved.get(authUser.id);
  if (cached && Date.now() - cached.at < APP_USER_TTL_MS) return Promise.resolve(cached.user);
  const promise = fetchAppUserUncached(authUser);
  appUserInFlight.set(authUser.id, promise);
  const settle = (user?: AppUser) => {
    if (appUserInFlight.get(authUser.id) === promise) appUserInFlight.delete(authUser.id);
    if (user) appUserResolved.set(authUser.id, { at: Date.now(), user });
  };
  promise.then(settle, () => settle());
  return promise;
}

async function fetchAppUserUncached(authUser: User): Promise<AppUser> {
  const metaName = authUser.user_metadata?.full_name || authUser.user_metadata?.name || authUser.user_metadata?.preferred_username || (authUser.email ? authUser.email.split('@')[0] : '') || 'طالب متميز';
  const metaPhoto = authUser.user_metadata?.avatar_url || authUser.user_metadata?.picture || '';

  const { data: existingUserRow, error: userReadError } = await supabase.from('users').select(`${APP_USER_COLUMNS}, is_suspended`).eq('uid', authUser.id).maybeSingle();
  // A transport/RLS/schema error is not evidence of a free account: surface it so the caller
  // retains a known cached plan. A genuinely missing row is handled as first sign-in below.
  if (userReadError) throw userReadError;
  let data: any = existingUserRow;
  // Only a row we actually read may be written to. A failed read leaves `data` null, and null is
  // not the same as a row with an empty photo.
  const rowRead = Boolean(data);
  if (data?.is_suspended === true) throw accountSuspendedError();

  let resolvedName = data?.name;
  if (!resolvedName || resolvedName === 'طالب متميز') {
    resolvedName = metaName;
  }

  if (!data) {
    const newUser = {
      uid: authUser.id,
      email: authUser.email || '',
      name: resolvedName,
      photo_url: metaPhoto,
      plan_name: 'Free',
      is_premium: false,
      is_suspended: false,
      custom_id: '',
      is_lifetime: false,
      is_founder: false,
      renewal_date: null,
    };
    const { error: insertError } = await supabase.from('users').insert(newUser);
    if (insertError) throw insertError;
    // The just-inserted row already has the values needed below; do not round-trip to read it back.
    data = newUser;
  }

  // Membership fields live on this same users row. Reading a separate membership RPC here made

  // Membership fields live on this same users row. Reading a separate membership RPC here made
  // every sign-in wait for a second database trip before the app could establish its account state.
  const membershipActive = Boolean(data?.is_premium) && (
    data?.is_lifetime === true ||
    data?.is_founder === true ||
    !data?.renewal_date ||
    new Date(data.renewal_date).getTime() > Date.now()
  );

  // Show an avatar without writing during bootstrap. A default-avatar write here made the third
  // database round trip on the critical sign-in path; later profile editing can persist it.
  const avatar = resolveAvatarSync({
    rowRead,
    rowPhoto: data?.photo_url,
    metaPhoto,
    fallback: getDefaultAvatar(resolvedName),
  });
  const finalPhotoURL = avatar.photoURL;

  return {
    uid: authUser.id,
    email: authUser.email || '',
    name: resolvedName,
    photoURL: finalPhotoURL,
    customId: data?.custom_id || '',
    isPremium: membershipActive,
    planName: membershipActive ? (data?.plan_name || 'Premium') : 'Free',
    // The server answered, so the plan is known from here on. Without this the
    // badge stayed on «بنتأكد من خطتك…» for good after a cold start: the cached
    // path was the only one that ever said the plan was known.
    planKnown: true,
  };
}

const PROFILE_BOOTSTRAP_TIMEOUT_MS = 4_000;

function withTimeout<T>(promise: Promise<T>, timeoutMs: number): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const timer = window.setTimeout(() => reject(new Error('PROFILE_BOOTSTRAP_TIMEOUT')), timeoutMs);
    promise.then(
      (value) => {
        window.clearTimeout(timer);
        resolve(value);
      },
      (error) => {
        window.clearTimeout(timer);
        reject(error);
      },
    );
  });
}

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [user, setUser] = useState<AppUser | null>(null);
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);
  const [mfaRequired, setMfaRequired] = useState(false);
  const [legacyMfaRequired, setLegacyMfaRequired] = useState(false);
  const [securityChallenge, setSecurityChallenge] = useState<RegisterResult | null>(null);
  const [deletionScheduled, setDeletionScheduled] = useState<RegisterResult['deletion']>(null);
  const securityCheckAt = useRef(0);

  // One gate, two systems: legacy Supabase MFA (aal2) and the unified
  // web+app second factor. Either one pending blocks the app.
  useEffect(() => {
    setMfaRequired(legacyMfaRequired || Boolean(securityChallenge?.needsVerification));
  }, [legacyMfaRequired, securityChallenge]);

  const refreshSecurity = useCallback(async (force = false): Promise<RegisterResult | null> => {
    const { data: { session: active } } = await supabase.auth.getSession();
    if (!active?.user) {
      setSecurityChallenge(null);
      setDeletionScheduled(null);
      return null;
    }
    try {
      const result = await registerDeviceSession(force);
      if (result.revoked) {
        await supabase.auth.signOut({ scope: 'local' });
        setSession(null);
        setUser(null);
        setSecurityChallenge(null);
        return result;
      }
      setSecurityChallenge(result.needsVerification ? result : null);
      setDeletionScheduled(result.deletion);
      return result;
    } catch {
      // account_deleted: the grace week ended and the server removed it.
      await supabase.auth.signOut({ scope: 'local' });
      setSession(null);
      setUser(null);
      return null;
    }
  }, []);
  const [passwordRecovery, setPasswordRecovery] = useState(false);
  const [accountBlockedMessage, setAccountBlockedMessage] = useState<string | null>(null);
  const [bootstrapError, setBootstrapError] = useState<string | null>(null);
  const [bootstrapFailures, setBootstrapFailures] = useState(0);

  // A suspended account has to be caught while someone is using the app, and the read that catches it
  // is two round trips: the session, then the users row. It used to run on a bare 30 second interval
  // that never stopped, so a tab left in the background kept asking all night. It now runs on the same
  // visibility-aware poll the rest of the app uses: every 30 seconds while the tab is visible, nothing
  // at all while it is hidden, and once immediately when it becomes visible again, because the hook
  // fires on the visibility change itself rather than on the next tick. A suspended account is
  // therefore caught as the app comes back to the foreground, not up to 30 seconds later.
  const runSuspensionCheck = useCallback(async () => {
    const { data: { session: activeSession } } = await supabase.auth.getSession();
    const activeUserId = activeSession?.user?.id;
    if (!activeUserId) return;
    if (Date.now() - securityCheckAt.current > 25_000) {
      securityCheckAt.current = Date.now();
      void refreshSecurity();
    }
    const suspended = await fetchSuspensionFlag(activeUserId);
    if (suspended) {
      setAccountBlockedMessage(ACCOUNT_SUSPENDED_MESSAGE);
      await supabase.auth.signOut({ scope: 'local' });
      setSession(null);
      setUser(null);
    }
  }, [refreshSecurity]);
  // A suspended member is caught by the shared heartbeat: immediately when the tab comes back, then
  // 30 s while they are interacting and slower once the tab is quiet. The database refuses a
  // suspended account's writes in the meantime, so this only decides how soon they see the message.
  useSessionPulse(runSuspensionCheck);

  useEffect(() => {
    let syncGeneration = 0;
    // A completed sign-in gets one full reload, because the first paint after it can settle at the phone
    // layout that only a manual refresh fixes. These flags describe this page load, not the session.
    let signedOutSeenThisLoad = false;
    let recoveryFlowSeen = false;

    const syncSession = async (nextSession: Session | null) => {
      const generation = ++syncGeneration;
      const nextUser = nextSession?.user;
      const isEmailIdentity = Boolean(
        nextUser?.app_metadata?.provider === 'email' ||
        nextUser?.identities?.some((identity) => identity.provider === 'email'),
      );

      if (!nextSession) signedOutSeenThisLoad = true;

      try {
        if (nextUser && !nextUser.email_confirmed_at && isEmailIdentity) {
          await supabase.auth.signOut({ scope: 'local' });
          setSession(null);
          setUser(null);
          return;
        }

        if (generation !== syncGeneration) return;
        setSession(nextSession);
        if (!nextUser) {
          setUser(null);
          return;
        }

        // Second-factor gates on every session restore and Google sign-in
        // too, not only password sign-in: a restored aal1 session or an
        // untrusted browser must not walk straight in.
        await withTimeout((async () => {
          const { data: aal } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
          if (generation === syncGeneration) {
            setLegacyMfaRequired(aal?.nextLevel === 'aal2' && aal.nextLevel !== aal.currentLevel);
          }
          await refreshSecurity();
        })(), PROFILE_BOOTSTRAP_TIMEOUT_MS).catch(() => undefined);
        try {
          const resolvedUser = await withTimeout(fetchAppUser(nextUser), PROFILE_BOOTSTRAP_TIMEOUT_MS);
          if (generation === syncGeneration) setUser(resolvedUser);
        } catch (error) {
          if (error instanceof Error && (error as Error & { code?: string }).code === 'ACCOUNT_SUSPENDED') {
            setAccountBlockedMessage(ACCOUNT_SUSPENDED_MESSAGE);
            await supabase.auth.signOut({ scope: 'local' });
            setSession(null);
            setUser(null);
            return;
          }
          // A profile-row/RLS failure must not make a valid Auth session look
          // like a failed login. App.tsx has its own guarded stats fallback.
          console.error('Profile bootstrap failed after authentication', error instanceof Error ? error.message : 'unknown');
          if (generation !== syncGeneration) return;
          // Keep the last plan this device showed for this account. The cache is display continuity,
          // not authorization: every paid action is still checked against the server. Do not invent
          // Free when the server did not answer, which briefly mislabels paying members.
          const cachedProfile = readCachedProfileStats(nextUser.id);
          const fallbackName = nextUser.user_metadata?.full_name || nextUser.user_metadata?.name || nextUser.email?.split('@')[0] || 'طالب متميز';
          setUser({
            uid: nextUser.id,
            email: nextUser.email || '',
            name: cachedProfile?.name || fallbackName,
            photoURL: cachedProfile?.photoURL || nextUser.user_metadata?.avatar_url || nextUser.user_metadata?.picture || PLACEHOLDER_AVATAR,
            customId: cachedProfile?.customId || '',
            ...(cachedProfile?.planName ? { planName: cachedProfile.planName } : {}),
            ...(cachedProfile?.isPremium !== undefined ? { isPremium: cachedProfile.isPremium } : {}),
            // Nothing cached on this device and no answer from the server: the
            // plan is unknown, not Free. A first visit must not paint a paying
            // member as Free while the read is still in flight.
            planKnown: cachedProfile?.isPremium !== undefined,
          });
          // Refresh once in the background. This request is deliberately not awaited by sign-in.
          fetchAppUser(nextUser).then((lateUser) => { if (generation === syncGeneration) setUser(lateUser); }).catch(() => {});
        }
      } finally {
        if (generation === syncGeneration) setLoading(false);
      }
    };

    const handleOAuthRedirectTokens = async (rawUrl: string) => {
      try {
        const callbackUrl = new URL(rawUrl);
        const authorizationCode = callbackUrl.searchParams.get('code');
        if (authorizationCode) {
          const { error } = await supabase.auth.exchangeCodeForSession(authorizationCode);
          if (error) throw error;
        }

        const hash = callbackUrl.hash;
        if (hash && hash.includes('access_token')) {
          const params = new URLSearchParams(hash.replace(/^#/, ''));
          const accessToken = params.get('access_token');
          const refreshToken = params.get('refresh_token');
          if (accessToken && refreshToken) {
            const isRecovery = params.get('type') === 'recovery';
            await supabase.auth.setSession({ access_token: accessToken, refresh_token: refreshToken });
            if (isRecovery) setPasswordRecovery(true);
          }
        }

        if (authorizationCode || hash.includes('access_token')) {
          window.history.replaceState({}, document.title, `${callbackUrl.pathname}${callbackUrl.search}`);
          if (!callbackUrl.hash.includes('type=recovery')) {
            window.history.pushState(null, '', '/');
            // Coming back from the OAuth redirect is a sign-in too: same single reload, same guard.
            reloadOnceAfterSignIn();
          }
        }
      } catch (error) {
        console.error('OAuth callback could not be completed', error);
      }
    };

    const initialUrl = window.location.href;
    // The session check every page waits on. It gets a deadline, a catch and a finally that always
    // releases the app: a request that never answers used to look exactly like a slow one, forever,
    // and the only thing a person could do was reload into the same wait.
    const runSessionBootstrap = async () => {
      setBootstrapError(null);
      setLoading(true);
      try {
        // A failed OAuth callback is not a reason to give up on the session below; it is best effort.
        await withBootstrapTimeout(handleOAuthRedirectTokens(initialUrl), BOOTSTRAP_TIMEOUT_MS, 'oauth-redirect')
          .catch((error) => console.warn('OAuth callback could not be completed in time', error));
        const { data } = await withBootstrapTimeout(supabase.auth.getSession(), BOOTSTRAP_TIMEOUT_MS, 'get-session');
        await withBootstrapTimeout(syncSession(data?.session ?? null), BOOTSTRAP_TIMEOUT_MS, 'sync-session');
        setBootstrapFailures(0);
      } catch (error) {
        console.error('[QuizSpace] the session check did not finish', error instanceof Error ? error.message : 'unknown');
        setBootstrapFailures((failures) => failures + 1);
        setBootstrapError('session');
      } finally {
        setLoading(false);
      }
    };
    void runSessionBootstrap();

    const { data: listener } = supabase.auth.onAuthStateChange((event, nextSession) => {
      if (event === 'PASSWORD_RECOVERY') {
        recoveryFlowSeen = true;
        setPasswordRecovery(true);
      }
      if (event === 'SIGNED_OUT') {
        setPasswordRecovery(false);
        // Nothing about the signed-out account stays on the device, including the cached profile
        // numbers a shared browser could otherwise paint for the next person.
        clearCachedProfileStats();
      }
      // Signing in from a signed-out page, by Google or by email and password, is the transition that
      // gets the reload. A restored session on load arrives as INITIAL_SESSION, so a refresh never does.
      if (event === 'SIGNED_IN' && nextSession && !recoveryFlowSeen && signedOutSeenThisLoad) {
        reloadOnceAfterSignIn();
      }
      // Supabase recommends not awaiting network/database work directly in
      // the auth callback; defer it to avoid blocking the session lock.
      window.setTimeout(() => { void syncSession(nextSession); }, 0);
    });

    // The check itself is declared above, next to the polling hook that runs it. Window focus still
    // triggers one, for the desktop case where two windows are both visible and no visibility change
    // fires at all.
    const onFocus = () => { if (document.visibilityState === 'visible') void runSuspensionCheck(); };
    window.addEventListener('focus', onFocus);

    return () => {
      void listener.subscription.unsubscribe();
      window.removeEventListener('focus', onFocus);
    };
  }, []);

  const signUp = async (email: string, password: string, name: string) => {
    if (!isStrongPassword(password)) {
      throw new Error(passwordRequirementMessage('ar'));
    }

    const redirectTo = getAuthRedirectUrl(SITE_URL, '/');

    const { data, error } = await supabase.auth.signUp({
      email,
      password,
      options: {
        data: { name },
        emailRedirectTo: redirectTo,
      },
    });

    if (error) {
      throw new Error('تعذر بدء التسجيل حالياً. تأكد من البيانات وحاول مرة أخرى.');
    }

    if (!data.user || data.session || data.user.email_confirmed_at) {
      await supabase.auth.signOut({ scope: 'local' });
      throw new Error('تعذر بدء تأكيد البريد حالياً. حاول مرة أخرى لاحقاً.');
    }
  };

  const verifyEmailCode = async (email: string, code: string) => {
    const cleanEmail = email.trim().toLowerCase();
    const cleanCode = code.trim();
    if (!cleanEmail || !/^\d{6}$/.test(cleanCode)) {
      throw new Error('أدخل البريد والرمز المكوّن من 6 أرقام بشكل صحيح.');
    }
    const { data, error } = await supabase.auth.verifyOtp({
      email: cleanEmail,
      token: cleanCode,
      type: 'signup',
    });
    if (error || !data.user?.email_confirmed_at) {
      throw new Error('رمز التحقق غير صحيح أو منتهي الصلاحية. اطلب رمزاً جديداً وحاول مرة أخرى.');
    }
  };

  const resendEmailVerification = async (email: string) => {
    const redirectTo = getAuthRedirectUrl(SITE_URL, '/');

    const { error } = await supabase.auth.resend({
      type: 'signup',
      email,
      options: {
        emailRedirectTo: redirectTo,
      },
    });
    if (error) {
      throw new Error('تعذر إرسال رمز جديد الآن. انتظر قليلاً ثم حاول مرة أخرى.');
    }
  };

  const verifyRecoveryCode = async (email: string, code: string) => {
    const cleanEmail = email.trim().toLowerCase();
    const cleanCode = code.trim();
    if (!cleanEmail || !/^\d{6}$/.test(cleanCode)) {
      throw new Error('أدخل الرمز المكوّن من 6 أرقام بشكل صحيح.');
    }
    const { data, error } = await supabase.auth.verifyOtp({ email: cleanEmail, token: cleanCode, type: 'recovery' });
    if (error || !data.session) {
      throw new Error('الرمز غير صحيح أو منتهي الصلاحية. اطلب رمزاً جديداً وحاول مرة أخرى.');
    }
    setPasswordRecovery(true);
  };

  const requestPasswordReset = async (email: string) => {
    const cleanEmail = email.trim().toLowerCase();
    if (!cleanEmail) throw new Error('أدخل بريدك الإلكتروني أولاً.');

    const redirectTo = getAuthRedirectUrl(SITE_URL, '/');
    const { error } = await supabase.auth.resetPasswordForEmail(cleanEmail, { redirectTo });
    if (error) {
      throw new Error('تعذر إرسال رابط الاستعادة حالياً. حاول مرة أخرى بعد قليل.');
    }
  };

  const clearPasswordRecovery = () => setPasswordRecovery(false);

  const updatePassword = async (password: string) => {
    if (!isStrongPassword(password)) {
      throw new Error(passwordRequirementMessage('ar'));
    }

    const { error } = await supabase.auth.updateUser({ password });
    if (error) {
      throw new Error('تعذر تحديث كلمة المرور حالياً. أعد فتح الرابط وحاول مرة أخرى.');
    }
  };

  const signIn = async (email: string, password: string): Promise<{ status: 'SUCCESS' | 'MFA_REQUIRED' }> => {
    const { data, error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) {
      // The database bans suspended accounts, so sign-in is refused with a 'banned' error.
      if (/banned/i.test(String(error.message || ''))) {
        setAccountBlockedMessage(ACCOUNT_SUSPENDED_MESSAGE);
        throw accountSuspendedError();
      }
      throw new Error('البريد الإلكتروني أو كلمة المرور غير صحيحة.');
    }
    if (!data.user.email_confirmed_at) {
      await supabase.auth.signOut({ scope: 'local' });
      const unconfirmedError = new Error('بريدك الإلكتروني غير مؤكد. يرجى الضغط على رابط التأكيد المرسل إلى بريدك.') as Error & { code?: string };
      unconfirmedError.code = 'EMAIL_NOT_CONFIRMED';
      throw unconfirmedError;
    }

    const suspended = await fetchSuspensionFlag(data.user.id);
    if (suspended) {
      setAccountBlockedMessage(ACCOUNT_SUSPENDED_MESSAGE);
      await supabase.auth.signOut({ scope: 'local' });
      throw accountSuspendedError();
    }

    // Check if this session needs a second MFA factor (Supabase's native AAL system).
    const { data: aal } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
    const legacy = aal?.nextLevel === 'aal2' && aal.nextLevel !== aal.currentLevel;
    setLegacyMfaRequired(legacy);
    const security = await refreshSecurity();
    if (legacy || security?.needsVerification) {
      return { status: 'MFA_REQUIRED' };
    }
    return { status: 'SUCCESS' };
  };

  const signInWithGoogle = async (): Promise<boolean> => {
    if (Capacitor.isNativePlatform()) {
      const clientId = import.meta.env.VITE_GOOGLE_WEB_CLIENT_ID?.trim();
      if (!clientId) throw new Error('إعداد Google Native غير مكتمل. أعد بناء التطبيق من خلال الإصدار الرسمي.');
      try {
        if (!nativeGoogleInitialized) {
          await GoogleSignIn.initialize({ clientId });
          nativeGoogleInitialized = true;
        }
        const result = await withAuthTimeout(GoogleSignIn.signIn(), 30_000, 'GOOGLE_SIGN_IN_TIMEOUT');
        if (!result.idToken) throw new Error('GOOGLE_ID_TOKEN_MISSING');
        const { data, error } = await withAuthTimeout(
          supabase.auth.signInWithIdToken({
            provider: 'google',
            token: result.idToken,
          }),
          20_000,
          'SUPABASE_GOOGLE_TIMEOUT',
        );
        if (error) {
          const rawMessage = String(error.message || '').toLowerCase();
          const providerCode = String(
            error.code ||
            (rawMessage.includes('provider') && (rawMessage.includes('disabled') || rawMessage.includes('not enabled')) ? 'provider_disabled' : '') ||
            (rawMessage.includes('audience') || rawMessage.includes('client id') || rawMessage.includes('invalid id token') ? 'invalid_credentials' : '') ||
            (rawMessage.includes('jwt') ? 'bad_jwt' : '') ||
            (rawMessage.includes('callback') ? 'bad_oauth_callback' : '') ||
            `http_${error.status || 'unknown'}`,
          ).trim().slice(0, 80);
          console.error('Supabase Google exchange failed', { code: providerCode, status: error.status, message: String(error.message || '').slice(0, 240) });
          throw new Error(`SUPABASE_GOOGLE_AUTH:${providerCode}`);
        }
        if (!data.session) throw new Error('SUPABASE_GOOGLE_NO_SESSION');
        return true;
      } catch (cause) {
        const code = typeof cause === 'object' && cause !== null && 'code' in cause ? String((cause as { code?: unknown }).code) : '';
        if (code === ErrorCode.SignInCanceled) {
          const detail = cause instanceof Error ? cause.message.trim() : '';
          // Credential Manager can encode provider/OAuth configuration errors
          // as SIGN_IN_CANCELED. Treat only an empty/generic cancellation as
          // a user cancel; preserve actionable configuration failures.
          if (!detail || detail === ErrorCode.SignInCanceled || detail.toLowerCase() === 'canceled' || detail.toLowerCase() === 'cancelled') {
            return false;
          }
          console.error('Google credential flow returned a cancellation detail', detail.slice(0, 240));
          throw new Error('اختيار الحساب لم يكتمل بسبب إعداد Google في التطبيق. تأكد من OAuth وSHA-1/SHA-256 ثم حاول مرة أخرى.');
        }
        if (code === ErrorCode.NoCredentialAvailable) throw new Error('لا يوجد حساب Google متاح على هذا الجهاز.');
        if (code === ErrorCode.ProviderConfigurationError) throw new Error('إعداد Google للتطبيق غير مكتمل. تأكد من شهادة Android ثم أعد المحاولة.');
        if (cause instanceof Error && cause.message === 'GOOGLE_ID_TOKEN_MISSING') throw new Error('لم يرجع Google رمز تسجيل صالح. أعد اختيار الحساب.');
        if (cause instanceof Error && cause.message === 'GOOGLE_SIGN_IN_TIMEOUT') throw new Error('لم يرجع Google نتيجة اختيار الحساب خلال المهلة. افتح اختيار الحساب وحاول مرة أخرى.');
        if (cause instanceof Error && cause.message === 'SUPABASE_GOOGLE_TIMEOUT') throw new Error('تم اختيار الحساب، لكن خادم تسجيل QuizSpace لم يرد خلال المهلة. تحقق من الإنترنت وحاول مرة أخرى.');
        if (cause instanceof Error && cause.message === 'SUPABASE_GOOGLE_NO_SESSION') throw new Error('تم اختيار الحساب، لكن لم تعد جلسة QuizSpace. حاول مرة أخرى.');
        if (cause instanceof Error && cause.message.startsWith('SUPABASE_GOOGLE_AUTH:')) {
          const providerCode = cause.message.slice('SUPABASE_GOOGLE_AUTH:'.length);
          if (providerCode === 'provider_disabled') throw new Error('تم اختيار الحساب، لكن مزود Google غير مفعّل في إعدادات QuizSpace. فعّل Google من Supabase Authentication ثم أعد المحاولة.');
          if (providerCode === 'invalid_credentials' || providerCode === 'bad_jwt') throw new Error('تم اختيار الحساب، لكن Google Web Client ID في التطبيق لا يطابق المعرّف المضاف في Supabase. حدّث إعداد Google ثم أعد بناء التطبيق.');
          if (providerCode === 'bad_oauth_callback') throw new Error('تم اختيار الحساب، لكن إعداد OAuth في Supabase غير مكتمل. راجع Google Client ID وSecret ثم أعد المحاولة.');
          console.error('Unhandled Supabase Google provider error', providerCode);
          if (providerCode.startsWith('http_')) throw new Error('تم اختيار الحساب، لكن خادم QuizSpace رفض جلسة Google. تحقق من تفعيل Google في Supabase وتطابق Google Web Client ID ثم حاول مرة أخرى.');
          throw new Error(`تم اختيار الحساب، لكن رفض خادم QuizSpace تسجيل الدخول (${providerCode}).`);
        }
        console.error('Native Google sign-in failed', code || 'unknown', cause instanceof Error ? cause.message : 'unknown');
        throw new Error('تعذر إكمال تسجيل الدخول بجوجل. اختر الحساب مرة أخرى أو استخدم البريد وكلمة المرور.');
      }
    }

    // Web: Google Identity Services first (consent screen shows the app name), OAuth redirect as the fallback.
    try {
      const gsi = await requestGoogleIdToken();
      if (gsi) {
        const { data, error } = await withAuthTimeout(
          supabase.auth.signInWithIdToken({ provider: 'google', token: gsi.idToken, nonce: gsi.nonce }),
          20_000,
          'SUPABASE_GOOGLE_TIMEOUT',
        );
        if (!error && data.session) return true;
        console.error('Google Identity Services exchange failed, using redirect flow', { status: error?.status, code: error?.code });
      }
    } catch (gsiError) {
      console.error('Google Identity Services unavailable, using redirect flow', gsiError instanceof Error ? gsiError.message : 'unknown');
    }

    const redirectTo = getAuthRedirectUrl(SITE_URL, '/');
    const { error } = await supabase.auth.signInWithOAuth({
      provider: 'google',
      options: {
        redirectTo,
        queryParams: { prompt: 'select_account', access_type: 'offline', response_type: 'code' },
      },
    });
    if (error) {
      throw new Error('تعذر فتح تسجيل الدخول بجوجل. تحقق من تفعيل مزود Google ثم حاول مرة أخرى.');
    }
    return true;
  };

  const verifyMfaCode = async (code: string) => {
    if (securityChallenge?.needsVerification) {
      await verifySecurityCode('totp', code.trim());
      await refreshSecurity();
      return;
    }
    const { data: factors } = await supabase.auth.mfa.listFactors();
    const totpFactor = factors?.totp?.[0];
    if (!totpFactor) throw new Error('لم يتم العثور على عامل التحقق الثنائي.');

    const { data: challenge, error: challengeError } = await supabase.auth.mfa.challenge({ factorId: totpFactor.id });
    if (challengeError) throw new Error(challengeError.message);

    const { error: verifyError } = await supabase.auth.mfa.verify({
      factorId: totpFactor.id,
      challengeId: challenge.id,
      code,
    });
    if (verifyError) throw new Error('كود التحقق غير صحيح أو منتهي الصلاحية.');
    setLegacyMfaRequired(false);
    await refreshSecurity();
  };

  const enrollMfa = async () => {
    const { data, error } = await supabase.auth.mfa.enroll({ factorType: 'totp' });
    if (error) throw new Error(error.message);
    return { qrCode: data.totp.qr_code, secret: data.totp.secret, factorId: data.id };
  };

  const confirmMfaEnrollment = async (factorId: string, code: string) => {
    const { data: challenge, error: challengeError } = await supabase.auth.mfa.challenge({ factorId });
    if (challengeError) throw new Error(challengeError.message);
    const { error } = await supabase.auth.mfa.verify({ factorId, challengeId: challenge.id, code });
    if (error) throw new Error('كود التحقق غير صحيح.');
  };

  const signOut = async () => {
    await removeCurrentDevicePushSubscription();
    resetAdminNotificationCache();
    await supabase.auth.signOut();
  };

  return (
    <AuthContext.Provider
      value={{
        user,
        session,
        isAuthenticated: !!user && !mfaRequired,
        passwordRecovery,
        clearPasswordRecovery,
        loading,
        bootstrapError,
        bootstrapFailures,
        mfaRequired,
        securityChallenge,
        deletionScheduled,
        refreshSecurity,
        accountBlockedMessage,
        signUp,
        signIn,
        signInWithGoogle,
        verifyEmailCode,
        resendEmailVerification,
        verifyRecoveryCode,
        requestPasswordReset,
        updatePassword,
        verifyMfaCode,
        enrollMfa,
        confirmMfaEnrollment,
        signOut,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
};

export const useAuth = () => {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used within AuthProvider');
  return ctx;
};
