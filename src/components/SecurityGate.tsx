import React, { useCallback, useEffect, useRef, useState } from 'react';
import { AlertCircle, Mail, RefreshCw, ShieldCheck, Smartphone, X } from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import {
  AccountSecurityError,
  cancelAccountDeletion,
  pendingApprovals,
  pollApproval,
  requestEmailCode,
  resolveApproval,
  verifySecurityCode,
  type PendingApproval,
} from '../lib/accountSecurity';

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
  const challenge = securityChallenge?.challenge ?? null;

  useEffect(() => {
    if (!challenge) return;
    let stopped = false;
    const timer = window.setInterval(async () => {
      try {
        const status = await pollApproval(challenge.id);
        if (stopped) return;
        if (status === 'approved') {
          window.clearInterval(timer);
          await refreshSecurity();
        } else if (status === 'denied') {
          setDenied(true);
          window.clearInterval(timer);
        } else if (status === 'expired' || status === 'consumed') {
          window.clearInterval(timer);
          await refreshSecurity();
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

  const submitCode = async (event: React.FormEvent) => {
    event.preventDefault();
    setBusy(true);
    setError(null);
    try {
      if (emailChallengeId && /^\d{6}$/.test(code.trim())) {
        await verifySecurityCode('email', code.trim(), emailChallengeId);
      } else {
        await verifySecurityCode('totp', code.trim());
      }
      await refreshSecurity();
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'الكود غير صحيح.' : 'Wrong code.'));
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
      setNotice(isAr
        ? 'اتبعت كود من 6 أرقام لبريدك. اكتبه هنا خلال 10 دقائق.'
        : 'A 6-digit code was sent to your email. Enter it here within 10 minutes.');
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'تعذر إرسال الكود.' : 'Could not send the code.'));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-5 text-center" dir={isAr ? 'rtl' : 'ltr'}>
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
        <label htmlFor="security-gate-code" className="block text-xs font-black text-slate-600 dark:text-slate-300">
          {emailChallengeId
            ? (isAr ? 'كود البريد أو تطبيق المصادقة أو كود الاسترداد' : 'Email, authenticator or recovery code')
            : (isAr ? 'أو اكتب كود تطبيق المصادقة / كود الاسترداد' : 'Or enter an authenticator / recovery code')}
        </label>
        <input
          id="security-gate-code"
          type="text"
          autoComplete="one-time-code"
          maxLength={12}
          value={code}
          onChange={(event) => setCode(event.target.value.toUpperCase())}
          placeholder="000000"
          className="min-h-14 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 text-center font-mono text-2xl font-black tracking-[0.3em] text-slate-900 outline-none focus:border-primary focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/90 dark:text-white"
          dir="ltr"
        />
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

      {securityChallenge?.emailAvailable ? (
        <button
          type="button"
          onClick={sendEmail}
          disabled={busy}
          className="inline-flex min-h-11 items-center gap-2 rounded-xl border border-slate-200 px-4 text-xs font-black text-slate-700 transition hover:border-primary/50 hover:text-primary disabled:opacity-50 dark:border-white/10 dark:text-slate-200"
        >
          <Mail className="h-4 w-4" />
          {isAr ? 'ابعتلي كود على البريد' : 'Email me a code'}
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
    return () => window.clearInterval(timer);
  }, [poll]);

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
