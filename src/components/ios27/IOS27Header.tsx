import React, { useEffect, useState } from 'react';
import { Bell, Gamepad2, Globe2, LogIn, Menu, Moon, Sun, UserRound, X } from 'lucide-react';
import { MainLogo } from '../MainLogo';
import { supabase } from '../../lib/supabaseClient';
import { runWhenIdle } from '../../lib/runWhenIdle';

export interface IOS27HeaderProps {
  currentTab: string;
  setTab: (tab: string) => void;
  toggleSidebar: () => void;
  isSidebarOpen?: boolean;
  darkMode: boolean;
  setDarkMode: (dark: boolean) => void;
  userName: string;
  userId: string;
  photoURL?: string;
  onLogin: () => void;
  onLogout: () => void;
  lang: 'ar' | 'en';
  setLang: (lang: 'ar' | 'en') => void;
  isPremium?: boolean;
  isAdmin?: boolean;
}

export default function IOS27Header({
  currentTab,
  setTab,
  toggleSidebar,
  isSidebarOpen = false,
  darkMode,
  setDarkMode,
  userName,
  userId,
  onLogin,
  setLang,
  lang,
}: IOS27HeaderProps) {
  const isAr = lang === 'ar';
  const isAuthenticated = Boolean(userId && !userId.startsWith('user-guest'));
  const accountName = userName || (isAr ? 'حسابي' : 'My account');
  const [unreadCount, setUnreadCount] = useState(0);

  useEffect(() => {
    if (!isAuthenticated || !userId) {
      setUnreadCount(0);
      return;
    }
    let isMounted = true;
    const fetchCount = async () => {
      try {
        const { data, error } = await supabase.rpc('get_unread_notifications_count', { p_user_id: userId });
        if (!error && typeof data === 'number' && isMounted) setUnreadCount(data);
      } catch (error) {
        console.debug('Error fetching unread count:', error);
      }
    };
    // Same rule as the message badge: the count can arrive after the page is up.
    runWhenIdle(() => void fetchCount());
    const channel = supabase.channel(`header-notif-count-${userId}`).on('postgres_changes', { event: '*', schema: 'public', table: 'notifications' }, () => void fetchCount()).subscribe();
    const handleUpdate = () => void fetchCount();
    window.addEventListener('quizspace-notifications-updated', handleUpdate);
    return () => {
      isMounted = false;
      void supabase.removeChannel(channel);
      window.removeEventListener('quizspace-notifications-updated', handleUpdate);
    };
  }, [userId, isAuthenticated]);

  // The bar is fixed, so the page has to clear it by the bar's real height. That height was written
  // into the shell as a guess (4.75rem/5rem/6rem), and on a narrow phone the bar wraps to two lines
  // and grows past the guess: the page then starts underneath the header, which is how the push
  // banner ended up drawn over by the logo with its buttons behind the bar. The measured height is
  // published as a custom property and the shell pads by it.
  const headerRef = React.useRef<HTMLElement | null>(null);
  React.useLayoutEffect(() => {
    const node = headerRef.current;
    if (!node || typeof document === 'undefined') return undefined;
    const publish = () => {
      const height = Math.round(node.getBoundingClientRect().height);
      if (height > 0) document.documentElement.style.setProperty('--qs-header-height', `${height}px`);
    };
    publish();
    if (typeof ResizeObserver === 'undefined') return () => document.documentElement.style.removeProperty('--qs-header-height');
    const observer = new ResizeObserver(publish);
    observer.observe(node);
    return () => {
      observer.disconnect();
      document.documentElement.style.removeProperty('--qs-header-height');
    };
  }, []);

  const label = (ar: string, en: string) => (isAr ? ar : en);
  // Header discipline (Cloudflare/Apple): four top-level destinations and one
  // filled primary action. Everything else lives in the sidebar/footer.
  const primaryNav: Array<[string, string, string]> = [
    ['explore', 'الاختبارات', 'Quizzes'],
    ['categories', 'التصنيفات', 'Categories'],
    ['billing', 'الأسعار', 'Pricing'],
  ];
  // Second level: contextual strip on discovery screens, global bar stays put.
  const discoveryNav: Array<[string, string, string]> = [
    ['explore', 'كل الاختبارات', 'All quizzes'],
    ['categories', 'التصنيفات', 'Categories'],
    ['leaderboard', 'المتصدرون', 'Leaderboard'],
    ['community', 'المجتمع', 'Community'],
    ['classrooms', 'الفصول', 'Classrooms'],
  ];
  const showDiscoveryNav = discoveryNav.some(([tab]) => tab === currentTab);
  return (
    <header ref={headerRef} className="quizspace-app-header fixed inset-x-0 top-0 z-40 select-none" dir={isAr ? 'rtl' : 'ltr'}>
      <div className="quizspace-header-shell mx-auto w-full max-w-[1440px] px-3 sm:px-5 lg:px-8">
        <div className="quizspace-header-bar flex min-h-14 items-center gap-2 rounded-2xl border px-2.5 py-2 sm:min-h-16 sm:px-3 lg:px-4">
          <button type="button" onClick={toggleSidebar} aria-expanded={isSidebarOpen} aria-controls="quizspace-primary-sidebar" aria-label={label(isSidebarOpen ? 'إغلاق القائمة' : 'فتح القائمة', isSidebarOpen ? 'Close navigation' : 'Open navigation')} className="quizspace-header-icon shrink-0">
            {isSidebarOpen ? <X aria-hidden="true" /> : <Menu aria-hidden="true" />}
          </button>
          <button type="button" onClick={() => setTab('landing')} aria-label={label('العودة للرئيسية', 'Go to home')} className="quizspace-header-logo min-w-0 justify-start">
            <MainLogo size="sm" showText />
          </button>
          <nav aria-label={label('التنقل الرئيسي', 'Primary')} className="mx-auto hidden items-center gap-1 lg:flex">
            {primaryNav.map(([tab, ar, en]) => (
              <button key={tab} type="button" onClick={() => setTab(tab)} aria-current={currentTab === tab ? 'page' : undefined} className={`min-h-11 rounded-full px-4 text-sm font-bold transition-colors ${currentTab === tab ? 'bg-black/5 text-slate-900 dark:bg-white/10 dark:text-white' : 'text-slate-600 hover:text-slate-900 dark:text-slate-300 dark:hover:text-white'}`}>
                {label(ar, en)}
              </button>
            ))}
          </nav>
          <button type="button" onClick={() => setTab('create')} className="ms-auto inline-flex min-h-11 shrink-0 items-center rounded-full bg-[#EE8361] px-3 text-xs font-black text-[#14100c] shadow-md shadow-[#EE8361]/25 transition hover:brightness-110 active:scale-95 sm:px-4 sm:text-sm lg:ms-0">
            {label('أنشئ اختبارًا', 'Create a quiz')}
          </button>
          <div className="flex shrink-0 items-center gap-1 sm:gap-1.5">
            {isAuthenticated && <button type="button" onClick={() => setTab('rewards')} aria-label={label('فتح الألعاب والمكافآت', 'Open games and rewards')} title={label('الألعاب', 'Games')} className="quizspace-header-icon quizspace-header-games"><Gamepad2 aria-hidden="true" /><span className="quizspace-header-games-dot" aria-hidden="true" /></button>}
            {isAuthenticated && <button type="button" onClick={() => setTab('notifications')} aria-label={label('فتح الإشعارات', 'Open notifications')} className="quizspace-header-icon relative"><Bell aria-hidden="true" />{unreadCount > 0 && <span className="quizspace-header-badge">{unreadCount > 99 ? '99+' : unreadCount}</span>}</button>}
            <button type="button" onClick={() => setDarkMode(!darkMode)} aria-label={label(darkMode ? 'الوضع الفاتح' : 'الوضع الداكن', darkMode ? 'Light mode' : 'Dark mode')} className="quizspace-header-icon">{darkMode ? <Sun aria-hidden="true" /> : <Moon aria-hidden="true" />}</button>
            <button type="button" onClick={() => setLang(isAr ? 'en' : 'ar')} aria-label={label('التبديل للإنجليزية', 'Switch to Arabic')} className="quizspace-header-language"><Globe2 aria-hidden="true" /><span>{isAr ? 'EN' : 'ع'}</span></button>
            {isAuthenticated ? <button type="button" onClick={() => setTab('profile')} aria-label={label(`فتح ${accountName}`, `Open ${accountName}`)} className="quizspace-header-account"><UserRound aria-hidden="true" /><span className="hidden max-w-28 truncate md:inline">{accountName}</span></button> : <button type="button" onClick={onLogin} aria-label={label('التسجيل / الدخول', 'Register / Sign in')} className="quizspace-header-login"><LogIn aria-hidden="true" className="rtl:-scale-x-100" /><span className="whitespace-nowrap">{label('دخول', 'Sign in')}</span></button>}
          </div>
        </div>
        {showDiscoveryNav && (
          <nav aria-label={label('اكتشف', 'Discover')} className="mt-2 flex gap-1 overflow-x-auto rounded-2xl border border-black/5 bg-white/70 px-2 py-1 backdrop-blur-xl dark:border-white/10 dark:bg-slate-950/70">
            {discoveryNav.map(([tab, ar, en]) => (
              <button key={tab} type="button" onClick={() => setTab(tab)} aria-current={currentTab === tab ? 'page' : undefined} className={`min-h-11 shrink-0 rounded-full px-4 text-xs font-black transition-colors sm:text-sm ${currentTab === tab ? 'bg-[#007472] text-white' : 'text-slate-600 hover:bg-black/5 dark:text-slate-300 dark:hover:bg-white/10'}`}>
                {label(ar, en)}
              </button>
            ))}
          </nav>
        )}
      </div>
    </header>
  );
}
