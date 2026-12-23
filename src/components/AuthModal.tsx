import React, { useEffect, useRef, useState } from 'react';
import { AlertCircle, ArrowRight, Check, Chrome, Eye, EyeOff, Lock, Mail, Moon, RefreshCw, ShieldCheck, Star, Sun, User as UserIcon, X } from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import { useTheme } from '../context/ThemeContext';
import { OtpInput } from './OtpInput';
import { EmailVerificationStep } from './EmailVerificationStep';
import { SecurityChallengePanel } from './SecurityGate';
import { MainLogo } from './MainLogo';
import { isStrongPassword, passwordRequirementMessage } from '../lib/passwordPolicy';
import { validateSignUpFields } from '../lib/authFormValidation';
import OverlayPortal from './OverlayPortal';

interface AuthModalProps {
  isOpen: boolean;
  onClose: () => void;
  initialMode?: 'login' | 'register';
}

export const AuthModal: React.FC<AuthModalProps> = ({ isOpen, onClose, initialMode = 'login' }) => {
  const { signIn, signInWithGoogle, signUp, verifyMfaCode, securityChallenge, passwordRecovery, clearPasswordRecovery, requestPasswordReset, verifyRecoveryCode, updatePassword, accountBlockedMessage } = useAuth();
  const { darkMode, setDarkMode } = useTheme();
  const [showPassword, setShowPassword] = useState(false);

  const [mode, setMode] = useState<'login' | 'register'>(initialMode);
  const [username, setUsername] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState('');
  const [success, setSuccess] = useState('');
  const [loading, setLoading] = useState(false);
  const [googleLoading, setGoogleLoading] = useState(false);
  const [step, setStep] = useState<'form' | 'email' | '2fa' | 'forgot' | 'forgot-sent' | 'reset' | 'reset-success'>('form');
  const [verificationCode, setVerificationCode] = useState('');
  const [otpStatus, setOtpStatus] = useState<'idle' | 'checking' | 'success' | 'error'>('idle');
  const otpSuccessRef = useRef(false);
  const [newPassword, setNewPassword] = useState('');
  const [confirmPassword, setConfirmPassword] = useState('');
  const [isVerifying2FA, setIsVerifying2FA] = useState(false);

  useEffect(() => {
    if (!isOpen) return;
    setMode(initialMode);
    // A correct recovery code flips passwordRecovery, which changes initialMode and used to
    // bounce this modal straight to the reset step, cutting the success animation short.
    if (otpSuccessRef.current) return;
    setError('');
    setSuccess('');
    setStep(passwordRecovery ? 'reset' : 'form');
    setVerificationCode('');
    setNewPassword('');
    setConfirmPassword('');
  }, [isOpen, initialMode]);

  useEffect(() => {
    if (!isOpen) return;

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        clearPasswordRecovery();
        onClose();
      }
    };
    document.addEventListener('keydown', handleKeyDown);
    document.body.style.overflow = 'hidden';

    return () => {
      document.removeEventListener('keydown', handleKeyDown);
      document.body.style.overflow = 'unset';
    };
  }, [isOpen, onClose]);

  useEffect(() => {
    if (isOpen && accountBlockedMessage) setError(accountBlockedMessage);
  }, [isOpen, accountBlockedMessage]);

  const handleAuth = async (event: React.FormEvent) => {
    event.preventDefault();
    setLoading(true);
    setError('');
    setSuccess('');

    const cleanEmail = email.trim().toLowerCase();
    const cleanName = username.trim();

    try {
      if (mode === 'register') {
        const validationError = validateSignUpFields(cleanName, password, 'ar');
        if (validationError) {
          setError(validationError);
          setLoading(false);
          return;
        }

        await signUp(cleanEmail, password, cleanName);
        setSuccess('');
        setStep('email');
      } else {
        const result = await signIn(cleanEmail, password);
        if (result.status === 'MFA_REQUIRED') {
          setStep('2fa');
          setLoading(false);
          return;
        }
        onClose();
      }
    } catch (err: any) {
      if (err?.code === 'EMAIL_NOT_CONFIRMED') {
        setStep('email');
      } else {
        setError(err.message || 'حدث خطأ غير متوقع أثناء تسجيل الدخول.');
      }
    } finally {
      setLoading(false);
    }
  };

  const handlePasswordResetRequest = async (event: React.FormEvent) => {
    event.preventDefault();
    setLoading(true);
    setError('');
    setSuccess('');

    try {
      await requestPasswordReset(email.trim().toLowerCase());
      setSuccess('إذا كان البريد مرتبطاً بحساب، ستصلك رسالة تحتوي على رمز من 6 أرقام لاستعادة كلمة المرور.');
      setStep('forgot-sent');
    } catch (err: any) {
      setError(err?.message || 'تعذر إرسال رابط الاستعادة حالياً. حاول مرة أخرى بعد قليل.');
    } finally {
      setLoading(false);
    }
  };

  const submitRecoveryCode = async (code: string) => {
    if (!/^\d{6}$/.test(code)) return;
    setLoading(true);
    setError('');
    setOtpStatus('checking');
    otpSuccessRef.current = true;
    try {
      await verifyRecoveryCode(email.trim().toLowerCase(), code);
      setOtpStatus('success');
      await new Promise((resolve) => window.setTimeout(resolve, 1700));
      setVerificationCode('');
      setSuccess('');
      setOtpStatus('idle');
      setStep('reset');
      otpSuccessRef.current = false;
    } catch (err: any) {
      otpSuccessRef.current = false;
      setOtpStatus('error');
      setError(err?.message || 'الرمز غير صحيح أو منتهي الصلاحية.');
    } finally {
      setLoading(false);
    }
  };

  const handleRecoveryCode = (event: React.FormEvent) => {
    event.preventDefault();
    if (otpStatus === 'idle') void submitRecoveryCode(verificationCode);
  };

  const handlePasswordUpdate = async (event: React.FormEvent) => {
    event.preventDefault();
    setError('');
    setSuccess('');

    if (newPassword !== confirmPassword) {
      setError('كلمتا المرور غير متطابقتين.');
      return;
    }
    if (!isStrongPassword(newPassword)) {
      setError(passwordRequirementMessage('ar'));
      return;
    }

    setLoading(true);
    try {
      await updatePassword(newPassword);
      clearPasswordRecovery();
      setSuccess('تم تحديث كلمة المرور بنجاح. يمكنك الآن تسجيل الدخول بأمان.');
      setStep('reset-success');
      setPassword('');
      setNewPassword('');
      setConfirmPassword('');
    } catch (err: any) {
      setError(err?.message || 'تعذر تحديث كلمة المرور حالياً. أعد فتح الرابط وحاول مرة أخرى.');
    } finally {
      setLoading(false);
    }
  };

  const handleMfaVerify = async (event: React.FormEvent) => {
    event.preventDefault();
    if (verificationCode.length !== 6) {
      setError('أدخل رمز التحقق المكوّن من 6 أرقام.');
      return;
    }

    setIsVerifying2FA(true);
    setError('');
    try {
      await verifyMfaCode(verificationCode);
      onClose();
    } catch (err: any) {
      setError(err.message || 'رمز التحقق غير صحيح أو منتهي الصلاحية.');
    } finally {
      setIsVerifying2FA(false);
    }
  };

  const handleGoogleSignIn = async () => {
    if (googleLoading || loading) return;
    setGoogleLoading(true);
    setError('');
    setSuccess('');
    try {
      const signedIn = await signInWithGoogle();
      if (signedIn) {
        onClose();
      } else {
        setError('تم إلغاء اختيار حساب Google أو لم يرجع التطبيق بنتيجة. اضغط المحاولة مرة أخرى.');
      }
    } catch (err: any) {
      setError(err?.message || 'تعذر فتح تسجيل الدخول بجوجل. حاول مرة أخرى.');
    } finally {
      setGoogleLoading(false);
    }
  };

  const switchMode = () => {
    setMode((current) => current === 'login' ? 'register' : 'login');
    setError('');
    setSuccess('');
    clearPasswordRecovery();
    setStep('form');
    setVerificationCode('');
    setNewPassword('');
    setConfirmPassword('');
  };

  const handleClose = () => {
    clearPasswordRecovery();
    onClose();
  };

  if (!isOpen) return null;

  const isRegister = mode === 'register';
  const isBusy = loading || googleLoading;

  return (
    <OverlayPortal>
    <div className="soft-auth fixed inset-0 z-[9999] flex items-center justify-center overflow-y-auto overscroll-contain p-3 sm:p-6" dir="rtl">
      <button
        type="button"
        aria-label="إغلاق نافذة تسجيل الدخول"
        className="absolute inset-0 cursor-default bg-slate-950/60 backdrop-blur-md motion-safe:animate-in motion-safe:fade-in motion-safe:duration-200"
        onClick={handleClose}
      />

      <div
        role="dialog"
        aria-modal="true"
        aria-labelledby="auth-dialog-title"
        className="soft-auth__panel relative my-auto flex max-h-[calc(100dvh-1.5rem)] w-full max-w-md lg:max-w-4xl overflow-y-auto rounded-[2rem] border border-white/60 dark:border-white/10 bg-white/90 dark:bg-slate-950/90 backdrop-blur-2xl motion-safe:animate-in motion-safe:fade-in motion-safe:zoom-in-95 motion-safe:duration-300 sm:max-h-[calc(100dvh-3rem)]"
        onClick={(event) => event.stopPropagation()}
      >
        <section className="relative hidden w-[42%] shrink-0 overflow-hidden bg-[#EAF4F1] p-8 text-slate-900 dark:bg-[#031717] dark:text-white lg:flex lg:flex-col lg:justify-between">
          <div className="pointer-events-none absolute -left-24 top-12 h-64 w-64 rounded-full border border-[#2AC3BB]/10" />
          <div className="pointer-events-none absolute -left-10 top-28 h-44 w-44 rounded-full border border-[#2AC3BB]/15" />
          <div className="pointer-events-none absolute -bottom-24 -right-24 h-72 w-72 rounded-full bg-[#007472]/25 blur-[90px]" />
          <div className="relative z-10" dir="ltr">
            <MainLogo size="sm" showText />
            <p className="mt-1 text-xs font-bold text-primary dark:text-cyan-100/85" dir="rtl">تعلم أذكى، خطوة بخطوة</p>
          </div>

          <div className="relative z-10 py-10">
            <span className="inline-flex items-center gap-2 rounded-full border border-[#007472]/25 bg-white/70 px-3.5 py-1.5 text-xs font-black text-primary shadow-[0_8px_20px_-10px_rgba(0,116,114,0.5)] dark:border-[#2AC3BB]/30 dark:bg-[#2AC3BB]/10 dark:text-[#2AC3BB]">
              <span className="h-2 w-2 rounded-full bg-[#2AC3BB] animate-pulse" aria-hidden="true" />
              مساحة تعلم شخصية
            </span>
            <h3 className="mt-5 text-3xl sm:text-4xl font-black leading-[1.25] tracking-tight text-slate-900 dark:text-white">
              كل سؤال يقرّبك من <span className="bg-gradient-to-l from-[#2AC3BB] via-[#007472] to-[#EE8361] dark:via-[#FCF6EE] bg-clip-text text-transparent">هدفك.</span>
            </h3>
            <p className="mt-5 text-sm leading-7 text-slate-600 dark:text-slate-200">
              احفظ اختباراتك، تابع تقدمك، وخلي أدوات الذكاء الاصطناعي تساعدك تذاكر بوضوح أكبر.
            </p>
          </div>

          <div className="relative z-10 grid grid-cols-3 gap-2.5">
            {[
              { icon: Star, label: 'توليد ذكي' },
              { icon: ShieldCheck, label: 'تقدم محفوظ' },
              { icon: Check, label: 'نتائج واضحة' },
            ].map(({ icon: Icon, label }) => (
              <div key={label} className="rounded-2xl border border-white/70 bg-white/75 p-3 shadow-[0_14px_28px_-16px_rgba(18,59,47,0.35),inset_0_1px_0_rgba(255,255,255,0.9)] dark:border-white/15 dark:bg-white/[0.08] dark:shadow-none">
                <Icon className="h-4 w-4 text-[#2AC3BB]" aria-hidden="true" />
                <p className="mt-2 text-xs font-black text-slate-800 dark:text-white">{label}</p>
              </div>
            ))}
          </div>
        </section>

        <section className="min-w-0 flex-1 bg-white/80 dark:bg-slate-950/70 backdrop-blur-xl p-5 sm:p-8">
          <div className="mb-7 flex items-start justify-between gap-4">
            <div>
              <div className="mb-3 inline-flex items-center gap-2 rounded-full border border-primary/20 bg-primary/10 px-3 py-1.5 text-xs font-black text-primary dark:border-primary/30 dark:bg-primary/20 dark:text-primary-light">
                <Star className="h-3.5 w-3.5" aria-hidden="true" />
                {step === 'email' ? 'تأكيد البريد' : step === '2fa' ? 'حماية الحساب' : step === 'forgot' || step === 'forgot-sent' ? 'استعادة الوصول' : step === 'reset' || step === 'reset-success' ? 'تعيين كلمة المرور' : 'أهلاً بك في Quiz Space'}
              </div>
              <h2 id="auth-dialog-title" className="text-2xl font-black tracking-tight text-slate-950 sm:text-3xl dark:text-white">
                {step === 'email'
                  ? 'تفقد بريدك الإلكتروني'
                  : step === '2fa'
                    ? 'تأكيد إضافي للحساب'
                    : step === 'forgot' || step === 'forgot-sent'
                      ? 'استعد حسابك بسهولة'
                      : step === 'reset' || step === 'reset-success'
                        ? 'اختر كلمة مرور جديدة'
                        : (isRegister ? 'أنشئ حسابك' : 'أهلاً بعودتك')}
              </h2>
              <p className="mt-2 max-w-md text-xs leading-6 text-slate-600 sm:text-sm dark:text-slate-300">
                {step === 'email'
                  ? 'أرسلنا رمز التفعيل إلى بريدك. اكتبه هنا لتأكيد الحساب.'
                  : step === '2fa'
                    ? 'أدخل الرمز المكوّن من 6 أرقام من تطبيق المصادقة للمتابعة بأمان.'
                    : step === 'forgot' || step === 'forgot-sent'
                      ? 'أدخل بريدك وسنرسل لك رمزاً من 6 أرقام للعودة إلى حسابك.'
                      : step === 'reset' || step === 'reset-success'
                        ? 'استخدم كلمة مرور قوية جديدة لحماية اختباراتك وتقدمك.'
                        : (isRegister ? 'ابدأ مساحة تعلمك واحفظ تقدمك من أول اختبار.' : 'سجّل الدخول لمتابعة اختباراتك وتقدمك.')}
              </p>
            </div>
            <div className="flex shrink-0 items-center gap-2">
            <button
              type="button"
              onClick={() => setDarkMode(!darkMode)}
              className="soft-auth__google flex h-11 w-11 items-center justify-center rounded-full border border-slate-200 bg-white text-slate-600 hover:text-slate-950 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB]/40 dark:border-slate-700 dark:bg-slate-900 dark:text-amber-200 dark:hover:text-amber-100"
              aria-label={darkMode ? 'التبديل إلى الوضع الفاتح' : 'التبديل إلى الوضع الداكن'}
              aria-pressed={darkMode}
            >
              <span key={darkMode ? 'sun' : 'moon'} className="soft-auth__theme-icon flex">
                {darkMode ? <Sun className="h-5 w-5" aria-hidden="true" /> : <Moon className="h-5 w-5" aria-hidden="true" />}
              </span>
            </button>
            <button
              type="button"
              onClick={handleClose}
              className="flex h-11 w-11 shrink-0 items-center justify-center rounded-2xl text-slate-400 transition-colors duration-200 hover:bg-slate-100 hover:text-slate-950 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB]/40 dark:hover:bg-slate-800 dark:hover:text-white"
              aria-label="إغلاق"
            >
              <X className="h-5 w-5" aria-hidden="true" />
            </button>
            </div>
          </div>

          {step === 'email' ? (
            <EmailVerificationStep
              email={email.trim().toLowerCase()}
              lang="ar"
              onVerified={() => { onClose(); }}
              onBack={() => { setStep('form'); setSuccess(''); setError(''); }}
            />
          ) : step === 'forgot' ? (
            <form onSubmit={handlePasswordResetRequest} className="space-y-5" noValidate>
              <AuthField label="البريد الإلكتروني" htmlFor="auth-reset-email" icon={<Mail className="h-4.5 w-4.5" aria-hidden="true" />}>
                <input
                  id="auth-reset-email"
                  type="email"
                  value={email}
                  onChange={(event) => setEmail(event.target.value)}
                  required
                  autoFocus
                  autoComplete="email"
                  placeholder="you@example.com"
                  aria-invalid={Boolean(error)}
                  aria-describedby={error ? 'auth-error' : 'auth-reset-help'}
                  className={fieldClassName}
                  dir="ltr"
                />
              </AuthField>
              <p id="auth-reset-help" className="-mt-1 px-1 text-xs leading-5 text-slate-600 dark:text-slate-300">لن نوضح ما إذا كان البريد مسجلاً حفاظاً على خصوصية الحسابات.</p>
              {error && <AuthError message={error} />}
              <button
                type="submit"
                disabled={isBusy || !email.trim()}
                className="flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-gradient-to-r from-primary to-primary-hover px-5 py-3 text-sm font-black text-white shadow-lg shadow-primary/25 transition-all duration-200 hover:opacity-95 active:scale-[0.985] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary/30 cursor-pointer"
              >
                {loading ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : <Mail className="h-4 w-4" aria-hidden="true" />}
                إرسال رمز الاستعادة
              </button>
              <button
                type="button"
                onClick={() => { setStep('form'); setError(''); setSuccess(''); }}
                className="min-h-11 w-full rounded-2xl px-4 text-xs font-black text-primary transition-colors duration-200 hover:underline hover:opacity-85 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/30 dark:text-primary-light cursor-pointer"
              >
                العودة لتسجيل الدخول
              </button>
            </form>
          ) : step === 'forgot-sent' ? (
            <form onSubmit={handleRecoveryCode} className="space-y-5 py-1 text-center" noValidate>
              <div className="mx-auto flex h-16 w-16 items-center justify-center rounded-3xl bg-emerald-100 text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300">
                <Mail className="h-8 w-8" aria-hidden="true" />
              </div>
              <div className="space-y-2">
                <h3 className="text-lg font-black text-slate-900 dark:text-white">أدخل الرمز اللي وصلك</h3>
                <p className="mx-auto max-w-sm text-sm leading-7 text-slate-600 dark:text-slate-300">إذا كان البريد مرتبطاً بحساب، أرسلنا رمزاً من 6 أرقام إلى <span className="break-all font-black text-primary dark:text-primary-light" dir="ltr">{email}</span>.</p>
              </div>
              <OtpInput id="auth-recovery-code" value={verificationCode} onChange={(v) => { setVerificationCode(v); if (v) setError(''); }} label="رمز الاستعادة" status={otpStatus} onComplete={(c) => void submitRecoveryCode(c)} onErrorDone={() => setOtpStatus('idle')} />
              {success && <div role="status" className="rounded-2xl border border-emerald-200 bg-emerald-50 p-3 text-xs font-bold leading-5 text-emerald-700 dark:border-emerald-500/30 dark:bg-emerald-500/10 dark:text-emerald-300">{success}</div>}
              {error && <AuthError message={error} />}
              <div className="space-y-2">
                <button
                  type="button"
                  onClick={() => { setStep('forgot'); setSuccess(''); setError(''); setVerificationCode(''); }}
                  className="flex min-h-11 w-full items-center justify-center rounded-2xl border border-slate-200 px-5 py-3 text-sm font-black text-slate-800 transition-all duration-200 hover:bg-slate-50 dark:border-slate-700 dark:text-white dark:hover:bg-slate-900"
                >
                  إرسال رمز جديد
                </button>
                <button
                  type="button"
                  onClick={() => { setStep('form'); setSuccess(''); setError(''); setVerificationCode(''); }}
                  className="min-h-11 w-full rounded-2xl px-4 text-xs font-black text-primary hover:underline dark:text-primary-light cursor-pointer"
                >
                  العودة لتسجيل الدخول
                </button>
              </div>
            </form>
          ) : step === 'reset' ? (
            <form onSubmit={handlePasswordUpdate} className="space-y-4" noValidate>
              <AuthField label="كلمة المرور الجديدة" htmlFor="auth-new-password" icon={<Lock className="h-4.5 w-4.5" aria-hidden="true" />}>
                <input
                  id="auth-new-password"
                  type="password"
                  value={newPassword}
                  onChange={(event) => setNewPassword(event.target.value)}
                  required
                  autoFocus
                  autoComplete="new-password"
                  minLength={10}
                  aria-invalid={Boolean(error)}
                  aria-describedby={error ? 'auth-error' : 'auth-new-password-help'}
                  placeholder="••••••••"
                  className={fieldClassName}
                  dir="ltr"
                />
              </AuthField>
              <p id="auth-new-password-help" className="-mt-1 px-1 text-xs leading-5 text-slate-600 dark:text-slate-300">{passwordRequirementMessage('ar')}</p>
              <AuthField label="تأكيد كلمة المرور الجديدة" htmlFor="auth-confirm-password" icon={<ShieldCheck className="h-4.5 w-4.5" aria-hidden="true" />}>
                <input
                  id="auth-confirm-password"
                  type="password"
                  value={confirmPassword}
                  onChange={(event) => setConfirmPassword(event.target.value)}
                  required
                  autoComplete="new-password"
                  minLength={10}
                  aria-invalid={Boolean(error)}
                  aria-describedby={error ? 'auth-error' : undefined}
                  placeholder="••••••••"
                  className={fieldClassName}
                  dir="ltr"
                />
              </AuthField>
              {error && <AuthError message={error} />}
              <button
                type="submit"
                disabled={loading || !newPassword || !confirmPassword}
                className="mt-1 flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-gradient-to-r from-primary to-primary-hover px-5 py-3 text-sm font-black text-white shadow-lg shadow-primary/25 transition-all duration-200 hover:opacity-95 active:scale-[0.985] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary/30 cursor-pointer"
              >
                {loading ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : <ShieldCheck className="h-4 w-4" aria-hidden="true" />}
                تحديث كلمة المرور
              </button>
            </form>
          ) : step === 'reset-success' ? (
            <div className="space-y-6 py-3 text-center">
              <div className="mx-auto flex h-16 w-16 items-center justify-center rounded-3xl bg-emerald-100 text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300">
                <Check className="h-8 w-8" aria-hidden="true" />
              </div>
              <div className="space-y-2">
                <h3 className="text-lg font-black text-slate-900 dark:text-white">تم تحديث كلمة المرور</h3>
                <p className="mx-auto max-w-sm text-sm leading-7 text-slate-600 dark:text-slate-300">أصبح حسابك جاهزاً. استخدم كلمة المرور الجديدة لتسجيل الدخول إلى QuizSpace.</p>
              </div>
              {success && <div role="status" className="rounded-2xl border border-emerald-200 bg-emerald-50 p-3 text-xs font-bold leading-5 text-emerald-700 dark:border-emerald-500/30 dark:bg-emerald-500/10 dark:text-emerald-300">{success}</div>}
              <button
                type="button"
                onClick={() => { setStep('form'); setSuccess(''); setError(''); }}
                className="flex min-h-12 w-full items-center justify-center rounded-2xl bg-gradient-to-r from-primary to-primary-hover px-5 py-3 text-sm font-black text-white shadow-lg shadow-primary/25 transition-all duration-200 hover:opacity-95 active:scale-[0.985] focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary/30 cursor-pointer"
              >
                تسجيل الدخول الآن
              </button>
            </div>
          ) : step === '2fa' && securityChallenge?.needsVerification ? (
            <SecurityChallengePanel lang="ar" />
          ) : step === '2fa' ? (
            <form onSubmit={handleMfaVerify} className="space-y-5" noValidate>
              <label htmlFor="auth-mfa-code" className="sr-only">رمز المصادقة الثنائية</label>
              <div className="relative">
                <ShieldCheck className="pointer-events-none absolute inset-y-0 right-4 my-auto h-5 w-5 text-slate-400" aria-hidden="true" />
                <input
                  id="auth-mfa-code"
                  type="text"
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  value={verificationCode}
                  onChange={(event) => setVerificationCode(event.target.value.replace(/\D/g, ''))}
                  maxLength={6}
                  required
                  autoFocus
                  placeholder="000000"
                  aria-invalid={Boolean(error)}
                  aria-describedby={error ? 'auth-error' : undefined}
                  className="min-h-14 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 pr-12 text-center font-mono text-2xl font-black tracking-[0.4em] text-slate-900 outline-none transition duration-200 placeholder:text-slate-400 focus:border-primary focus:bg-white focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-900 dark:text-white dark:placeholder:text-slate-500 dark:focus:bg-slate-900 dark:focus:border-primary dark:focus:ring-primary/20"
                  dir="ltr"
                />
              </div>
              {error && <AuthError message={error} />}
              <button
                type="submit"
                disabled={isVerifying2FA || verificationCode.length !== 6}
                className="flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-gradient-to-r from-primary to-primary-hover px-5 py-3 text-sm font-black text-white shadow-lg shadow-primary/25 transition-all duration-200 hover:opacity-95 active:scale-[0.985] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary/30 cursor-pointer"
              >
                {isVerifying2FA ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : <ShieldCheck className="h-4 w-4" aria-hidden="true" />}
                تأكيد الرمز والمتابعة
              </button>
            </form>
          ) : (
            <>
            <div className="soft-auth__segmented relative mb-6 grid grid-cols-2 rounded-full bg-slate-100 p-1 dark:bg-slate-900" role="tablist" aria-label="تسجيل الدخول أو إنشاء حساب">
              <span
                aria-hidden="true"
                className="soft-auth__thumb absolute inset-y-1 start-1 w-[calc(50%-0.25rem)] rounded-full bg-white dark:bg-slate-800"
                style={{ transform: isRegister ? 'translateX(-100%)' : 'translateX(0)' }}
              />
              {(['login', 'register'] as const).map((value) => (
                <button
                  key={value}
                  type="button"
                  role="tab"
                  aria-selected={mode === value}
                  disabled={isBusy}
                  onClick={() => { if (mode !== value) switchMode(); }}
                  className={`relative z-10 min-h-11 rounded-full px-4 text-sm font-black focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 disabled:cursor-not-allowed ${mode === value ? 'text-slate-900 dark:text-white' : 'text-slate-500 hover:text-slate-800 dark:text-slate-400 dark:hover:text-slate-100'}`}
                >
                  {value === 'login' ? 'تسجيل الدخول' : 'حساب جديد'}
                </button>
              ))}
            </div>
            <form key={mode} onSubmit={handleAuth} className="soft-auth__form space-y-4" noValidate>
              {isRegister && (
                <AuthField label="الاسم الكامل" htmlFor="auth-username" icon={<UserIcon className="h-4.5 w-4.5" aria-hidden="true" />}>
                  <input
                    id="auth-username"
                    type="text"
                    value={username}
                    onChange={(event) => setUsername(event.target.value)}
                    required
                    autoComplete="name"
                    placeholder="أحمد محمد"
                    className={fieldClassName}
                  />
                </AuthField>
              )}

              <AuthField label="البريد الإلكتروني" htmlFor="auth-email" icon={<Mail className="h-4.5 w-4.5" aria-hidden="true" />}>
                <input
                  id="auth-email"
                  type="email"
                  value={email}
                  onChange={(event) => setEmail(event.target.value)}
                  required
                  autoComplete="email"
                  placeholder="you@example.com"
                  aria-invalid={Boolean(error)}
                  aria-describedby={error ? 'auth-error' : undefined}
                  className={fieldClassName}
                  dir="ltr"
                />
              </AuthField>

              <AuthField label="كلمة المرور" htmlFor="auth-password" icon={<Lock className="h-4.5 w-4.5" aria-hidden="true" />}>
                <input
                  id="auth-password"
                  type={showPassword ? 'text' : 'password'}
                  value={password}
                  onChange={(event) => setPassword(event.target.value)}
                  required
                  autoComplete={isRegister ? 'new-password' : 'current-password'}
                  minLength={isRegister ? 10 : 1}
                  aria-describedby={isRegister ? 'auth-password-help' : error ? 'auth-error' : undefined}
                  placeholder="••••••••"
                  className={fieldClassName}
                  style={{ paddingLeft: '3rem' }}
                  dir="ltr"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword((current) => !current)}
                  className="absolute inset-y-0 end-1.5 my-auto flex h-10 w-10 items-center justify-center rounded-full text-slate-400 hover:bg-slate-100 hover:text-slate-700 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 dark:hover:bg-slate-800 dark:hover:text-slate-100"
                  aria-label={showPassword ? 'إخفاء كلمة المرور' : 'إظهار كلمة المرور'}
                  aria-pressed={showPassword}
                >
                  <span key={showPassword ? 'off' : 'on'} className="soft-auth__theme-icon flex">
                    {showPassword ? <EyeOff className="h-4.5 w-4.5" aria-hidden="true" /> : <Eye className="h-4.5 w-4.5" aria-hidden="true" />}
                  </span>
                </button>
              </AuthField>
              {isRegister && <p id="auth-password-help" className="-mt-1 px-1 text-xs leading-5 text-slate-600 dark:text-slate-300">{passwordRequirementMessage('ar')}</p>}
              {!isRegister && (
                <div className="flex justify-start">
                  <button
                    type="button"
                    onClick={() => { setStep('forgot'); setError(''); setSuccess(''); }}
                    className="min-h-11 px-1 text-xs font-black text-primary transition-colors duration-200 hover:opacity-85 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/30 dark:text-primary-light cursor-pointer"
                  >
                    نسيت كلمة المرور؟
                  </button>
                </div>
              )}

              {error && <AuthError message={error} />}
              {success && <div role="status" className="rounded-2xl border border-emerald-200 bg-emerald-50 p-3 text-xs font-bold leading-5 text-emerald-700 dark:border-emerald-500/30 dark:bg-emerald-500/10 dark:text-emerald-300">{success}</div>}

              <button
                type="submit"
                disabled={isBusy}
                className="soft-auth__btn mt-1 flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-[#EE8361] hover:brightness-110 px-5 py-3 text-sm font-black text-[#14100c] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#EE8361] cursor-pointer"
              >
                {loading ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : <ArrowRight className="h-4 w-4 rtl:rotate-180" aria-hidden="true" />}
                {isRegister ? 'إنشاء الحساب' : 'تسجيل الدخول'}
              </button>

              <div className="flex items-center gap-3 py-1" aria-hidden="true">
                <span className="h-px flex-1 bg-slate-200 dark:bg-slate-800" />
                <span className="text-xs font-bold text-slate-400">أو</span>
                <span className="h-px flex-1 bg-slate-200 dark:bg-slate-800" />
              </div>

              <button
                type="button"
                onClick={() => void handleGoogleSignIn()}
                disabled={isBusy}
                className="soft-auth__google flex min-h-12 w-full items-center justify-center gap-3 rounded-2xl border border-slate-300/80 bg-white px-4 py-3 text-sm font-bold text-slate-800 hover:border-slate-400 hover:bg-slate-50 active:scale-[0.985] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-slate-900 dark:border-slate-700 dark:bg-slate-900 dark:text-white dark:hover:bg-slate-800 cursor-pointer"
              >
                {googleLoading ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : (
                  <svg className="h-5 w-5 shrink-0" viewBox="0 0 24 24" aria-hidden="true">
                    <path d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" fill="#4285F4" />
                    <path d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" fill="#34A853" />
                    <path d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" fill="#FBBC05" />
                    <path d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" fill="#EA4335" />
                  </svg>
                )}
                {googleLoading ? 'جارٍ فتح Google...' : 'المتابعة باستخدام Google'}
              </button>

              <div className="mt-3 border-t border-slate-100 pt-4 text-center dark:border-slate-800">
                <button
                  type="button"
                  onClick={switchMode}
                  className="min-h-11 px-3 text-xs font-black text-primary transition-colors duration-200 hover:opacity-85 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/30 dark:text-primary-light cursor-pointer"
                >
                  {isRegister ? 'لديك حساب بالفعل؟ سجّل دخولك' : 'مستخدم جديد؟ أنشئ حسابك الآن'}
                </button>
              </div>
            </form>
            </>
          )}
        </section>
      </div>
    </div>
    </OverlayPortal>
  );
};

