import React, { useCallback, useEffect, useState } from 'react';
import QRCode from 'qrcode';
import {
  AlertCircle,
  CheckCircle,
  Key,
  Laptop,
  RefreshCw,
  Shield,
  Smartphone,
  Trash2,
} from 'lucide-react';
import { supabase } from '../../lib/supabaseClient';
import { isStrongPassword, passwordRequirementMessage } from '../../lib/passwordPolicy';
import {
  AccountSecurityError,
  cancelAccountDeletion,
  listDeviceSessions,
  recoveryRegenerate,
  registerDeviceSession,
  requestAccountDeletion,
  revokeDeviceSession,
  revokeOtherSessions,
  totpDisable,
  totpEnrollConfirm,
  totpEnrollStart,
  type DeviceSession,
} from '../../lib/accountSecurity';

interface SecurityProps {
  lang: 'ar' | 'en';
}

/**
 * Account security, unified with the app: one TOTP enrollment protects web
 * and phone, device sessions are real server rows that can be revoked, and
 * account deletion is scheduled with a cancel window. Legacy Supabase MFA
 * factors (web-only) can still be removed here.
 */
export default function Security({ lang }: SecurityProps) {
  const isAr = lang === 'ar';

  const [currentPassword, setCurrentPassword] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [isChangingPassword, setIsChangingPassword] = useState(false);
  const [passwordFeedback, setPasswordFeedback] = useState<string | null>(null);

  const [loading, setLoading] = useState(true);
  const [notReady, setNotReady] = useState(false);
  const [twoFactorEnabled, setTwoFactorEnabled] = useState(false);
  const [recoveryLeft, setRecoveryLeft] = useState(0);
  const [sessions, setSessions] = useState<DeviceSession[]>([]);
  const [deletion, setDeletion] = useState<{ requested_at: string; delete_after: string } | null>(null);
  const [legacyFactor, setLegacyFactor] = useState(false);
  const [userEmail, setUserEmail] = useState('');

  const [enrollSecret, setEnrollSecret] = useState('');
  const [enrollQr, setEnrollQr] = useState('');
  const [code, setCode] = useState('');
  const [recoveryCodes, setRecoveryCodes] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const [deleteEmail, setDeleteEmail] = useState('');
  const [deleteCode, setDeleteCode] = useState('');
  const [showDelete, setShowDelete] = useState(false);

  const refresh = useCallback(async () => {
    setLoading(true);
    try {
      const { data: { user } } = await supabase.auth.getUser();
      setUserEmail(user?.email || '');
      await registerDeviceSession();
      const result = await listDeviceSessions();
      setSessions(result.sessions);
      setTwoFactorEnabled(result.twoFactorEnabled);
      setRecoveryLeft(result.recoveryCodesLeft);
      setDeletion(result.deletion);
      setNotReady(false);
    } catch (err) {
      if (err instanceof AccountSecurityError && err.code === 'security_not_ready') {
        setNotReady(true);
      } else if (err instanceof AccountSecurityError) {
        setError(err.message);
      }
    } finally {
      setLoading(false);
    }
    try {
      const { data } = await supabase.auth.mfa.listFactors();
      setLegacyFactor(Boolean(data && data.totp.length > 0));
    } catch {
      setLegacyFactor(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const run = async (work: () => Promise<void>) => {
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await work();
    } catch (err) {
      setError(err instanceof Error ? err.message : (isAr ? 'حصلت مشكلة. حاول مرة أخرى.' : 'Something went wrong.'));
    } finally {
      setBusy(false);
    }
  };

  const handleChangePassword = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!currentPassword || !newPassword || !confirmPassword) {
      setPasswordFeedback(isAr ? 'الرجاء ملء جميع الحقول المطلوبة.' : 'Please fill in all required fields.');
      return;
    }
    if (newPassword !== confirmPassword) {
      setPasswordFeedback(isAr ? 'كلمة المرور الجديدة غير متطابقة.' : 'New passwords do not match.');
      return;
    }
    if (!isStrongPassword(newPassword)) {
      setPasswordFeedback(passwordRequirementMessage(lang));
      return;
    }
    setIsChangingPassword(true);
    setPasswordFeedback(null);
    try {
      const { data: { user } } = await supabase.auth.getUser();
      if (!user?.email) throw new Error('no user');
      const { error: reauthError } = await supabase.auth.signInWithPassword({ email: user.email, password: currentPassword });
      if (reauthError) throw new Error(isAr ? 'كلمة المرور الحالية غير صحيحة.' : 'Current password is incorrect.');
      const { error: updateError } = await supabase.auth.updateUser({ password: newPassword });
      if (updateError) throw updateError;
      await supabase.auth.signOut({ scope: 'others' });
      setPasswordFeedback('success');
      setCurrentPassword('');
      setNewPassword('');
      setConfirmPassword('');
    } catch (err) {
      setPasswordFeedback(err instanceof Error && err.message
        ? err.message
        : (isAr ? 'فشل تحديث كلمة المرور.' : 'Failed to update password.'));
    } finally {
      setIsChangingPassword(false);
    }
  };

  const startEnroll = () => run(async () => {
    const { secret, otpauthUrl } = await totpEnrollStart();
    setEnrollSecret(secret);
    setEnrollQr(await QRCode.toDataURL(otpauthUrl, { width: 256, margin: 1 }));
    setRecoveryCodes([]);
  });

  const confirmEnroll = () => run(async () => {
    const codes = await totpEnrollConfirm(code.trim());
    setRecoveryCodes(codes);
    setEnrollSecret('');
    setEnrollQr('');
    setCode('');
    setNotice(isAr
      ? 'اتفعّل التحقق بخطوتين على الموقع والتطبيق معًا. احفظ أكواد الاسترداد دي في مكان آمن، مش هتظهر تاني.'
      : 'Two-factor is on for website and app. Save these recovery codes somewhere safe; they will not be shown again.');
    await refresh();
  });

  const disable = () => run(async () => {
    await totpDisable(code.trim());
    setCode('');
    setRecoveryCodes([]);
    setNotice(isAr ? 'اتقفل التحقق بخطوتين.' : 'Two-factor turned off.');
    await refresh();
  });

  const regenerate = () => run(async () => {
    const codes = await recoveryRegenerate(code.trim());
    setRecoveryCodes(codes);
    setCode('');
    setNotice(isAr ? 'دي أكواد استرداد جديدة، والقديمة اتلغت.' : 'New recovery codes; the old ones are void.');
    await refresh();
  });

  const removeLegacy = () => run(async () => {
    const { data } = await supabase.auth.mfa.listFactors();
    const factor = data?.totp?.[0];
    if (factor) {
      const { error: unenrollError } = await supabase.auth.mfa.unenroll({ factorId: factor.id });
      if (unenrollError) throw unenrollError;
    }
    setLegacyFactor(false);
    setNotice(isAr ? 'اتشال التحقق القديم الخاص بالموقع بس.' : 'Legacy web-only factor removed.');
  });

  const revoke = (session: DeviceSession) => run(async () => {
    const result = await revokeDeviceSession(session.id);
    if (result.was_current) {
      await supabase.auth.signOut();
      window.location.href = '/';
      return;
    }
    setNotice(isAr ? 'اتلغت الجلسة، والجهاز ده هيخرج فورًا.' : 'Session revoked; that device is signed out now.');
    await refresh();
  });

  const revokeOthers = () => run(async () => {
    await revokeOtherSessions();
    setNotice(isAr ? 'خرجت من كل الأجهزة التانية.' : 'Signed out everywhere else.');
    await refresh();
  });

  const requestDeletion = () => run(async () => {
    const deleteAfter = await requestAccountDeletion(deleteEmail.trim(), deleteCode.trim() || undefined);
    setShowDelete(false);
    setNotice(isAr
      ? `الحذف اتجدول ليوم ${new Date(deleteAfter).toLocaleDateString('ar-EG-u-nu-latn')}. تقدر تلغي في أي وقت قبلها بتسجيل الدخول. هنخرجك دلوقتي من كل الأجهزة.`
      : `Deletion is scheduled for ${new Date(deleteAfter).toLocaleDateString('en-US')}. Sign back in any time before then to cancel. Signing you out everywhere now.`);
    window.setTimeout(async () => {
      await supabase.auth.signOut();
      window.location.href = '/';
    }, 2500);
  });

  const cancelDeletion = () => run(async () => {
    await cancelAccountDeletion();
    setNotice(isAr ? 'اتلغى حذف الحساب. حسابك زي ما هو.' : 'Deletion cancelled. Your account is untouched.');
    await refresh();
  });

  const inputClass = 'w-full bg-white dark:bg-slate-800 border border-slate-200 dark:border-slate-700 rounded-xl px-4 py-2.5 text-sm text-slate-800 dark:text-white outline-none focus:border-primary focus:ring-2 focus:ring-primary/25';
  const primaryBtn = 'px-5 py-2.5 bg-primary hover:opacity-90 text-white text-xs font-black rounded-xl shadow-md shadow-primary/20 transition disabled:opacity-50 inline-flex items-center gap-1.5';
  const ghostBtn = 'px-4 py-2.5 border border-slate-200 dark:border-white/10 text-xs font-black rounded-xl text-slate-700 dark:text-slate-200 transition hover:border-primary/50 disabled:opacity-50 inline-flex items-center gap-1.5';

  if (!userEmail && !loading && notReady) {
    return (
      <p className="text-sm font-bold text-slate-600 dark:text-slate-300" dir={isAr ? 'rtl' : 'ltr'}>
        {isAr ? 'سجّل الدخول أولًا لإدارة أمان حسابك.' : 'Sign in to manage account security.'}
      </p>
    );
  }

  return (
    <div className="space-y-10 animate-fade-in" dir={isAr ? 'rtl' : 'ltr'}>
      {/* Change password */}
      <div>
        <div className="flex items-center gap-3 mb-6">
          <div className="p-2.5 bg-primary/10 rounded-xl text-primary"><Key className="w-5 h-5" /></div>
          <div>
            <h3 className="text-lg font-black text-slate-800 dark:text-white">{isAr ? 'تغيير كلمة المرور' : 'Change Password'}</h3>
            <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
              {isAr ? 'هنطلب كلمة المرور الحالية الأول، وبعد التغيير هنخرج كل الأجهزة التانية.' : 'We ask for the current password first, then sign out other devices.'}
            </p>
          </div>
        </div>
        <form onSubmit={handleChangePassword} className="space-y-4 max-w-xl bg-slate-50/50 dark:bg-slate-900/40 p-5 rounded-2xl border border-slate-100 dark:border-slate-800">
          <input type="password" value={currentPassword} onChange={(e) => setCurrentPassword(e.target.value)} placeholder={isAr ? 'كلمة المرور الحالية' : 'Current password'} className={inputClass} autoComplete="current-password" />
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <input type="password" value={newPassword} onChange={(e) => setNewPassword(e.target.value)} placeholder={isAr ? 'كلمة المرور الجديدة' : 'New password'} className={inputClass} autoComplete="new-password" />
            <input type="password" value={confirmPassword} onChange={(e) => setConfirmPassword(e.target.value)} placeholder={isAr ? 'تأكيد الجديدة' : 'Confirm new password'} className={inputClass} autoComplete="new-password" />
          </div>
          {passwordFeedback === 'success' ? (
            <p className="flex items-center gap-2 text-emerald-600 text-xs font-bold bg-emerald-500/10 p-3 rounded-xl border border-emerald-500/20">
              <CheckCircle className="w-4 h-4" /> {isAr ? 'تم تغيير كلمة المرور بنجاح!' : 'Password changed successfully!'}
            </p>
          ) : passwordFeedback ? (
            <p className="flex items-center gap-2 text-red-500 text-xs font-bold bg-red-500/10 p-3 rounded-xl border border-red-500/20">
              <AlertCircle className="w-4 h-4" /> {passwordFeedback}
            </p>
          ) : null}
          <div className="flex justify-end">
            <button type="submit" disabled={isChangingPassword} className={primaryBtn}>
              {isChangingPassword && <RefreshCw className="w-3.5 h-3.5 animate-spin" />}
              {isAr ? 'تحديث كلمة المرور' : 'Update Password'}
            </button>
          </div>
        </form>
      </div>

      {notReady ? (
        <p className="rounded-2xl border border-amber-500/30 bg-amber-500/10 p-4 text-xs font-bold leading-6 text-amber-800 dark:text-amber-200 max-w-xl">
          {isAr
            ? 'أدوات الأمان الموحدة (التحقق بخطوتين للموقع والتطبيق، الجلسات، حذف الحساب) لسه بتتفعّل على السيرفر. أول ما تخلص هتظهر هنا وتشتغل من التطبيق كمان.'
            : 'The unified security tools (2FA for web and app, sessions, account deletion) are still being switched on server-side.'}
        </p>
      ) : (
        <>
          {/* Two-factor */}
          <div className="pt-8 border-t border-slate-100 dark:border-slate-800/60">
            <div className="flex items-center gap-3 mb-4">
              <div className="p-2.5 bg-[#007472]/10 rounded-xl text-[#007472] dark:text-[#2AC3BB]"><Shield className="w-5 h-5" /></div>
              <div>
                <h3 className="text-lg font-black text-slate-800 dark:text-white">
                  {isAr ? 'التحقق بخطوتين (2FA)' : 'Two-Factor Authentication (2FA)'}
                </h3>
                <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
                  {isAr
                    ? 'بيحمي دخول الموقع والتطبيق معًا: جهاز جديد لازم يوافق عليه جهاز موثوق برقم مطابقة، أو يكتب كود تطبيق المصادقة، أو كود يوصله على البريد لو الجهاز الموثوق مش متصل.'
                    : 'Protects website and app sign-in together: a new device needs number-matching approval from a trusted device, an authenticator code, or an email code when the trusted device is offline.'}
                </p>
              </div>
            </div>

            {loading ? (
              <RefreshCw className="w-5 h-5 animate-spin text-primary" />
            ) : twoFactorEnabled ? (
              <div className="max-w-xl space-y-4">
                <p className="flex items-center gap-2 text-emerald-600 text-xs font-bold bg-emerald-500/10 p-3 rounded-xl border border-emerald-500/20">
                  <CheckCircle className="w-4 h-4 shrink-0" />
                  {isAr
                    ? `مفعّل على الموقع والتطبيق. أكواد الاسترداد المتبقية: ${recoveryLeft}.`
                    : `On for website and app. Recovery codes left: ${recoveryLeft}.`}
                </p>
                <div className="flex flex-wrap gap-2">
                  <input
                    value={code}
                    onChange={(e) => setCode(e.target.value.toUpperCase())}
                    placeholder={isAr ? 'كود حالي أو كود استرداد' : 'Current or recovery code'}
                    className={`${inputClass} max-w-56 text-center font-mono tracking-widest`}
                    dir="ltr"
                    autoComplete="one-time-code"
                  />
                  <button type="button" disabled={busy || code.trim().length < 6} onClick={regenerate} className={ghostBtn}>
                    {isAr ? 'أكواد استرداد جديدة' : 'New recovery codes'}
                  </button>
                  <button type="button" disabled={busy || code.trim().length < 6} onClick={disable} className="px-4 py-2.5 border border-rose-500/30 text-xs font-black rounded-xl text-rose-600 transition hover:bg-rose-500 hover:text-white disabled:opacity-50">
                    {isAr ? 'إيقاف التحقق بخطوتين' : 'Turn off 2FA'}
                  </button>
                </div>
              </div>
            ) : enrollSecret ? (
              <div className="max-w-xl space-y-4 bg-slate-50/50 dark:bg-slate-900/40 p-5 rounded-2xl border border-slate-100 dark:border-slate-800">
                <p className="text-xs font-bold text-slate-600 dark:text-slate-300">
                  {isAr ? '1. امسح الـ QR بتطبيق المصادقة (Google Authenticator أو غيره)، أو اكتب المفتاح يدويًا:' : '1. Scan with your authenticator app, or type the key manually:'}
                </p>
                <div className="flex flex-col sm:flex-row items-center gap-5">
                  {enrollQr ? <img src={enrollQr} alt="TOTP QR" className="w-36 h-36 rounded-xl border border-slate-200 bg-white p-2" /> : null}
                  <code className="block break-all rounded-lg border border-slate-200 bg-white px-3 py-2 font-mono text-xs font-bold text-[#007472] dark:border-slate-700 dark:bg-slate-900 dark:text-[#2AC3BB]" dir="ltr">
                    {enrollSecret}
                  </code>
                </div>
                <p className="text-xs font-bold text-slate-600 dark:text-slate-300">
                  {isAr ? '2. اكتب الكود اللي ظهر في التطبيق للتأكيد:' : '2. Enter the code from the app to confirm:'}
                </p>
                <div className="flex gap-2">
                  <input
                    value={code}
                    onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))}
                    placeholder="000000"
                    maxLength={6}
                    className={`${inputClass} max-w-44 text-center font-mono text-lg font-black tracking-[0.3em]`}
                    dir="ltr"
                    autoComplete="one-time-code"
                  />
                  <button type="button" disabled={busy || code.length !== 6} onClick={confirmEnroll} className={primaryBtn}>
                    {busy && <RefreshCw className="w-3.5 h-3.5 animate-spin" />}
                    {isAr ? 'تفعيل' : 'Enable'}
                  </button>
                </div>
              </div>
            ) : (
              <button type="button" disabled={busy} onClick={startEnroll} className={primaryBtn}>
                <Shield className="w-4 h-4" />
                {isAr ? 'تفعيل التحقق بخطوتين' : 'Enable two-factor'}
              </button>
            )}

            {recoveryCodes.length > 0 ? (
              <div className="mt-4 max-w-xl rounded-2xl border border-amber-500/30 bg-amber-500/10 p-4">
                <p className="text-xs font-black text-amber-800 dark:text-amber-200">
                  {isAr ? 'أكواد الاسترداد — كل كود بيشتغل مرة واحدة. احفظها بره الجهاز ده:' : 'Recovery codes — each works once. Store them off this device:'}
                </p>
                <div className="mt-3 grid grid-cols-2 gap-2 font-mono text-sm font-black text-slate-800 dark:text-white" dir="ltr">
                  {recoveryCodes.map((item) => <span key={item} className="rounded-lg bg-white/70 px-3 py-1.5 text-center dark:bg-slate-900/60">{item}</span>)}
                </div>
              </div>
            ) : null}

            {legacyFactor ? (
              <div className="mt-4 max-w-xl rounded-2xl border border-slate-200 bg-slate-50/70 p-4 dark:border-white/10 dark:bg-slate-900/40">
                <p className="text-xs font-bold leading-6 text-slate-600 dark:text-slate-300">
                  {isAr
                    ? 'عندك كمان تحقق قديم خاص بالموقع بس. بعد ما تفعّل التحقق الموحد فوق، شيل القديم عشان ما يطلبش منك كودين.'
                    : 'You also have a legacy web-only factor. Once unified 2FA is on, remove the old one so you are not asked twice.'}
                </p>
                <button type="button" disabled={busy} onClick={removeLegacy} className={`${ghostBtn} mt-3`}>
                  {isAr ? 'إزالة التحقق القديم' : 'Remove legacy factor'}
                </button>
              </div>
            ) : null}
          </div>

          {/* Sessions */}
          <div className="pt-8 border-t border-slate-100 dark:border-slate-800/60">
            <div className="flex flex-wrap items-center justify-between gap-3 mb-5">
              <div>
                <h3 className="text-lg font-black text-slate-800 dark:text-white">
                  {isAr ? 'الأجهزة والجلسات النشطة' : 'Active devices and sessions'}
                </h3>
                <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
                  {isAr ? 'الموقع والتطبيق في قائمة واحدة. إنهاء جلسة بيخرّج الجهاز ده فورًا.' : 'Website and app in one list. Revoking signs that device out immediately.'}
                </p>
              </div>
              {sessions.length > 1 ? (
                <button type="button" disabled={busy} onClick={revokeOthers} className="px-4 py-2 bg-rose-500/10 hover:bg-rose-500 text-rose-600 hover:text-white border border-rose-500/20 rounded-xl font-black text-xs transition disabled:opacity-50">
                  {isAr ? 'تسجيل الخروج من كل الأجهزة التانية' : 'Sign out everywhere else'}
                </button>
              ) : null}
            </div>
            {loading ? (
              <RefreshCw className="w-5 h-5 animate-spin text-primary" />
            ) : sessions.length === 0 ? (
              <p className="text-xs font-bold text-slate-500">{isAr ? 'لا توجد جلسات مسجلة بعد.' : 'No sessions recorded yet.'}</p>
            ) : (
              <ul className="space-y-2 max-w-2xl">
                {sessions.map((session) => (
                  <li key={session.id} className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-slate-100 bg-white px-4 py-3 dark:border-slate-800 dark:bg-slate-900/60">
                    <div className="flex items-center gap-3">
                      <span className="rounded-lg bg-slate-100 p-2 text-slate-500 dark:bg-slate-800">
                        {session.platform === 'web' ? <Laptop className="w-5 h-5" /> : <Smartphone className="w-5 h-5" />}
                      </span>
                      <div>
                        <p className="text-sm font-black text-slate-800 dark:text-white">
                          {session.device_name}
                          {session.current ? (
                            <span className="ms-2 rounded-full bg-emerald-500/10 px-2 py-0.5 text-[11px] font-black text-emerald-600 ring-1 ring-emerald-500/25">
                              {isAr ? 'الجهاز ده' : 'This device'}
                            </span>
                          ) : null}
                          {twoFactorEnabled && !session.trusted ? (
                            <span className="ms-2 rounded-full bg-amber-500/10 px-2 py-0.5 text-[11px] font-black text-amber-700 ring-1 ring-amber-500/25">
                              {isAr ? 'لسه ما أكملش التحقق' : 'Not verified yet'}
                            </span>
                          ) : null}
                        </p>
                        <p className="mt-0.5 text-[11px] font-semibold text-slate-500 dark:text-slate-400">
                          {[session.platform === 'web' ? (isAr ? 'موقع' : 'Website') : (isAr ? 'تطبيق' : 'App'),
                            session.location || '',
                            session.ip_address || '',
                            `${isAr ? 'آخر نشاط' : 'Last active'} ${new Date(session.last_seen_at).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-US')}`,
                          ].filter(Boolean).join(' · ')}
                        </p>
                      </div>
                    </div>
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => revoke(session)}
                      className="px-3 py-1.5 rounded-lg bg-rose-500/10 text-xs font-black text-rose-500 transition hover:bg-rose-500 hover:text-white disabled:opacity-50"
                    >
                      {session.current ? (isAr ? 'تسجيل خروج الجهاز ده' : 'Sign out this device') : (isAr ? 'إنهاء الجلسة' : 'Revoke')}
                    </button>
                  </li>
                ))}
              </ul>
            )}
          </div>

          {/* Deletion */}
          <div className="pt-8 border-t border-slate-100 dark:border-slate-800/60">
            <div className="flex items-center gap-3 mb-4">
              <div className="p-2.5 bg-rose-500/10 rounded-xl text-rose-500"><Trash2 className="w-5 h-5" /></div>
              <div>
                <h3 className="text-lg font-black text-slate-800 dark:text-white">{isAr ? 'حذف الحساب' : 'Delete account'}</h3>
                <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
                  {isAr
                    ? 'الحذف بيتم بعد 7 أيام من الطلب، وتقدر تلغي بتسجيل الدخول في أي وقت قبلها. بعدها اختباراتك وبياناتك بتتمسح نهائيًا.'
                    : 'Deletion happens 7 days after the request; sign back in any time before then to cancel. After that your quizzes and data are permanently removed.'}
                </p>
              </div>
            </div>
            {deletion ? (
              <div className="max-w-xl rounded-2xl border border-rose-500/25 bg-rose-500/5 p-4">
                <p className="text-xs font-black text-rose-700 dark:text-rose-300">
                  {isAr
                    ? `الحذف مجدول ليوم ${new Date(deletion.delete_after).toLocaleDateString('ar-EG-u-nu-latn')}.`
                    : `Deletion scheduled for ${new Date(deletion.delete_after).toLocaleDateString('en-US')}.`}
                </p>
                <button type="button" disabled={busy} onClick={cancelDeletion} className={`${primaryBtn} mt-3`}>
                  {isAr ? 'إلغاء حذف الحساب' : 'Cancel deletion'}
                </button>
              </div>
            ) : showDelete ? (
              <div className="max-w-xl space-y-3 rounded-2xl border border-rose-500/25 bg-rose-500/5 p-4">
                <p className="text-xs font-bold leading-6 text-slate-600 dark:text-slate-300">
                  {isAr
                    ? `للتأكيد اكتب بريد حسابك (${userEmail})${twoFactorEnabled ? ' وكود التحقق بخطوتين الحالي' : ''}.`
                    : `Type your account email (${userEmail})${twoFactorEnabled ? ' and a current two-factor code' : ''} to confirm.`}
                </p>
                <input value={deleteEmail} onChange={(e) => setDeleteEmail(e.target.value)} placeholder={userEmail} className={inputClass} dir="ltr" autoComplete="email" />
                {twoFactorEnabled ? (
                  <input value={deleteCode} onChange={(e) => setDeleteCode(e.target.value.toUpperCase())} placeholder={isAr ? 'كود التحقق' : 'Two-factor code'} className={`${inputClass} max-w-56 text-center font-mono tracking-widest`} dir="ltr" autoComplete="one-time-code" />
                ) : null}
                <div className="flex flex-wrap gap-2">
                  <button type="button" disabled={busy || !deleteEmail.trim()} onClick={requestDeletion} className="px-5 py-2.5 bg-rose-500 hover:bg-rose-600 text-white text-xs font-black rounded-xl transition disabled:opacity-50">
                    {isAr ? 'جدولة حذف حسابي' : 'Schedule my deletion'}
                  </button>
                  <button type="button" disabled={busy} onClick={() => setShowDelete(false)} className={ghostBtn}>
                    {isAr ? 'تراجع' : 'Keep my account'}
                  </button>
                </div>
              </div>
            ) : (
              <button type="button" onClick={() => setShowDelete(true)} className="px-4 py-2.5 border border-rose-500/30 text-xs font-black rounded-xl text-rose-600 transition hover:bg-rose-500 hover:text-white">
                {isAr ? 'طلب حذف الحساب' : 'Request account deletion'}
              </button>
            )}
          </div>
        </>
      )}

      {notice ? (
        <p className="max-w-xl rounded-xl border border-emerald-500/25 bg-emerald-500/10 p-3 text-xs font-bold leading-6 text-emerald-800 dark:text-emerald-200">{notice}</p>
      ) : null}
      {error ? (
        <p role="alert" className="flex max-w-xl items-center gap-2 rounded-xl border border-rose-500/25 bg-rose-500/10 p-3 text-xs font-bold text-rose-700 dark:text-rose-300">
          <AlertCircle className="h-4 w-4 shrink-0" /> {error}
        </p>
      ) : null}
    </div>
  );
}
