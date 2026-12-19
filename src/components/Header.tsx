/**
 * @license
 * SPDX-License-Identifier: Apache-2.5
 */

import React from 'react';
import { LogIn, LogOut } from 'lucide-react';
import { translations } from '../lib/i18n';
import { MainLogo } from './MainLogo';
import { AnimatedGlobeIcon } from './AnimatedGlobeIcon';
import { AnimatedMenuIcon } from './AnimatedMenuIcon';
import { AnimatedThemeIcon } from './AnimatedThemeIcon';
import { SugaryIcon } from './SugaryIcon';
import { UserBadge } from './UserBadge';
import { NotificationDropdown } from './NotificationDropdown';
import { QuizSpacePointsToken, QuizSpaceCoinsToken } from './brand/QuizSpaceTokens';
import { getRewardsSummary } from '../lib/db';

interface HeaderProps {
  currentTab: string;
  setTab: (tab: string) => void;
  toggleSidebar: () => void;
  darkMode: boolean;
  setDarkMode: (dark: boolean) => void;
  colorTheme: string;
  setColorTheme: (theme: string) => void;
  userName: string;
  setUserName: (name: string) => void;
  userId: string;
  photoURL?: string;
  onLogin: () => void;
  onLogout: () => void;
  lang: 'ar' | 'en';
  setLang: (lang: 'ar' | 'en') => void;
  isPremium?: boolean;
  isSidebarOpen?: boolean;
  isQuizLocked?: boolean;
  menuButtonRef?: React.RefObject<HTMLButtonElement | null>;
}

