import React, { useCallback, useEffect, useRef, useState } from 'react';
import { AlertCircle, Mail, RefreshCw, ShieldCheck, Smartphone, X } from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import {
  AccountSecurityError,
  cancelAccountDeletion,
  pendingApprovals,
  pollApproval,
  requestApproval,
  requestEmailCode,
  resolveApproval,
  verifySecurityCode,
  type PendingApproval,
} from '../lib/accountSecurity';

/** How many digits a security code has. */
const CODE_LENGTH = 6;

/** m:ss for the resend countdown. */
function mmss(seconds: number) {
  const m = Math.floor(seconds / 60);
  const s = Math.max(0, seconds % 60);
  return `${m}:${String(s).padStart(2, '0')}`;
}

/**
 * Six digits in six boxes, the way a code is typed everywhere else. One field
 * with a "000000" hint reads as a form; a code reads as a code when each digit
 * has its own box, the caret moves on by itself, a pasted code lands whole, and
 * the last digit submits.
 */
function CodeBoxes({
  value,
  disabled,
  invalid,
  onChange,
  onComplete,
}: {
  value: string;
  disabled?: boolean;
  invalid?: boolean;
  onChange: (next: string) => void;
  onComplete: (code: string) => void;
}) {
  const length = CODE_LENGTH;
  const refs = useRef<Array<HTMLInputElement | null>>([]);
  const [digits, setDigits] = useState<string[]>(() =>
    Array.from({ length }, (_, i) => value[i] ?? ''),
  );

  // The parent owns the code: when it clears it (a wrong code), the boxes clear.
  useEffect(() => {
    if (value === '') setDigits(Array.from({ length }, () => ''));
  }, [value]);

  const focusAt = (index: number) => {
    const box = refs.current[Math.min(length - 1, Math.max(0, index))];
    box?.focus();
    box?.select();
  };

  const commit = (next: string[]) => {
    setDigits(next);
    const joined = next.join('');
    onChange(joined);
    if (joined.length === length) onComplete(joined);
  };

  const type = (index: number, raw: string) => {
    const typed = raw.replace(/\D/g, '');
    if (typed === '') {
      const next = [...digits];
      next[index] = '';
      commit(next);
      return;
    }
    const next = [...digits];
    if (typed.length > 1) {
      // A pasted or autofilled code lands whole, from the box it landed in.
      for (let i = 0; i < typed.length && index + i < length; i += 1) {
        next[index + i] = typed[i];
      }
      commit(next);
      focusAt(index + typed.length);
      return;
    }
    next[index] = typed;
    commit(next);
    if (index < length - 1) focusAt(index + 1);
  };

  return (
    <div role="group" aria-label="security code" dir="ltr" className="flex justify-center gap-2">
      {digits.map((digit, index) => (
        <input
          key={index}
          ref={(el) => {
            refs.current[index] = el;
          }}
          type="text"
          inputMode="numeric"
          autoComplete={index === 0 ? 'one-time-code' : 'off'}
          maxLength={length}
          disabled={disabled}
          value={digit}
          aria-label={`digit ${index + 1}`}
          onChange={(event) => type(index, event.target.value)}
          onFocus={(event) => event.target.select()}
          onKeyDown={(event) => {
            if (event.key === 'Backspace' && digit === '' && index > 0) {
              event.preventDefault();
              const next = [...digits];
              next[index - 1] = '';
              commit(next);
              focusAt(index - 1);
            } else if (event.key === 'ArrowLeft' && index > 0) {
              event.preventDefault();
              focusAt(index - 1);
            } else if (event.key === 'ArrowRight' && index < length - 1) {
              event.preventDefault();
              focusAt(index + 1);
            }
          }}
          className={`h-16 w-full min-w-0 rounded-2xl border bg-slate-50 text-center font-mono text-2xl font-black text-slate-900 outline-none transition focus:border-primary focus:ring-4 focus:ring-primary/15 disabled:opacity-60 dark:bg-slate-800/90 dark:text-white ${
            invalid ? 'border-rose-400 dark:border-rose-500/60' : 'border-slate-300 dark:border-slate-700'
          }`}
        />
      ))}
    </div>
  );
}

/**
 * The unified second-factor challenge on a new browser: approve from a
 * trusted device by number matching, or type a TOTP / recovery code, or
 * get a code by email when the trusted device is offline.
 */