const fieldClassName = 'soft-auth__field min-h-12 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 pl-4 pr-11 text-sm font-medium text-slate-900 outline-none placeholder:text-slate-500 focus:border-primary focus:bg-white focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-900 dark:text-white dark:placeholder:text-slate-400 dark:focus:bg-slate-900 dark:focus:border-primary dark:focus:ring-primary/20';

function AuthField({ label, htmlFor, icon, children }: { label: string; htmlFor: string; icon: React.ReactNode; children: React.ReactNode }) {
  return (
    <div className="space-y-2">
      <label htmlFor={htmlFor} className="block px-1 text-xs font-black text-slate-800 dark:text-slate-200">{label}</label>
      <div className="relative">
        <span className="pointer-events-none absolute inset-y-0 right-3.5 my-auto flex h-5 items-center text-slate-400">{icon}</span>
        {children}
      </div>
    </div>
  );
}

function AuthError({ message }: { message: string }) {
  return (
    <div id="auth-error" role="alert" aria-live="assertive" className="soft-auth__error flex items-start gap-2.5 rounded-2xl border border-rose-200 bg-rose-50 p-3 text-xs font-bold leading-5 text-rose-700 dark:border-rose-500/30 dark:bg-rose-500/10 dark:text-rose-200">
      <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
      <span>{message}</span>
    </div>
  );
}