export default function Header({
  currentTab,
  setTab,
  toggleSidebar,
  darkMode,
  setDarkMode,
  colorTheme,
  setColorTheme,
  userName,
  setUserName,
  userId,
  photoURL,
  onLogin,
  onLogout,
  lang,
  setLang,
  isPremium,
  isSidebarOpen = false,
  isQuizLocked = false,
  menuButtonRef,
}: HeaderProps) {
  const [isEditingName, setIsEditingName] = React.useState(false);
  const [tempName, setTempName] = React.useState(userName);
  const [isThemeOpen, setIsThemeOpen] = React.useState(false);
  const [rewardPoints, setRewardPoints] = React.useState(0);
  const [rewardCoins, setRewardCoins] = React.useState(0);

  const refreshRewards = React.useCallback(async () => {
    if (!userId || userId.startsWith('user-')) {
      setRewardPoints(0);
      setRewardCoins(0);
      return;
    }
    const summary = await getRewardsSummary(userId);
    setRewardPoints(summary?.points || 0);
    setRewardCoins(summary?.coins || 0);
  }, [userId]);

  React.useEffect(() => {
    refreshRewards();
    const handleRewardsUpdated = () => refreshRewards();
    window.addEventListener('quizspace-rewards-updated', handleRewardsUpdated);
    return () => window.removeEventListener('quizspace-rewards-updated', handleRewardsUpdated);
  }, [refreshRewards]);

  const t = translations[lang];

  const formatLargeNumber = (num: number) => {
    if (num >= 1000000) {
      return (num / 1000000).toFixed(2).replace(/\.00$/, '') + 'M';
    }
    if (num >= 10000) {
      return (num / 1000).toFixed(1).replace(/\.0$/, '') + 'K';
    }
    return num.toLocaleString('en-US');
  };

  const themes = [
    { id: 'petrol', name: lang === 'ar' ? 'البترولي الملكي' : 'Royal Petrol', emoji: '', color: 'from-[#007472] to-[#EE8361]' },
    { id: 'indigo', name: t.themeIndigo, emoji: '', color: 'from-[#007472] to-[#2AC3BB]' },
    { id: 'emerald', name: t.themeEmerald, emoji: '', color: 'from-teal-500 to-emerald-600' },
    { id: 'sunset', name: t.themeSunset, emoji: '', color: 'from-rose-500 to-[#EE8361]' },
    { id: 'sky', name: t.themeSky, emoji: '', color: 'from-sky-500 to-[#2AC3BB]' },
    { id: 'honey', name: t.themeHoney, emoji: '', color: 'from-amber-500 to-yellow-500' }
  ];

  const saveName = () => {
    if (tempName.trim()) {
      setUserName(tempName.trim());
      localStorage.setItem('quiz_userName', tempName.trim());
    }
    setIsEditingName(false);
  };

  const isGuest = !userId || userId.startsWith('user-');
  const isGuestLanding = isGuest && currentTab === 'landing';

  return (
    <header className="liquid-header fixed inset-x-0 top-0 z-50 w-full transition-all duration-300 pointer-events-none">
      <div className="w-full">
        <div
          className={`liquid-header__bar pointer-events-auto flex min-w-0 items-center justify-between h-14 sm:h-16 w-full flex-row gap-2 px-3 sm:px-6 lg:px-10 transition-all duration-500 ${isGuestLanding ? 'liquid-header__bar--guest bg-transparent border-transparent shadow-none rounded-none' : 'bg-white/75 dark:bg-slate-950/75 backdrop-blur-2xl border border-white/60 dark:border-white/10 rounded-2xl shadow-[0_8px_30px_rgba(0,0,0,0.06)] dark:shadow-[0_8px_32px_rgba(0,0,0,0.35)]'}`}



        >

          {/* Logo & Headline */}
          <div className="liquid-header__brand flex min-w-0 items-center gap-2">
            {!isQuizLocked && (
              <button ref={menuButtonRef} type="button" aria-label={isSidebarOpen ? (lang === 'ar' ? 'إغلاق القائمة' : 'Close navigation') : (lang === 'ar' ? 'فتح القائمة' : 'Open navigation')} aria-expanded={isSidebarOpen} aria-controls="quizspace-primary-sidebar" className="flex h-11 w-11 shrink-0 items-center justify-center p-0 text-slate-700 dark:text-slate-200 hover:text-slate-900 dark:hover:text-white cursor-pointer rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800 transition-all duration-200" onClick={toggleSidebar}>
                <AnimatedMenuIcon className="w-5 h-5 sm:w-6 sm:h-6" isOpen={isSidebarOpen} />
              </button>
            )}
            <button
              type="button"
              aria-label={lang === 'ar' ? 'العودة إلى الرئيسية' : 'Go to home'}
              className={`border-0 bg-transparent p-0 flex min-w-0 overflow-hidden items-center gap-1.5 sm:gap-3 select-none transition-all duration-300 ${isQuizLocked ? 'cursor-default pointer-events-none' : 'cursor-pointer group'}`}
              onClick={() => {
                if (!isQuizLocked) {
                  setTab('landing');
                }
              }}
            >
              <MainLogo size="sm" />
            </button>
          </div>

	          {/* User Profile Info, Theme Select & Dark Mode */}
	          {!isQuizLocked ? (
            <div className="liquid-header__actions flex items-center gap-1 sm:gap-2.5 min-w-0 flex-shrink-0">
	              {!isGuest && (
	                <div className="hidden sm:flex items-center gap-1 sm:gap-1.5 rounded-2xl border border-[#EE8361]/30 bg-[#EE8361]/10 px-2 py-1.5 dark:border-[#EE8361]/30 dark:bg-[#EE8361]/15 sm:px-3 sm:py-2 flex-shrink min-w-0" title={lang === 'ar' ? 'رصيد المكافآت' : 'Rewards balance'}>
		                  <div className="flex items-center gap-1 text-[10px] font-black text-[#EE8361] dark:text-[#EE8361] sm:text-xs whitespace-nowrap">
                            <QuizSpacePointsToken className="h-4 w-4 sm:h-4.5 sm:w-4.5" />
		                    <span className="tabular-nums">{formatLargeNumber(rewardPoints)}</span>
		                  </div>
		                  {rewardCoins > 0 && (
		                    <>
		                      <span className="h-3 w-px bg-[#EE8361]/30 dark:bg-[#EE8361]/40" />
		                      <div className="flex items-center gap-1 text-[10px] font-black text-[#2AC3BB] dark:text-[#2AC3BB] sm:text-xs whitespace-nowrap">
                                <QuizSpaceCoinsToken className="h-4 w-4 sm:h-4.5 sm:w-4.5" />
		                        <span className="tabular-nums">{formatLargeNumber(rewardCoins)}</span>
		                      </div>
		                    </>
		                  )}
	                </div>
	              )}

	              {!isGuest && (
	                <button
	                  type="button"
	                  onClick={() => setTab('profile')}
	                  className="hidden min-h-11 items-center gap-2 rounded-xl border border-slate-200/80 bg-white/75 backdrop-blur-md px-2.5 py-1.5 text-right shadow-xs transition-all hover:bg-white/95 hover:border-primary/40 dark:border-slate-700/60 dark:bg-slate-900/60 dark:hover:bg-slate-800/80 sm:flex"
	                  aria-label={lang === 'ar' ? 'فتح الملف الشخصي' : 'Open profile'}
	                >
	                  {photoURL ? (
	                    <img src={photoURL} alt="" className="h-7 w-7 rounded-lg object-cover" />
	                  ) : (
                            <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/15"><SugaryIcon name="crown" size={24} /></span>
	                  )}
	                  <span className="max-w-36 truncate text-xs font-black text-slate-700 dark:text-slate-100">{userName || (lang === 'ar' ? 'حسابي' : 'My account')}</span>
	                </button>
	              )}


	              {/* Authentication Triggers */}
              {isGuest ? (
                <button
                  onClick={onLogin}
                  className="flex h-11 w-11 items-center justify-center sm:w-auto sm:px-3.5 rounded-xl bg-[#EE8361] hover:brightness-110 active:scale-95 text-[#14100c] font-black text-[10px] sm:text-xs transition-all cursor-pointer shadow-md shadow-[#EE8361]/25"
                  title={lang === 'ar' ? 'التسجيل / الدخول' : 'Register / Login'}
                >
                  <LogIn className="w-4 h-4 sm:w-3.5 sm:h-3.5" />
                  <span className="hidden sm:inline sm:ml-1 sm:mt-[1px] rtl:sm:mr-1 rtl:sm:ml-0">{lang === 'ar' ? 'التسجيل / الدخول' : 'Register / Login'}</span>
                </button>
              ) : (
                <button
                  onClick={onLogout}
                  className="flex h-11 w-11 items-center justify-center sm:w-auto sm:px-3 rounded-xl bg-slate-100/80 dark:bg-slate-800/60 backdrop-blur-md hover:bg-red-50/80 dark:hover:bg-red-950/30 text-slate-500 hover:text-red-500 font-bold text-[10px] sm:text-xs transition-all cursor-pointer border border-transparent hover:border-red-200/50 dark:hover:border-red-900/40"
                  title={t.logout}
                >
                  <LogOut className="w-4 h-4 sm:w-3.5 sm:h-3.5" />
                  <span className="hidden sm:inline sm:ml-1 sm:mt-[1px] rtl:sm:mr-1 rtl:sm:ml-0">{t.logout}</span>
                </button>
              )}

              {/* Notification Dropdown */}
              {!isGuest && <NotificationDropdown userId={userId} lang={lang} onNavigate={setTab} />}



	               {/* Dark Mode Toggle Button - Redesigned to be fancier */}
              <button
                type="button"
                onClick={() => setDarkMode(!darkMode)}
                aria-label={t.toggleTheme}
                aria-pressed={darkMode}
                className="liquid-header__theme-toggle group relative flex items-center justify-center w-11 h-11 rounded-[18px] bg-gradient-to-tr from-slate-50 to-white dark:from-slate-900 dark:to-slate-800 hover:from-white hover:to-slate-50 dark:hover:from-slate-800 dark:hover:to-slate-700 border-2 border-slate-200/80 dark:border-slate-700/80 text-slate-700 dark:text-slate-300 shadow-[0_4px_12px_rgba(0,0,0,0.05)] dark:shadow-[0_4px_15px_rgba(0,0,0,0.3)] transition-all duration-300 cursor-pointer overflow-hidden active:scale-95"
	                title={t.toggleTheme}
	              >
	                <div className="absolute inset-0 bg-gradient-to-tr from-primary/10 to-transparent opacity-0 group-hover:opacity-100 transition-opacity duration-300" />
	                <AnimatedThemeIcon className="w-4.5 h-4.5 sm:w-5 sm:h-5 relative z-10 transition-transform duration-500 group-hover:rotate-12" darkMode={darkMode} />
	                <div className="absolute -bottom-1 -right-1 w-4 h-4 bg-[#EE8361]/30 blur-lg rounded-full opacity-0 group-hover:opacity-100 transition-opacity" />
	              </button>
            </div>
          ) : (
            <div className="flex items-center gap-1.5 text-[10px] sm:text-xs font-mono font-bold tracking-wider text-amber-500 bg-amber-500/10 border border-amber-500/20 px-3 py-1.5 rounded-2xl animate-pulse">
              <span> SECURE EVALUATION ENVIRONMENT</span>
            </div>
          )}

        </div>
      </div>
    </header>
  );
}
