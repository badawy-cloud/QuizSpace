import React, { useEffect, useState } from 'react';
import {
  AlertCircle,
  ArrowRight,
  Check,
  ChevronLeft,
  Eye,
  EyeOff,
  Lock,
  LogIn,
  Mail,
  Moon,
  RefreshCw,
  ShieldCheck,
  Star,
  Sun,
  User,
} from 'lucide-react';
import { useAuth } from '../context/AuthContext';
import { useTheme } from '../context/ThemeContext';
import { EmailVerificationStep } from '../components/EmailVerificationStep';
import { SecurityChallengePanel } from '../components/SecurityGate';
import { MainLogo } from '../components/MainLogo';
import { passwordRequirementMessage } from '../lib/passwordPolicy';
import { validateSignUpFields } from '../lib/authFormValidation';

export default function Login() {
  const { signIn, signInWithGoogle, signUp, verifyMfaCode, mfaRequired, securityChallenge, accountBlockedMessage } = useAuth();

  const [isRegister, setIsRegister] = useState(() => {
    const path = window.location.pathname.replace(/\/+$/, '').toLowerCase();
    return path.endsWith('/register') || path.endsWith('/signup')
      || new URLSearchParams(window.location.search).get('mode') === 'register';
  });
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [username, setUsername] = useState('');
  const [otpCode, setOtpCode] = useState('');
  const [authStep, setAuthStep] = useState<'form' | 'email'>('form');
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(false);
  const [showPassword, setShowPassword] = useState(false);
  const { darkMode, setDarkMode } = useTheme();
  const [lang, setLang] = useState<'ar' | 'en'>(() => {
    return (localStorage.getItem('quiz_language') as 'ar' | 'en') || 'ar';
  });

  const isAr = lang === 'ar';

  useEffect(() => {
    document.documentElement.dir = isAr ? 'rtl' : 'ltr';
    document.documentElement.lang = lang;
    localStorage.setItem('quiz_language', lang);
  }, [isAr, lang]);

  useEffect(() => {
    if (accountBlockedMessage) setError(isAr ? accountBlockedMessage : 'Unable to access this account right now. The account has been suspended for review. If you believe this is a mistake, please contact support.');
  }, [accountBlockedMessage, isAr]);

  const handleToggleLang = () => {
    setLang((current) => current === 'ar' ? 'en' : 'ar');
  };

  const goHome = () => {
    window.history.pushState(null, '', '/');
  };

  const resetFormState = () => {
    setAuthStep('form');
    setError('');
    setOtpCode('');
  };

  const handleGoogleSignIn = async () => {
    setLoading(true);
    setError('');
    try {
      // Shared with AuthModal: handles native (Capacitor) and web OAuth in one place.
      const signedIn = await signInWithGoogle();
      // Web OAuth redirects away; a false result means the native picker was cancelled.
      if (!signedIn) {
        setError(isAr ? 'تم إلغاء اختيار حساب Google. حاول مرة أخرى.' : 'Google account selection was cancelled. Try again.');
        setLoading(false);
      }
    } catch (err: any) {
      setError(err.message || (isAr ? 'فشلت عملية تسجيل الدخول بجوجل.' : 'Google sign-in failed.'));
      setLoading(false);
    }
  };

  const handleAuth = async (event: React.FormEvent) => {
    event.preventDefault();
    setLoading(true);
    setError('');

    const cleanEmail = email.trim().toLowerCase();

    try {
      if (isRegister) {
        const validationError = validateSignUpFields(username, password, lang);
        if (validationError) {
          setError(validationError);
          setLoading(false);
          return;
        }

        await signUp(cleanEmail, password, username.trim());
        setAuthStep('email');
      } else {
        const result = await signIn(cleanEmail, password);
        if (result.status === 'SUCCESS') {
          window.history.pushState(null, '', '/');
        }
      }
    } catch (err: any) {
      if (err?.code === 'EMAIL_NOT_CONFIRMED') {
        setAuthStep('email');
      } else {
        setError(err.message || (isAr ? 'حدث خطأ أثناء تسجيل الدخول.' : 'Something went wrong while signing in.'));
      }
    } finally {
      setLoading(false);
    }
  };

  const handleVerify2FA = async (event: React.FormEvent) => {
    event.preventDefault();
    if (otpCode.length !== 6) {
      setError(isAr ? 'رمز التحقق يجب أن يتكون من 6 أرقام.' : 'The verification code must contain 6 digits.');
      return;
    }

    setLoading(true);
    setError('');
    try {
      await verifyMfaCode(otpCode);
      window.history.pushState(null, '', '/');
    } catch (err: any) {
      setError(err.message || (isAr ? 'رمز التحقق غير صحيح أو منتهي الصلاحية.' : 'Invalid or expired verification code.'));
    } finally {
      setLoading(false);
    }
  };

  const switchMode = () => {
    setIsRegister((current) => !current);
    resetFormState();
  };

  return (
    <main
      className="soft-auth relative min-h-screen overflow-hidden bg-[#FDFBF7] px-4 py-5 text-slate-900 dark:bg-[#0E1512] dark:text-slate-100 sm:px-6 lg:px-10"
      dir={isAr ? 'rtl' : 'ltr'}
    >
      <div
        className="pointer-events-none absolute inset-0 opacity-70"
        style={{
          backgroundImage: 'linear-gradient(rgba(148,163,184,0.055) 1px, transparent 1px), linear-gradient(90deg, rgba(148,163,184,0.055) 1px, transparent 1px)',
          backgroundSize: '42px 42px',
          maskImage: 'linear-gradient(to bottom, black, transparent 90%)',
        }}
      />
      <div className="pointer-events-none absolute -right-40 top-20 h-[28rem] w-[28rem] rounded-full bg-primary/20 blur-[130px]" />
      <div className="pointer-events-none absolute -bottom-52 -left-40 h-[30rem] w-[30rem] rounded-full bg-cyan-500/10 blur-[140px]" />

      <header className="relative z-10 mx-auto flex w-full max-w-6xl items-center justify-between">
        <button
          type="button"
          onClick={goHome}
          className="group inline-flex min-h-11 items-center gap-2 rounded-full border border-slate-200 bg-white/80 px-3.5 text-xs font-bold text-slate-700 shadow-[0_10px_24px_-14px_rgba(18,59,47,0.35)] hover:bg-white hover:text-slate-950 dark:border-white/10 dark:bg-white/[0.06] dark:text-white/90 dark:shadow-none dark:hover:border-white/20 dark:hover:bg-white/10 dark:hover:text-white focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/80 cursor-pointer"
          aria-label={isAr ? 'العودة إلى الصفحة الرئيسية' : 'Return to the home page'}
        >
          <ChevronLeft className="h-4 w-4 transition-transform duration-200 group-hover:-translate-x-0.5 rtl:rotate-180" aria-hidden="true" />
          <span>{isAr ? 'الصفحة الرئيسية' : 'Home'}</span>
        </button>

        <div className="flex items-center gap-2.5" dir="ltr">
          <MainLogo size="sm" showText />
          <button
            type="button"
            onClick={() => setDarkMode(!darkMode)}
            className="soft-auth__google flex h-11 w-11 items-center justify-center rounded-full border border-slate-200 bg-white text-slate-600 hover:text-slate-950 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/60 dark:border-slate-700 dark:bg-slate-900 dark:text-amber-200 dark:hover:text-amber-100"
            aria-label={darkMode ? (isAr ? 'التبديل إلى الوضع الفاتح' : 'Switch to light mode') : (isAr ? 'التبديل إلى الوضع الداكن' : 'Switch to dark mode')}
            aria-pressed={darkMode}
          >
            <span key={darkMode ? 'sun' : 'moon'} className="soft-auth__theme-icon flex">
              {darkMode ? <Sun className="h-5 w-5" aria-hidden="true" /> : <Moon className="h-5 w-5" aria-hidden="true" />}
            </span>
          </button>
          <button
            type="button"
            onClick={handleToggleLang}
            className="min-h-11 rounded-full border border-slate-200 bg-white/80 px-3.5 text-xs font-bold text-slate-700 shadow-[0_10px_24px_-14px_rgba(18,59,47,0.35)] hover:bg-white hover:text-slate-950 dark:border-white/10 dark:bg-white/[0.06] dark:text-white/90 dark:shadow-none dark:hover:border-white/20 dark:hover:bg-white/10 dark:hover:text-white focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/80 cursor-pointer"
            aria-label={isAr ? 'تغيير لغة الواجهة إلى الإنجليزية' : 'Switch interface language to Arabic'}
          >
            {isAr ? 'English' : 'العربية'}
          </button>
        </div>
      </header>

      <div className="relative z-10 mx-auto grid w-full max-w-6xl items-center gap-10 py-6 sm:py-10 lg:min-h-[calc(100vh-5.5rem)] lg:grid-cols-[minmax(0,0.92fr)_minmax(0,1.08fr)] lg:gap-16 lg:py-16">
        <section className="order-2 hidden flex-col justify-center lg:order-1 lg:flex">
          <div className="mb-7 inline-flex w-fit items-center gap-2 rounded-full border border-primary/20 bg-white/80 px-3.5 py-2 text-xs font-black tracking-wide text-primary shadow-[0_10px_24px_-14px_rgba(0,116,114,0.5)] dark:bg-primary/10 dark:text-primary-light dark:shadow-none">
            <span className="h-1.5 w-1.5 rounded-full bg-cyan-300 shadow-[0_0_0_4px_rgba(103,232,249,0.12)]" aria-hidden="true" />
            {isAr ? 'منصة تعلم ذكية بالعربية' : 'A smarter learning space'}
          </div>

          <h1 className="max-w-xl text-4xl font-black leading-[1.18] tracking-tight text-slate-900 dark:text-white sm:text-5xl lg:text-[4.35rem]">
            {isAr ? (
              <>رحلتك تبدأ من <span className="bg-gradient-to-l from-[#2AC3BB] via-[#007472] to-[#EE8361] dark:via-[#FCF6EE] bg-clip-text text-transparent">سؤال.</span></>
            ) : (
              <>Your journey starts with a <span className="bg-gradient-to-r from-[#2AC3BB] via-[#007472] to-[#EE8361] dark:via-[#FCF6EE] bg-clip-text text-transparent">question.</span></>
            )}
          </h1>
          <p className="mt-6 max-w-lg text-sm leading-8 text-slate-600 dark:text-slate-200 sm:text-base">
            {isAr
              ? 'احفظ اختباراتك، تابع تقدمك، وخلي الذكاء الاصطناعي يساعدك تذاكر بطريقة أذكى وأوضح.'
              : 'Save your quizzes, track your progress, and let AI make the way you learn clearer and more personal.'}
          </p>

          <div className="mt-9 grid max-w-lg gap-3 sm:grid-cols-3">
            {[
              { icon: Star, ar: 'توليد ذكي', en: 'AI generation' },
              { icon: ShieldCheck, ar: 'بيانات محفوظة', en: 'Safe progress' },
              { icon: Check, ar: 'تقدم واضح', en: 'Clear progress' },
            ].map(({ icon: Icon, ar, en }) => (
              <div key={en} className="rounded-2xl border border-white/80 bg-white/85 p-3.5 shadow-[0_16px_32px_-18px_rgba(18,59,47,0.35),inset_0_1px_0_rgba(255,255,255,0.9)] backdrop-blur-sm dark:border-white/10 dark:bg-white/[0.055] dark:shadow-none">
                <Icon className="h-4 w-4 text-primary dark:text-cyan-200" aria-hidden="true" />
                <p className="mt-2 text-xs font-bold text-slate-800 dark:text-white/90">{isAr ? ar : en}</p>
              </div>
            ))}
          </div>

          <div className="soft-auth__panel relative mt-10 hidden max-w-lg overflow-hidden rounded-[2rem] border border-white/80 bg-white/85 p-5 backdrop-blur-sm dark:border-white/10 dark:bg-white/[0.05] sm:block">
            <div className="absolute -left-12 -top-16 h-40 w-40 rounded-full border border-cyan-200/20" />
            <div className="absolute -left-5 -top-9 h-28 w-28 rounded-full border border-primary/20" />
            <div className="flex items-center justify-between gap-4">
              <div>
                <p className="text-xs font-black text-primary dark:text-cyan-200/90">Cosmo signal</p>
                <p className="mt-2 text-sm font-black text-slate-900 dark:text-white">{isAr ? 'مساحتك الخاصة للتعلّم' : 'Your personal learning orbit'}</p>
              </div>
              <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-2xl bg-gradient-to-br from-primary to-cyan-400 shadow-lg shadow-[#007472]/30">
                <Star className="h-5 w-5 text-white" aria-hidden="true" />
              </div>
            </div>
            <div className="mt-5 flex items-center gap-2">
              {[0.35, 0.55, 0.82, 0.66, 0.94, 0.72, 0.88].map((height, index) => (
                <span key={index} className="h-1.5 flex-1 rounded-full bg-slate-200 dark:bg-white/10">
                  <span className="block h-full rounded-full bg-gradient-to-r from-cyan-300 to-primary" style={{ width: `${height * 100}%` }} />
                </span>
              ))}
            </div>
          </div>
        </section>

        <section className="order-1 w-full min-w-0 lg:order-2">
          <div className="soft-auth__panel mx-auto w-full max-w-[29rem] rounded-[1.5rem] sm:rounded-[2rem] border border-white/80 bg-white/95 p-5 dark:border-slate-800 dark:bg-slate-900/95 sm:p-8 backdrop-blur-xl">
            {authStep === 'email' ? (
              <EmailVerificationStep
                email={email.trim().toLowerCase()}
                lang={lang}
                onVerified={() => { window.history.pushState(null, '', '/'); }}
                onBack={() => {
                  setAuthStep('form');
                  setError('');
                }}
              />
            ) : !mfaRequired ? (
              <div dir={isAr ? 'rtl' : 'ltr'}>
                <div className="mb-7 flex items-start justify-between gap-4">
                  <div>
                    <div className="mb-3 inline-flex h-10 w-10 items-center justify-center rounded-2xl bg-[#EE8361]/15 text-[#EE8361]">
                      <LogIn className="h-5 w-5" aria-hidden="true" />
                    </div>
                    <h2 className="text-2xl font-black tracking-tight text-slate-900 dark:text-white sm:text-3xl">
                      {isRegister ? (isAr ? 'أنشئ حسابك' : 'Create your account') : (isAr ? 'أهلاً بعودتك' : 'Welcome back')}
                    </h2>
                    <p className="mt-2 text-xs leading-6 text-slate-600 dark:text-slate-300 sm:text-sm">
                      {isRegister
                        ? (isAr ? 'ابدأ مساحة تعلمك في أقل من دقيقة.' : 'Start your learning space in less than a minute.')
                        : (isAr ? 'سجّل الدخول لمتابعة اختباراتك وتقدمك.' : 'Sign in to continue your quizzes and progress.')}
                    </p>
                  </div>
                  <div className="rounded-full bg-slate-100 dark:bg-slate-800 px-2.5 py-1 text-xs font-black text-slate-600 dark:text-slate-300">
                    {isRegister ? '01 / 02' : '01'}
                  </div>
                </div>

                <div className="soft-auth__segmented relative mb-6 grid grid-cols-2 rounded-full bg-slate-100 p-1 dark:bg-slate-800" role="tablist" aria-label={isAr ? 'تسجيل الدخول أو إنشاء حساب' : 'Sign in or create account'}>
                  <span
                    aria-hidden="true"
                    className="soft-auth__thumb absolute inset-y-1 start-1 w-[calc(50%-0.25rem)] rounded-full bg-white dark:bg-slate-700"
                    style={{ transform: isRegister ? (isAr ? 'translateX(-100%)' : 'translateX(100%)') : 'translateX(0)' }}
                  />
                  {([false, true] as const).map((register) => (
                    <button
                      key={String(register)}
                      type="button"
                      role="tab"
                      aria-selected={isRegister === register}
                      disabled={loading}
                      onClick={() => { if (isRegister !== register) switchMode(); }}
                      className={`relative z-10 min-h-11 rounded-full px-4 text-sm font-black focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 disabled:cursor-not-allowed ${isRegister === register ? 'text-slate-900 dark:text-white' : 'text-slate-500 hover:text-slate-800 dark:text-slate-400 dark:hover:text-slate-100'}`}
                    >
                      {register ? (isAr ? 'حساب جديد' : 'New account') : (isAr ? 'تسجيل الدخول' : 'Sign in')}
                    </button>
                  ))}
                </div>
                <form key={String(isRegister)} onSubmit={handleAuth} className="soft-auth__form space-y-4" noValidate>
                  {isRegister && (
                    <div className="space-y-2">
                      <label htmlFor="login-username" className="block px-1 text-xs font-black text-slate-800 dark:text-slate-200">
                        {isAr ? 'اسم المستخدم' : 'Username'}
                      </label>
                      <div className="relative">
                        <User className="pointer-events-none absolute inset-y-0 right-3.5 my-auto h-4.5 w-4.5 text-slate-400" aria-hidden="true" />
                        <input
                          id="login-username"
                          type="text"
                          value={username}
                          onChange={(event) => setUsername(event.target.value)}
                          required
                          autoComplete="name"
                          placeholder={isAr ? 'مثال: أحمد' : 'e.g. Alex'}
                          className="soft-auth__field min-h-12 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 pl-4 pr-11 text-sm font-medium text-slate-900 outline-none placeholder:text-slate-400 focus:border-primary focus:bg-white focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/90 dark:text-white dark:placeholder:text-slate-400 dark:focus:bg-slate-800 dark:focus:border-primary dark:focus:ring-primary/20"
                        />
                      </div>
                    </div>
                  )}

                  <div className="space-y-2">
                    <label htmlFor="login-email" className="block px-1 text-xs font-black text-slate-800 dark:text-slate-200">
                      {isAr ? 'البريد الإلكتروني' : 'Email address'}
                    </label>
                    <div className="relative">
                      <Mail className="pointer-events-none absolute inset-y-0 right-3.5 my-auto h-4.5 w-4.5 text-slate-400" aria-hidden="true" />
                      <input
                        id="login-email"
                        type="email"
                        value={email}
                        onChange={(event) => setEmail(event.target.value)}
                        required
                        autoComplete="email"
                        placeholder="name@example.com"
                        aria-invalid={Boolean(error)}
                        aria-describedby={error ? 'login-auth-error' : undefined}
                        className="soft-auth__field min-h-12 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 pl-4 pr-11 text-sm font-medium text-slate-900 outline-none placeholder:text-slate-400 focus:border-primary focus:bg-white focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/90 dark:text-white dark:placeholder:text-slate-400 dark:focus:bg-slate-800 dark:focus:border-primary dark:focus:ring-primary/20"
                        dir="ltr"
                      />
                    </div>
                  </div>

                  <div className="space-y-2">
                    <label htmlFor="login-password" className="block px-1 text-xs font-black text-slate-800 dark:text-slate-200">
                      {isAr ? 'كلمة المرور' : 'Password'}
                    </label>
                    <div className="relative">
                      <Lock className="pointer-events-none absolute inset-y-0 right-3.5 my-auto h-4.5 w-4.5 text-slate-400" aria-hidden="true" />
                      <input
                        id="login-password"
                        type={showPassword ? 'text' : 'password'}
                        value={password}
                        onChange={(event) => setPassword(event.target.value)}
                        required
                        minLength={isRegister ? 10 : 1}
                        autoComplete={isRegister ? 'new-password' : 'current-password'}
                        aria-describedby={isRegister ? 'login-password-help' : error ? 'login-auth-error' : undefined}
                        placeholder="••••••••"
                        style={{ paddingLeft: '3rem' }}
                        className="soft-auth__field min-h-12 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 pl-4 pr-11 text-sm font-medium text-slate-900 outline-none placeholder:text-slate-400 focus:border-primary focus:bg-white focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/90 dark:text-white dark:placeholder:text-slate-400 dark:focus:bg-slate-800 dark:focus:border-primary dark:focus:ring-primary/20"
                        dir="ltr"
                      />
                      <button
                        type="button"
                        onClick={() => setShowPassword((current) => !current)}
                        className="absolute inset-y-0 end-1.5 my-auto flex h-10 w-10 items-center justify-center rounded-full text-slate-400 hover:bg-slate-100 hover:text-slate-700 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40 dark:hover:bg-slate-700 dark:hover:text-slate-100"
                        aria-label={showPassword ? (isAr ? 'إخفاء كلمة المرور' : 'Hide password') : (isAr ? 'إظهار كلمة المرور' : 'Show password')}
                        aria-pressed={showPassword}
                      >
                        <span key={showPassword ? 'off' : 'on'} className="soft-auth__theme-icon flex">
                          {showPassword ? <EyeOff className="h-4.5 w-4.5" aria-hidden="true" /> : <Eye className="h-4.5 w-4.5" aria-hidden="true" />}
                        </span>
                      </button>
                    </div>
                    {isRegister && (
                      <p id="login-password-help" className="px-1 text-xs leading-5 text-slate-600 dark:text-slate-300">
                        {passwordRequirementMessage(lang)}
                      </p>
                    )}
                  </div>

                  {error && (
                    <div id="login-auth-error" role="alert" aria-live="assertive" className="soft-auth__error flex items-start gap-2.5 rounded-2xl border border-rose-200 bg-rose-50 p-3 text-xs font-bold leading-5 text-rose-700 dark:border-rose-500/30 dark:bg-rose-500/10 dark:text-rose-200">
                      <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
                      <span>{error}</span>
                    </div>
                  )}

                  <button
                    type="submit"
                    disabled={loading}
                    className="soft-auth__btn flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-[#EE8361] hover:brightness-110 px-5 py-3 text-sm font-black text-[#14100c] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-[#EE8361]/30 cursor-pointer"
                  >
                    {loading ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : <LogIn className="h-4 w-4" aria-hidden="true" />}
                    <span>{isRegister ? (isAr ? 'إنشاء الحساب' : 'Create account') : (isAr ? 'تسجيل الدخول' : 'Sign in')}</span>
                  </button>
                </form>

                <div className="my-5 flex items-center gap-3">
                  <span className="h-px flex-1 bg-slate-200 dark:bg-slate-700" />
 <span className="text-xs font-black uppercase text-slate-500 dark:text-slate-400">{isAr ? 'أو' : 'or'}</span>
                  <span className="h-px flex-1 bg-slate-200 dark:bg-slate-700" />
                </div>

                <button
                  type="button"
                  onClick={handleGoogleSignIn}
                  disabled={loading}
                  className="soft-auth__google flex min-h-12 w-full items-center justify-center gap-3 rounded-2xl border border-slate-300 bg-white px-5 py-3 text-sm font-black text-slate-800 hover:border-slate-400 hover:bg-slate-50 active:scale-[0.985] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/80 dark:text-white dark:hover:bg-slate-800 cursor-pointer"
                >
                  <svg className="h-5 w-5" viewBox="0 0 24 24" aria-hidden="true">
                    <path d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z" fill="#4285F4" />
                    <path d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" fill="#34A853" />
                    <path d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" fill="#FBBC05" />
                    <path d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" fill="#EA4335" />
                  </svg>
                  <span>{isAr ? 'المتابعة بحساب Google' : 'Continue with Google'}</span>
                </button>

                <div className="mt-6 border-t border-slate-100 dark:border-slate-800 pt-5 text-center">
                  <button
                    type="button"
                    onClick={switchMode}
                    className="min-h-11 px-3 text-xs font-black text-primary transition-colors duration-200 hover:opacity-85 hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/30 cursor-pointer dark:text-primary-light"
                  >
                    {isRegister
                      ? (isAr ? 'لديك حساب بالفعل؟ سجّل دخولك' : 'Already have an account? Sign in')
                      : (isAr ? 'مستخدم جديد؟ أنشئ حسابك الآن' : 'New here? Create an account')}
                  </button>
                </div>
              </div>
            ) : (
              <div className="text-center" dir={isAr ? 'rtl' : 'ltr'}>
                <div className="mx-auto mb-5 flex h-14 w-14 items-center justify-center rounded-2xl bg-primary/10 text-primary">
                  <ShieldCheck className="h-7 w-7" aria-hidden="true" />
                </div>
                <h2 className="text-2xl font-black tracking-tight text-slate-900 dark:text-white">
                  {isAr ? 'تأكيد إضافي للحساب' : 'Extra account verification'}
                </h2>
                <p className="mx-auto mt-3 max-w-sm text-sm leading-7 text-slate-600 dark:text-slate-300">
                  {isAr
                    ? 'حسابك محمي بالمصادقة الثنائية. أدخل الرمز المكوّن من 6 أرقام من تطبيق التحقق للمتابعة.'
                    : 'Your account is protected with two-factor authentication. Enter the 6-digit code from your authenticator app.'}
                </p>

                {securityChallenge?.needsVerification ? (
                  <div className="mt-7"><SecurityChallengePanel lang={lang} /></div>
                ) : null}
                {!securityChallenge?.needsVerification ? (
                <form onSubmit={handleVerify2FA} className="mt-7 space-y-4" noValidate>
                  <label htmlFor="login-mfa-code" className="sr-only">{isAr ? 'رمز المصادقة الثنائية' : 'Two-factor authentication code'}</label>
                  <input
                    id="login-mfa-code"
                    type="text"
                    inputMode="numeric"
                    autoComplete="one-time-code"
                    maxLength={6}
                    autoFocus
                    value={otpCode}
                    onChange={(event) => setOtpCode(event.target.value.replace(/\D/g, ''))}
                    placeholder="000000"
                    aria-invalid={Boolean(error)}
                    aria-describedby={error ? 'login-auth-error' : undefined}
                    className="min-h-14 w-full rounded-2xl border border-slate-300 bg-slate-50 px-4 text-center font-mono text-2xl font-black tracking-[0.4em] text-slate-900 outline-none transition duration-200 placeholder:text-slate-400 focus:border-primary focus:bg-white focus:ring-4 focus:ring-primary/15 dark:border-slate-700 dark:bg-slate-800/90 dark:text-white dark:placeholder:text-slate-400 dark:focus:bg-slate-800 dark:focus:border-primary dark:focus:ring-primary/20"
                    dir="ltr"
                  />

                  {error && (
                    <div id="login-auth-error" role="alert" aria-live="assertive" className="soft-auth__error flex items-start justify-center gap-2.5 rounded-2xl border border-rose-200 bg-rose-50 p-3 text-xs font-bold leading-5 text-rose-700 dark:border-rose-500/30 dark:bg-rose-500/10 dark:text-rose-200">
                      <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
                      <span>{error}</span>
                    </div>
                  )}

                  <button
                    type="submit"
                    disabled={loading || otpCode.length !== 6}
                    className="flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-gradient-to-r from-primary to-primary-hover px-5 py-3 text-sm font-black text-white shadow-lg shadow-primary/25 transition-all duration-200 hover:opacity-95 active:scale-[0.985] disabled:cursor-not-allowed disabled:opacity-55 focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-primary/30 cursor-pointer"
                  >
                    {loading ? <RefreshCw className="h-4 w-4 motion-safe:animate-spin" aria-hidden="true" /> : <ShieldCheck className="h-4 w-4" aria-hidden="true" />}
                    <span>{isAr ? 'تأكيد الرمز والمتابعة' : 'Verify and continue'}</span>
                  </button>
                </form>
                ) : null}

                <button
                  type="button"
                  onClick={goHome}
                  className="mt-5 inline-flex min-h-11 items-center gap-1.5 px-3 text-xs font-bold text-slate-600 transition-colors duration-200 hover:text-slate-900 dark:text-slate-300 dark:hover:text-white focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/30 cursor-pointer"
                >
                  <ArrowRight className="h-3.5 w-3.5 rtl:rotate-180" aria-hidden="true" />
                  <span>{isAr ? 'العودة للصفحة الرئيسية' : 'Return home'}</span>
                </button>
              </div>
            )}
          </div>
        </section>
      </div>
    </main>
  );
}