export function SecurityChallengePanel({ lang }: { lang: 'ar' | 'en' }) {
  const isAr = lang === 'ar';
  const { securityChallenge, refreshSecurity } = useAuth();
  const [code, setCode] = useState('');
  const [emailChallengeId, setEmailChallengeId] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [denied, setDenied] = useState(false);
  const [recovery, setRecovery] = useState(false);
  const [resendLeft, setResendLeft] = useState(0);
  // One channel at a time: trusted-device approval OR email code, never both.
  const [channel, setChannel] = useState<'approval' | 'email'>(
    securityChallenge?.verificationChannel ?? 'approval',
  );
  const [approvalChallenge, setApprovalChallenge] = useState(securityChallenge?.challenge ?? null);
  const challenge = channel === 'approval' ? approvalChallenge : null;
  const trustedAvailable = securityChallenge?.trustedDeviceAvailable !== false;
  const autoEmailSent = useRef(false);

  useEffect(() => {
    if (resendLeft <= 0) return;
    const timer = window.setTimeout(() => setResendLeft((s) => Math.max(0, s - 1)), 1000);
    return () => window.clearTimeout(timer);
  }, [resendLeft]);

  useEffect(() => {
    if (!challenge) return;
    let stopped = false;
    const timer = window.setInterval(async () => {
      try {
        const status = await pollApproval(challenge.id);
        if (stopped) return;
        if (status === 'approved' || status === 'expired' || status === 'consumed') {
          // Force a fresh register: the cached heartbeat still says
          // needs_verification, so a plain refresh left this screen standing
          // after the trusted device picked the number. Keep polling until
          // the gate actually clears (bounded, so a stuck server cannot spin).
          const result = await refreshSecurity(true);
          if (!result?.needsVerification) window.clearInterval(timer);
        } else if (status === 'denied') {
          setDenied(true);
          window.clearInterval(timer);
        }
      } catch {
        /* transient: keep waiting */
      }
    }, 3000);
    return () => {
      stopped = true;
      window.clearInterval(timer);
    };
  }, [challenge?.id, refreshSecurity]);

  const submitCode = async (event?: React.FormEvent, override?: string) => {
    event?.preventDefault();
    const entered = (override ?? code).trim();
    if (!entered) return;
    setBusy(true);
    setError(null);
    try {
      if (emailChallengeId && /^\d{6}$/.test(entered)) {
        await verifySecurityCode('email', entered, emailChallengeId);
      } else {
        await verifySecurityCode('totp', entered);
      }
      await refreshSecurity(true);
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'الكود غير صحيح.' : 'Wrong code.'));
      setCode('');
    } finally {
      setBusy(false);
    }
  };

  const sendEmail = async () => {
    setBusy(true);
    setError(null);
    try {
      const { challengeId } = await requestEmailCode();
      setEmailChallengeId(challengeId);
      setChannel('email');
      setApprovalChallenge(null);
      setResendLeft(60);
      setNotice(isAr
        ? 'اتبعت كود من 6 أرقام لبريدك. اكتبه هنا خلال 10 دقائق.'
        : 'A 6-digit code was sent to your email. Enter it here within 10 minutes.');
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'تعذر إرسال الكود.' : 'Could not send the code.'));
    } finally {
      setBusy(false);
    }
  };

  const switchToApproval = async () => {
    setBusy(true);
    setError(null);
    try {
      const { challenge: next } = await requestApproval();
      setApprovalChallenge(next);
      setEmailChallengeId(null);
      setChannel('approval');
      setNotice(null);
      setDenied(false);
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'تعذر طلب الموافقة.' : 'Could not request approval.'));
    } finally {
      setBusy(false);
    }
  };

  // No trusted device anywhere (app reinstalled, nothing signed in elsewhere):
  // the email code is the channel, sent once automatically. The server rate
  // limits it, so a remount cannot spam the inbox.
  useEffect(() => {
    if (autoEmailSent.current) return;
    if (securityChallenge && !trustedAvailable && securityChallenge.emailAvailable) {
      autoEmailSent.current = true;
      void sendEmail();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [securityChallenge?.needsVerification, trustedAvailable]);

  return (
    <div className="space-y-5 text-center" dir={isAr ? 'rtl' : 'ltr'}>
      {!trustedAvailable ? (
        <p className="rounded-2xl border border-[#007472]/25 bg-[#007472]/5 p-3 text-xs font-bold leading-6 text-slate-700 dark:border-[#2AC3BB]/25 dark:bg-[#2AC3BB]/5 dark:text-slate-200">
          {isAr
            ? 'مفيش جهاز موثوق مسجل في حتة تانية، فالتحقق هيبقى بكود يوصلك على البريد.'
            : 'No trusted device is signed in anywhere else, so verification is by email code.'}
        </p>
      ) : null}
      {challenge && !denied ? (
        <div className="rounded-2xl border border-[#007472]/25 bg-[#007472]/5 p-4 dark:border-[#2AC3BB]/25 dark:bg-[#2AC3BB]/5">
          <p className="flex items-center justify-center gap-2 text-xs font-black text-slate-700 dark:text-slate-200">
            <Smartphone className="h-4 w-4 text-[#007472] dark:text-[#2AC3BB]" />
            {isAr
              ? 'افتح Quiz Space على جهازك الموثوق (التطبيق أو الموقع) واختار الرقم ده:'
              : 'Open Quiz Space on your trusted device (app or website) and pick this number:'}
          </p>
          <p className="mt-2 font-mono text-5xl font-black tracking-widest text-[#007472] dark:text-[#2AC3BB]" dir="ltr">
            {challenge.matchNumber}
          </p>
          <p className="mt-2 text-[11px] font-bold text-slate-500 dark:text-slate-400">
            {securityChallenge?.trustedRecent
              ? (isAr ? 'جهازك الموثوق كان نشط من شوية، الطلب هيوصله دلوقتي.' : 'Your trusted device was active recently; the request is on its way.')
              : (isAr ? 'لو جهازك الموثوق مش متصل بالإنترنت، استخدم كود البريد أو تطبيق المصادقة تحت.' : 'If your trusted device is offline, use the email code or authenticator below.')}
          </p>
        </div>
      ) : null}
      {denied ? (
        <p className="rounded-2xl border border-rose-500/25 bg-rose-500/10 p-3 text-xs font-bold text-rose-700 dark:text-rose-300">
          {isAr ? 'اترفض طلب الدخول من جهازك الموثوق. لو ده أنت، جرّب الكود تحت.' : 'The sign-in was denied on your trusted device. If this is you, use a code below.'}
        </p>
      ) : null}

      <form onSubmit={submitCode} className="space-y-3">
        <div className="space-y-2">
          <p className="text-center text-xs font-black text-slate-600 dark:text-slate-300">
            {emailChallengeId
              ? (isAr ? 'كود البريد من 6 أرقام' : 'The 6-digit code from your email')
              : (isAr ? 'كود تطبيق المصادقة من 6 أرقام' : 'The 6-digit code from your authenticator')}
          </p>
          {recovery ? (
            <input
              id="security-gate-code"
              type="text"
              autoComplete="one-time-code"
              maxLength={12}
              value={code}
              onChange={(event) => setCode(event.target.value.toUpperCase())}
              placeholder="XXXX-XXXX"
              className="min-h-14 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 text-center font-mono text-xl font-black tracking-[0.2em] text-slate-900 outline-none focus:border-primary focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/90 dark:text-white"
              dir="ltr"
            />
          ) : (
            <CodeBoxes
              value={code}
              disabled={busy}
              invalid={Boolean(error)}
              onChange={setCode}
              onComplete={(full) => {
                if (!busy) void submitCode(undefined, full);
              }}
            />
          )}
          <button
            type="button"
            onClick={() => {
              setRecovery((on) => !on);
              setCode('');
              setError(null);
            }}
            className="mx-auto block text-[11px] font-bold text-slate-500 underline-offset-4 hover:text-primary hover:underline dark:text-slate-400"
          >
            {recovery
              ? (isAr ? 'رجوع لخانات الكود' : 'Back to the six boxes')
              : (isAr ? 'عندك كود استرداد أطول؟' : 'Have a longer recovery code?')}
          </button>
        </div>
        {notice ? (
          <p className="rounded-xl border border-emerald-500/25 bg-emerald-500/10 p-2.5 text-xs font-bold text-emerald-800 dark:text-emerald-200">{notice}</p>
        ) : null}
        {error ? (
          <p role="alert" className="flex items-center justify-center gap-2 rounded-xl border border-rose-500/25 bg-rose-500/10 p-2.5 text-xs font-bold text-rose-700 dark:text-rose-300">
            <AlertCircle className="h-4 w-4 shrink-0" /> {error}
          </p>
        ) : null}
        <button
          type="submit"
          disabled={busy || code.trim().length < 6}
          className="flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-primary px-5 py-3 text-sm font-black text-white shadow-lg shadow-primary/25 transition hover:opacity-95 disabled:cursor-not-allowed disabled:opacity-55"
        >
          {busy ? <RefreshCw className="h-4 w-4 animate-spin" /> : <ShieldCheck className="h-4 w-4" />}
          {isAr ? 'تأكيد والدخول' : 'Verify and continue'}
        </button>
      </form>

      {channel === 'email' && trustedAvailable ? (
        <button
          type="button"
          onClick={switchToApproval}
          disabled={busy}
          className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-slate-200 px-4 text-xs font-black text-slate-700 transition hover:border-primary/50 hover:text-primary disabled:opacity-50 dark:border-white/10 dark:text-slate-200"
        >
          <Smartphone className="h-4 w-4" />
          {isAr ? 'بدل كده: الموافقة من جهازي الموثوق' : 'Instead: approve from my trusted device'}
        </button>
      ) : null}
      {securityChallenge?.emailAvailable && channel !== 'email' ? (
        <button
          type="button"
          onClick={sendEmail}
          disabled={busy || resendLeft > 0}
          className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-slate-200 px-4 text-xs font-black text-slate-700 transition hover:border-primary/50 hover:text-primary disabled:opacity-50 dark:border-white/10 dark:text-slate-200"
        >
          <Mail className="h-4 w-4" />
          {resendLeft > 0
            ? (isAr ? `إعادة الإرسال بعد ${mmss(resendLeft)}` : `Resend in ${mmss(resendLeft)}`)
            : (isAr ? 'ابعتلي كود على البريد بدل الموافقة' : 'Email me a code instead')}
        </button>
      ) : null}
      {securityChallenge?.emailAvailable && channel === 'email' ? (
        <button
          type="button"
          onClick={sendEmail}
          disabled={busy || resendLeft > 0}
          className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-slate-200 px-4 text-xs font-black text-slate-700 transition hover:border-primary/50 hover:text-primary disabled:opacity-50 dark:border-white/10 dark:text-slate-200"
        >
          <Mail className="h-4 w-4" />
          {resendLeft > 0
            ? (isAr ? `إعادة إرسال الكود بعد ${mmss(resendLeft)}` : `Resend the code in ${mmss(resendLeft)}`)
            : (isAr ? 'ابعت كود جديد على البريد' : 'Send a new email code')}
        </button>
      ) : null}
    </div>
  );
}

/**
 * Trusted-device side: polls for login approvals and shows the number
 * choices, plus the scheduled-deletion banner with its cancel door.
 */
export function SecurityApprovalPrompt({ lang }: { lang: 'ar' | 'en' }) {
  const isAr = lang === 'ar';
  const { isAuthenticated, deletionScheduled, refreshSecurity } = useAuth();
  const [approval, setApproval] = useState<PendingApproval | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const dismissed = useRef<Set<string>>(new Set());

  const poll = useCallback(async () => {
    if (!isAuthenticated || document.visibilityState !== 'visible') return;
    try {
      const { approvals } = await pendingApprovals();
      const next = approvals.find((item) => !dismissed.current.has(item.id)) ?? null;
      setApproval(next);
    } catch (err) {
      if (!(err instanceof AccountSecurityError)) return;
      // Untrusted / not-ready devices simply have nothing to approve.
    }
  }, [isAuthenticated]);

  useEffect(() => {
    void poll();
    const timer = window.setInterval(() => void poll(), 15_000);
    // Returning to the tab is when a waiting approval matters most: poll
    // at once instead of up to 15s later (the phone gets the FCM push;
    // a signed-in browser gets this).
    const onVisible = () => {
      if (document.visibilityState === 'visible') void poll();
    };
    document.addEventListener('visibilitychange', onVisible);
    window.addEventListener('focus', onVisible);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisible);
      window.removeEventListener('focus', onVisible);
    };
  }, [poll]);

  // The overlay clears itself when the challenge expires server-side
  // instead of offering choices that can no longer pass.
  useEffect(() => {
    if (!approval) return;
    const wait = new Date(approval.expires_at).getTime() - Date.now();
    if (!Number.isFinite(wait)) return;
    const timer = window.setTimeout(() => setApproval(null), Math.max(0, wait));
    return () => window.clearTimeout(timer);
  }, [approval]);

  const resolve = async (selected?: number, deny = false) => {
    if (!approval) return;
    setBusy(true);
    setError(null);
    try {
      await resolveApproval(approval.id, selected, deny);
      dismissed.current.add(approval.id);
      setApproval(null);
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'حصلت مشكلة.' : 'Something went wrong.'));
      void poll();
    } finally {
      setBusy(false);
    }
  };

  const cancelDeletion = async () => {
    setBusy(true);
    try {
      await cancelAccountDeletion();
      await refreshSecurity();
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'تعذر الإلغاء.' : 'Could not cancel.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      {deletionScheduled ? (
        <div
          className="fixed inset-x-3 bottom-3 z-[110] mx-auto max-w-xl rounded-2xl border border-rose-500/30 bg-white p-4 shadow-2xl dark:bg-slate-900"
          dir={isAr ? 'rtl' : 'ltr'}
          role="alert"
        >
          <p className="text-sm font-black text-slate-900 dark:text-white">
            {isAr ? 'حسابك مجدول للحذف' : 'Your account is scheduled for deletion'}
          </p>
          <p className="mt-1 text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">
            {isAr
              ? `هيتمسح نهائيًا يوم ${new Date(deletionScheduled.delete_after).toLocaleDateString('ar-EG-u-nu-latn')}. لو غيّرت رأيك، ألغي الحذف دلوقتي.`
              : `It will be permanently deleted on ${new Date(deletionScheduled.delete_after).toLocaleDateString('en-US')}. Changed your mind? Cancel now.`}
          </p>
          <button
            type="button"
            onClick={cancelDeletion}
            disabled={busy}
            className="mt-3 min-h-11 rounded-xl bg-primary px-5 text-xs font-black text-white disabled:opacity-50"
          >
            {isAr ? 'إلغاء حذف الحساب' : 'Cancel deletion'}
          </button>
        </div>
      ) : null}

      {approval ? (
        <div className="fixed inset-0 z-[120] flex items-end justify-center bg-slate-950/60 p-3 backdrop-blur-sm sm:items-center" role="dialog" aria-modal="true">
          <div className="w-full max-w-md rounded-3xl border border-slate-200 bg-white p-5 shadow-2xl dark:border-white/10 dark:bg-slate-900" dir={isAr ? 'rtl' : 'ltr'}>
            <div className="flex items-start justify-between gap-3">
              <h3 className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white">
                <ShieldCheck className="h-5 w-5 text-[#007472] dark:text-[#2AC3BB]" />
                {isAr ? 'محاولة تسجيل دخول جديدة' : 'New sign-in attempt'}
              </h3>
              <button
                type="button"
                aria-label={isAr ? 'إغلاق' : 'Close'}
                onClick={() => {
                  dismissed.current.add(approval.id);
                  setApproval(null);
                }}
                className="rounded-full p-2 text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <p className="mt-2 text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">
              {isAr
                ? `جهاز «${approval.requester_device_name}» بيحاول يدخل حسابك${approval.requester_ip ? ` من ${approval.requester_ip}` : ''}. اختار الرقم اللي ظاهر على شاشته عشان توافق.`
                : `"${approval.requester_device_name}" is trying to sign in${approval.requester_ip ? ` from ${approval.requester_ip}` : ''}. Pick the number shown on its screen to approve.`}
            </p>
            <div className="mt-4 grid grid-cols-3 gap-2" dir="ltr">
              {approval.options.map((option) => (
                <button
                  key={option}
                  type="button"
                  disabled={busy}
                  onClick={() => resolve(option)}
                  className="min-h-14 rounded-2xl border-2 border-[#007472]/30 font-mono text-2xl font-black text-[#007472] transition hover:bg-[#007472] hover:text-white disabled:opacity-50 dark:border-[#2AC3BB]/30 dark:text-[#2AC3BB] dark:hover:bg-[#2AC3BB] dark:hover:text-slate-950"
                >
                  {option}
                </button>
              ))}
            </div>
            {error ? (
              <p role="alert" className="mt-3 rounded-xl border border-rose-500/25 bg-rose-500/10 p-2.5 text-center text-xs font-bold text-rose-700 dark:text-rose-300">{error}</p>
            ) : null}
            <button
              type="button"
              disabled={busy}
              onClick={() => resolve(undefined, true)}
              className="mt-4 min-h-11 w-full rounded-xl border border-rose-500/30 text-xs font-black text-rose-600 transition hover:bg-rose-500 hover:text-white disabled:opacity-50"
            >
              {isAr ? 'مش أنا — ارفض الدخول' : "Not me — deny"}
            </button>
          </div>
        </div>
      ) : null}
    </>
  );
}
