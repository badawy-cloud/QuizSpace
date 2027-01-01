import React from 'react';
import {
  Crown, Gem, Medal, Star, LogOut, Lock, X, ChevronDown, Search
} from 'lucide-react';
import { translations } from '../lib/i18n';
import { AnimatedSidebarIcon } from './AnimatedSidebarIcon';
import { SugaryIcon } from './SugaryIcon';
import { UserBadge } from './UserBadge';
import { PremiumNameTag, BadgeTier, NameColorKey, BadgeColorKey } from './PremiumNameTag';
import CosmoOrb from './CosmoOrb';
import ProfileAvatar from './ProfileAvatar';
import { showToast } from './Toast';
import { MainLogo } from './MainLogo';
import { fetchNavUnread, markNavSeen, subscribeNavSeen } from '../lib/navUnread';

interface SidebarProps {
  currentTab: string;
  setTab: (tab: string) => void;
  lang: 'ar' | 'en';
  onLogout: () => void;
  userName: string;
  unreadMessagesCount?: number;
  isPremium?: boolean;
  planName?: string;
  userEmail?: string | null;
  photoUrl?: string | null;
  avatar_url?: string | null;
  isAdmin?: boolean;
  pendingPaymentCount?: number;
  /** Server-verified Gold/Diamond entitlement for the AI whiteboard page. */
  canUseWhiteboard?: boolean;
  badgeTier?: BadgeTier;
  nameColor?: NameColorKey;
  badgeColor?: BadgeColorKey;
  onClose?: () => void;
}

// Menu groups, most-used first. Every destination lives in exactly one
// group; anything added to the menu later without a group falls into a
// trailing «المزيد» group instead of vanishing (see groupedMenu below).
const NAV_GROUPS: Array<{ id: string; ar: string; en: string; items: string[] }> = [
  { id: 'start', ar: 'ابدأ', en: 'Start', items: ['landing', 'explore', 'categories'] },
  { id: 'learn', ar: 'اختباراتي وتعلّمي', en: 'My learning', items: ['create', 'my-quizzes', 'study-hub', 'classrooms', 'bookmarks'] },
  { id: 'progress', ar: 'تقدّمي', en: 'My progress', items: ['analytics', 'leaderboard', 'achievements', 'rewards'] },
  { id: 'tools', ar: 'أدوات ومجتمع', en: 'Tools & community', items: ['aichat', 'whiteboard', 'community', 'store'] },
  { id: 'account', ar: 'حسابي', en: 'Account', items: ['customization', 'billing', 'settings', 'support', 'admin'] },
];

export default function Sidebar({
  currentTab,
  setTab,
  lang,
  onLogout,
  userName,
  unreadMessagesCount = 0,
  isPremium = false,
  planName = '',
  userEmail = null,
  photoUrl = null,
  avatar_url = null,
  isAdmin = false,
  pendingPaymentCount = 0,
  canUseWhiteboard = false,
  badgeTier = 'none',
  nameColor = 'default',
  badgeColor = 'blue',
  onClose,
}: SidebarProps) {
  const t = translations[lang] as any;
  const isAr = lang === 'ar';

  // Sidebar dots: one server call for every tab, refreshed when the window regains focus.
  const [navUnread, setNavUnread] = React.useState<Record<string, boolean>>({});
  const isGuestUser = !userEmail;
  // The menu is grouped (see NAV_GROUPS below): the everyday groups start
  // open, the rest fold away until asked for, and search cuts across all
  // of them. The group holding the open tab always opens itself.
  const [navQuery, setNavQuery] = React.useState('');
  const [expandedGroups, setExpandedGroups] = React.useState<string[]>(['start', 'learn']);
  React.useEffect(() => {
    const owner = NAV_GROUPS.find((group) => group.items.includes(currentTab));
    if (owner) {
      setExpandedGroups((prev) => (prev.includes(owner.id) ? prev : [...prev, owner.id]));
    }
  }, [currentTab]);

  React.useEffect(() => {
    if (isGuestUser) return;
    let mounted = true;
    const refresh = async () => {
      const next = await fetchNavUnread();
      if (mounted) setNavUnread(next);
    };
    void refresh();
    const unsubscribe = subscribeNavSeen((key) => {
      setNavUnread((prev) => (prev[key] ? { ...prev, [key]: false } : prev));
    });
    const onFocus = () => void refresh();
    window.addEventListener('focus', onFocus);
    return () => {
      mounted = false;
      unsubscribe();
      window.removeEventListener('focus', onFocus);
    };
  }, [isGuestUser]);

  // Robustly determine active tier from plan name or premium flag
  const planClean = (planName || '').toLowerCase();
  let activePlanId: 'free' | 'silver' | 'gold' | 'diamond' = 'free';
  if (isPremium) {
    if (planClean.includes('diamond') || planClean.includes('الماسية') || planClean.includes('ماسية') || planClean.includes('مؤسسات') || planClean.includes('المدرسة')) {
      activePlanId = 'diamond';
    } else if (planClean.includes('gold') || planClean.includes('الذهبية') || planClean.includes('ذهبية') || planClean.includes('معلم')) {
      activePlanId = 'gold';
    } else {
      activePlanId = 'silver';
    }
  }

  const isGuest = !userEmail;

  let menuItems: Array<{ id: string; label: string; isPremiumOnly?: boolean; showBadge?: string | number; isLink?: boolean; href?: string }> = isGuest ? [
    { id: 'landing', label: isAr ? 'الرئيسية' : 'Home' },
    { id: 'explore', label: isAr ? 'استكشاف' : 'Explore' },
    { id: 'support', label: isAr ? 'الدعم الفني' : 'Support' }
  ] : [
    { id: 'landing', label: isAr ? 'الرئيسية' : 'Home' },
    { id: 'explore', label: isAr ? 'استكشاف' : 'Explore' },
    { id: 'categories', label: isAr ? 'التصنيفات' : 'Categories' },
    { id: 'create', label: isAr ? 'إنشاء اختبار' : 'Create Quiz' },
    { id: 'my-quizzes', label: isAr ? 'اختباراتي' : 'My Quizzes' },
    { id: 'study-hub', label: isAr ? 'مذاكرتي' : 'My Study Hub' },
    { id: 'classrooms', label: isAr ? 'الفصول الدراسية' : 'Classrooms' },
    { id: 'analytics', label: isAr ? 'لوحة التحليلات' : 'Analytics' },
    { id: 'leaderboard', label: isAr ? 'لوحة المتصدرين' : 'Leaderboard' },
    { id: 'achievements', label: isAr ? 'سجل الإنجازات' : 'Achievements' },
    { id: 'rewards', label: isAr ? 'المكافآت والألعاب' : 'Rewards & Arcade' },
    { id: 'bookmarks', label: isAr ? 'المحفوظات' : 'Bookmarks' },
    { id: 'customization', label: isAr ? 'تخصيص الملف' : 'Profile Customization' },
    { id: 'store', label: isAr ? 'المتجر' : 'Store' },
    { id: 'aichat', label: isAr ? 'المساعد كوزمو' : 'Cosmo Assistant' },
    { id: 'whiteboard', label: isAr ? 'السبورة الذكية' : 'AI Whiteboard' },
    { id: 'community', label: isAr ? 'المجتمع' : 'Community' },
    { id: 'billing', label: isAr ? 'باقات الاشتراك' : 'Subscription Plans' },
    { id: 'settings', label: isAr ? 'الإعدادات' : 'Settings' },
    { id: 'support', label: isAr ? 'الدعم الفني' : 'Support' }
  ];

  if (isAdmin) {
    menuItems.push({
      id: 'admin',
      label: isAr ? 'لوحة الإدارة' : 'Admin Panel',
      showBadge: pendingPaymentCount > 0 ? pendingPaymentCount : undefined
    });
  }
  // Derived on the server, not read off the plan label: a lapsed Gold keeps its old plan name.
  const hasActiveMembership = Boolean(isPremium);

  // 3D Sugary icon mapper: consistent visual language across the primary navigation.
  const getNavIcon = (id: string, isActive: boolean) => {
    const size = 30;
    const className = `sidebar-nav-icon transition-transform duration-200 ${isActive ? 'scale-110' : 'group-hover:scale-110'}`;

    switch (id) {
      case 'landing':
        return <SugaryIcon name="home" size={size} className={className} />;
      case 'explore':
        return <SugaryIcon name="globe" size={size} className={className} />;
      case 'categories':
        return <SugaryIcon name="layers" size={size} className={className} />;
      case 'create':
        return <SugaryIcon name="sparkles" size={size} className={className} />;
      case 'my-quizzes':
        return <SugaryIcon name="book" size={size} className={className} />;
      case 'study-hub':
        return <SugaryIcon name="graduation-cap" size={size} className={className} />;
      case 'classrooms':
        return <SugaryIcon name="classroom" size={size} className={className} />;
      case 'analytics':
        return <SugaryIcon name="chart" size={size} className={className} />;
      case 'leaderboard':
        return <SugaryIcon name="trophy" size={size} className={className} />;
      case 'achievements':
        return <SugaryIcon name="star" size={size} className={className} />;
      case 'rewards':
        return <SugaryIcon name="gift" size={size} className={className} />;
      case 'bookmarks':
        return <SugaryIcon name="bookmark" size={size} className={className} />;
      case 'customization':
        return <SugaryIcon name="crown" size={size} className={className} />;
      case 'store':
        return <SugaryIcon name="coins" size={size} className={className} />;
      case 'aichat':
        return <SugaryIcon name="chatbot" size={size} className={className} />;
      case 'whiteboard':
        return <SugaryIcon name="presentation" size={size} className={className} />;
      case 'support':
        return <SugaryIcon name="support" size={size} className={className} />;
      case 'community':
        return <SugaryIcon name="community" size={size} className={className} />;
      case 'billing':
        return <SugaryIcon name="billing" size={size} className={className} />;
      case 'settings':
        return <SugaryIcon name="settings" size={size} className={className} />;
      case 'admin':
        return <SugaryIcon name="admin" size={size} className={className} />;
      case 'profile':
        return <SugaryIcon name="crown" size={size} className={className} />;
      default:
        return <SugaryIcon name="home" size={size} className={className} />;
    }
  };


  // One menu row, exactly as it behaved in the old flat list: locked rows
  // explain themselves and land on billing, unread dots and badges ride
  // along. Grouping and search only decide which rows are on screen.
  const renderNavItem = (item: (typeof menuItems)[number]) => {
        const isActive = currentTab === item.id;
        const isLocked = (item.isPremiumOnly && activePlanId === 'free') || (item.id === 'aichat' && !hasActiveMembership) || (item.id === 'whiteboard' && !canUseWhiteboard);

        if (item.isLink) {
          return (
            <a
              key={item.id}
              href={item.href}
              target="_blank"
              rel="noopener noreferrer"
              className={`sidebar-nav-item w-full min-h-11 flex items-center justify-between px-3 py-1.5 sm:py-2 rounded-xl transition-colors cursor-pointer text-[11px] sm:text-xs relative group shrink-0 ${isActive ? 'is-active' : ''} ${
                isActive
                  ? 'text-[var(--app-text)] font-extrabold'
                  : 'hover:text-primary text-[var(--app-text-muted)] font-bold'
              }`}
              style={{ direction: isAr ? 'rtl' : 'ltr' }}
            >
              <div className="flex items-center gap-3 min-w-0 z-10">
              <AnimatedSidebarIcon isActive={isActive}>
                {getNavIcon(item.id, isActive)}
              </AnimatedSidebarIcon>
                <span className="truncate">{item.label}</span>
              </div>
            </a>
          );
        }

        return (
          <button
            key={item.id}
            onClick={() => {
              if (isLocked) {
                showToast('info', item.id === 'aichat'
                  ? (isAr ? 'شات كوزمو متاح بعد تفعيل أي عضوية.' : 'Cosmo Chat is available after activating a membership.')
                  : item.id === 'whiteboard'
                    ? (isAr ? 'السبورة الذكية متاحة لمشتركي الباقة الذهبية والماسية فقط.' : 'The AI whiteboard is available on the Gold and Diamond plans only.')
                    : (isAr ? 'هذه الميزة متاحة فقط للباقات الفضية فأعلى. يرجى الترقية.' : 'This feature is only available for Silver plans and above. Please upgrade.'));
                setTab('billing');
              } else {
                setTab(item.id);
              }
            }}
            className={`sidebar-nav-item w-full min-h-11 flex items-center justify-between px-3 py-1.5 sm:py-2 rounded-xl transition-colors cursor-pointer text-[11px] sm:text-xs relative group shrink-0 ${isActive ? 'is-active' : ''} ${
              isActive
                ? 'text-[var(--app-text)] font-extrabold'
                : 'hover:text-primary text-[var(--app-text-muted)] font-bold'
            } ${isLocked ? 'opacity-80' : ''}`}
            style={{ direction: isAr ? 'rtl' : 'ltr' }}
          >
            {isActive && (
              <>
                <div
                  className="absolute inset-0 bg-[#007472]/10 border border-[#2AC3BB]/30 shadow-lg shadow-[#007472]/10 rounded-xl -z-10"
                />
                <span className="absolute start-0 top-2 bottom-2 w-1 rounded-full bg-gradient-to-b from-[#2AC3BB] to-[#EE8361] shadow-[0_0_8px_rgba(238,131,97,0.7)]" />
              </>
            )}
            <div className="flex items-center gap-3 min-w-0 z-10">
              <AnimatedSidebarIcon isActive={isActive}>
                {getNavIcon(item.id, isActive)}
              </AnimatedSidebarIcon>
              <span className="truncate">{item.label}</span>
              {isLocked && (
                <span className="ml-auto inline-flex items-center gap-1 rounded-md bg-gradient-to-r from-[#EE8361] to-amber-500 px-1.5 py-0.5 text-[9px] font-black text-white shadow-xs" style={{ marginRight: isAr ? 'auto' : 0, marginLeft: isAr ? 0 : 'auto' }}>
                  <Lock size={10} />
                  {item.id === 'aichat' ? (isAr ? 'عضوية' : 'MEMBERS') : item.id === 'whiteboard' ? (isAr ? 'ذهبي' : 'GOLD') : (isAr ? 'برو' : 'PRO')}
                </span>
              )}
            </div>
            {navUnread[item.id] && (
              <span
                className="sidebar-nav-dot"
                aria-label={isAr ? 'فيه جديد' : 'New'}
                title={isAr ? 'فيه جديد' : 'New'}
              />
            )}
            {item.showBadge !== undefined && (
              <span className="inline-flex items-center justify-center bg-red-500 text-white font-black text-[9px] w-4.5 h-4.5 rounded-full animate-bounce px-1 py-1 leading-none shrink-0 border border-white dark:border-[#090d16] shadow-md z-10">
                {item.showBadge}
              </span>
            )}
          </button>
        );
  };

  const groupedMenu = (() => {
    const byId = new Map(menuItems.map((item) => [item.id, item]));
    const placed = new Set<string>();
    const groups = NAV_GROUPS.map((group) => {
      const items = group.items
        .map((id) => byId.get(id))
        .filter((item): item is (typeof menuItems)[number] => Boolean(item));
      items.forEach((item) => placed.add(item.id));
      return { ...group, label: isAr ? group.ar : group.en, items };
    }).filter((group) => group.items.length > 0);
    const rest = menuItems.filter((item) => !placed.has(item.id));
    if (rest.length > 0) {
      groups.push({ id: 'more', ar: 'المزيد', en: 'More', label: isAr ? 'المزيد' : 'More', items: rest });
    }
    return groups;
  })();

  const query = navQuery.trim().toLowerCase();
  const searching = query.length > 0;
  const visibleGroups = searching
    ? groupedMenu
        .map((group) => ({
          ...group,
          items: group.items.filter(
            (item) =>
              item.label.toLowerCase().includes(query) ||
              item.id.includes(query) ||
              group.label.toLowerCase().includes(query),
          ),
        }))
        .filter((group) => group.items.length > 0)
    : groupedMenu;

  const toggleGroup = (id: string) =>
    setExpandedGroups((prev) => (prev.includes(id) ? prev.filter((g) => g !== id) : [...prev, id]));


  return (
    <aside aria-label={isAr ? 'التنقل الرئيسي' : 'Primary navigation'} className="liquid-sidebar w-full h-full bg-white/95 dark:bg-slate-950/95 backdrop-blur-3xl border-none text-slate-700 dark:text-slate-200 p-3 sm:p-4 flex flex-col justify-between overflow-y-auto overscroll-contain z-50 scrollbar-none max-h-[100dvh]">
      {/* One official brand treatment; keep its Latin wordmark LTR in Arabic UI. */}
      <div className="mb-2 flex shrink-0 items-start justify-between gap-2 py-1" dir="ltr">
        <div className="min-w-0">
          <MainLogo size="sm" showText />
          <span className="mt-0.5 block text-[10px] font-bold text-[#0E7C74] dark:text-[#2AC3BB]" dir={isAr ? 'rtl' : 'ltr'}>
            {isAr ? 'الذكاء الاصطناعي السحابي' : 'Cosmic AI platform'}
          </span>
        </div>
        {onClose && <button type="button" onClick={onClose} aria-label={isAr ? 'إغلاق القائمة' : 'Close navigation'} className="sidebar-close-button inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-slate-500 hover:bg-slate-200/70 hover:text-slate-900 dark:text-slate-300 dark:hover:bg-slate-800 dark:hover:text-white"><X aria-hidden="true" size={18} /></button>}
      </div>

      {/* User profile card with subtle border ring and hover glow */}
      <div className="mt-1 mb-1.5 shrink-0" style={{ direction: isAr ? 'rtl' : 'ltr' }}>
        {isGuest ? (
          <div className="sidebar-light-card p-2 sm:p-3 rounded-2xl bg-slate-100/80 dark:bg-slate-900/40 border border-slate-200/80 dark:border-primary/20 backdrop-blur-md">
            <div className="flex items-center gap-2 text-[11px] font-black text-slate-700 dark:text-slate-300">
              <Star aria-hidden="true" className="h-4 w-4 shrink-0 text-primary" />
              <span>{isAr ? 'مرحباً بك كطالب زائر!' : 'Welcome Guest!'}</span>
            </div>
          </div>
        ) : (
          <button
            onClick={() => setTab('profile')}
            type="button"
            aria-label={isAr ? 'فتح الملف الشخصي' : 'Open profile'}
            className="sidebar-profile-card w-full p-2 sm:p-2.5 rounded-2xl bg-slate-100/70 hover:bg-slate-200/60 dark:bg-slate-900/50 dark:hover:bg-slate-800/60 border border-slate-200/80 dark:border-primary/20 hover:border-primary/50 transition-colors duration-300 cursor-pointer text-right relative overflow-hidden group shadow-2xs hover:shadow-xs"
            style={{ textAlign: isAr ? 'right' : 'left' }}
          >
            <div className="flex items-center gap-2.5 w-full">
              {/* Glowing ring container around avatar */}
              <div className="w-8 h-8 sm:w-9 sm:h-9 rounded-full bg-gradient-to-tr from-primary to-accent p-[2px] shrink-0 shadow-xs ring-2 ring-offset-2 ring-offset-white dark:ring-offset-slate-950 ring-primary/40 group-hover:ring-primary group-hover:scale-105 transition-all duration-300">
                <div className="w-full h-full rounded-full bg-white dark:bg-slate-950 flex items-center justify-center overflow-hidden">
                  <ProfileAvatar
                    src={photoUrl || avatar_url}
                    alt={userName}
                    fallback={userName?.charAt(0)?.toUpperCase() || 'U'}
                    eager
                    className="h-full w-full rounded-full"
                    imageClassName="h-full w-full object-cover"
                    fallbackClassName="text-primary font-black text-sm"
                  />
                </div>
              </div>

              <div className="flex-1 min-w-0 flex flex-col justify-center">
                <div className="text-[11px] sm:text-xs font-black text-slate-900 dark:text-white truncate w-full flex items-center gap-1.5">
                  <PremiumNameTag
                    name={userName}
                    isPremium={isPremium}
                    badgeTier={badgeTier}
                    nameColor={nameColor}
                    badgeColor={badgeColor}
                    badgeSize="sm"
                    className="truncate text-slate-900 dark:text-white"
                  />
                </div>
                <p className="text-[8px] sm:text-[9px] text-slate-500 dark:text-slate-400 font-bold truncate mt-0.5">
                  {isAr ? 'عرض الملف الشخصي' : 'View Profile'}
                </p>
              </div>
            </div>
          </button>
        )}
      </div>

      {!isGuest && (
        <div className="relative shrink-0 px-0.5 pb-1.5" style={{ direction: isAr ? 'rtl' : 'ltr' }}>
          <Search aria-hidden="true" size={15} className="pointer-events-none absolute start-3.5 top-1/2 -translate-y-1/2 text-[var(--app-text-muted)]" />
          <input
            type="search"
            value={navQuery}
            onChange={(event) => setNavQuery(event.target.value)}
            placeholder={isAr ? 'ابحث في القائمة…' : 'Search the menu…'}
            aria-label={isAr ? 'ابحث في القائمة' : 'Search the menu'}
            className="sidebar-search-input min-h-11 w-full rounded-xl border border-[var(--app-border)] bg-[var(--app-surface)] ps-9 pe-9 text-xs font-bold text-[var(--app-text)] placeholder:font-semibold placeholder:text-[var(--app-text-muted)]"
          />
          {searching && (
            <button
              type="button"
              onClick={() => setNavQuery('')}
              aria-label={isAr ? 'امسح البحث' : 'Clear search'}
              className="absolute end-1.5 top-1/2 inline-flex h-8 w-8 -translate-y-1/2 items-center justify-center rounded-lg text-[var(--app-text-muted)] hover:text-[var(--app-text)]"
            >
              <X aria-hidden="true" size={15} />
            </button>
          )}
        </div>
      )}

      <nav aria-label={isAr ? 'أقسام المنصة' : 'Platform sections'} className="flex-1 space-y-0.5 overflow-y-auto py-1 pe-0.5 scrollbar-none">
        {isGuest ? (
          menuItems.map((item) => renderNavItem(item))
        ) : visibleGroups.length === 0 ? (
          <p className="px-3 py-4 text-center text-xs font-bold text-[var(--app-text-muted)]">
            {isAr ? 'مفيش حاجة بالاسم ده في القائمة.' : 'Nothing in the menu matches that.'}
          </p>
        ) : (
          visibleGroups.map((group) => {
            const expanded = searching || expandedGroups.includes(group.id);
            // A folded group still says when something inside it is new,
            // so collapsing never hides an unread dot or a badge.
            const groupHasUnread = group.items.some((item) => navUnread[item.id]);
            const groupBadge = group.items.reduce(
              (sum, item) => sum + (typeof item.showBadge === 'number' ? item.showBadge : 0),
              0,
            );
            return (
              <div key={group.id}>
                <button
                  type="button"
                  onClick={() => toggleGroup(group.id)}
                  aria-expanded={expanded}
                  className="flex min-h-11 w-full items-center justify-between gap-2 rounded-xl px-3 text-[11px] font-black text-[var(--app-text-muted)] transition-colors hover:text-[var(--app-text)]"
                  style={{ direction: isAr ? 'rtl' : 'ltr' }}
                >
                  <span className="flex items-center gap-2">
                    {group.label}
                    {!expanded && groupHasUnread && (
                      <span className="sidebar-nav-dot" aria-label={isAr ? 'فيه جديد' : 'New'} title={isAr ? 'فيه جديد' : 'New'} />
                    )}
                    {!expanded && groupBadge > 0 && (
                      <span className="inline-flex items-center justify-center rounded-full bg-red-500 px-1.5 py-0.5 text-[9px] font-black leading-none text-white">
                        {groupBadge}
                      </span>
                    )}
                  </span>
                  <ChevronDown
                    aria-hidden="true"
                    size={15}
                    className={`shrink-0 transition-transform duration-200 motion-reduce:transition-none ${expanded ? 'rotate-180' : ''}`}
                  />
                </button>
                {expanded && (
                  <div className="space-y-0.5">{group.items.map((item) => renderNavItem(item))}</div>
                )}
              </div>
            );
          })
        )}
      </nav>

      {/* Sidebar Footer options - Pinned at the bottom */}
      <div className="border-t border-slate-200/80 dark:border-primary/20 pt-2 mt-auto space-y-1 shrink-0">
        {!isGuest && (
          <button
            onClick={onLogout}
            className="w-full flex items-center gap-3 px-3 py-1.5 text-xs font-bold rounded-xl hover:bg-red-500/10 text-rose-600 dark:text-rose-400 cursor-pointer group shrink-0 transition-colors"
            style={{ direction: isAr ? 'rtl' : 'ltr' }}
          >
            <LogOut size={14} className="text-rose-500 dark:text-rose-400 group-hover:translate-x-[-2px] transition-transform duration-200" />
            <span>{t.tabLogout || (isAr ? 'تسجيل الخروج' : 'Logout')}</span>
          </button>
        )}

        {/* Dynamic Interactive Upgrade block based on user active subscription level */}
        {(() => {
          if (activePlanId === 'diamond') {
            return (
              <div className="sidebar-plan-card uipro-glass-surface bg-gradient-to-br from-primary/10 via-amber-500/5 to-transparent border border-primary/25 p-2 rounded-2xl text-center space-y-0.5 relative overflow-hidden select-none shadow-xs shrink-0">
                <div className="absolute top-0 right-0 w-16 h-16 bg-primary/10 rounded-full blur-xl pointer-events-none" />
                <div className="flex justify-center gap-1.5 text-lg text-amber-500 animate-pulse mb-0.5">
                  <Gem className="w-4 h-4 text-primary" />
                  <Crown className="w-4 h-4 text-amber-400" />
                </div>
                <div>
                  <p className="text-amber-800 dark:text-amber-300 font-extrabold text-[10px]">
                    {isAr ? 'الماسية — لأقصى استخدام' : 'Diamond — Maximum Use'}
                  </p>
                  <p className="text-[9px] text-slate-600 dark:text-slate-400 leading-normal font-bold hidden sm:block mt-0.5">
                    {isAr ? 'نشكرك على ثقتك الغالية وشراكتك في نجاح Quiz Space! ' : 'Thank you for your support and partnership! '}
                  </p>
                </div>
              </div>
            );
          } else if (activePlanId === 'gold') {
            return (
              <div className="sidebar-plan-card uipro-glass-surface bg-slate-100/70 dark:bg-slate-900/60 border border-slate-200/80 dark:border-primary/20 p-2 rounded-2xl text-center space-y-1 relative overflow-hidden select-none shadow-xs shrink-0">
                <div className="absolute top-0 right-0 w-16 h-16 bg-amber-500/10 rounded-full blur-xl pointer-events-none" />
                <Crown className="w-4 h-4 mx-auto text-amber-500 animate-pulse" />
                <div>
                  <p className="text-slate-900 dark:text-white font-black text-[10px] sm:text-xs">
                    {isAr ? 'الذهبية — للمعلم والطالب الجاد' : 'Gold — Teachers & Serious Students'}
                  </p>
                  <p className="text-[9px] text-slate-600 dark:text-slate-400 leading-normal font-medium hidden sm:block mt-0.5">
                    {isAr ? 'اصعد بصلاحياتك لتشمل تصدير excel للمدارس.' : 'Upgrade your tier to export class scores to Excel.'}
                  </p>
                </div>
                <button
                  onClick={() => setTab('billing')}
                  className="bg-gradient-to-r from-amber-500 to-amber-600 hover:from-amber-600 hover:to-amber-700 text-white text-[9px] font-black py-1 px-2 rounded-xl w-full hover:scale-102 transition-transform cursor-pointer shadow-md shadow-amber-500/10"
                >
                  {isAr ? 'ترقية للباقة الماسية' : 'Upgrade to Diamond'}
                  <Gem className="inline w-2 h-2 ml-1" />
                </button>
              </div>
            );
          } else if (activePlanId === 'silver') {
            return (
              <div className="sidebar-plan-card uipro-glass-surface bg-slate-100/70 dark:bg-slate-900/60 border border-slate-200/80 dark:border-primary/20 p-2 rounded-2xl text-center space-y-1 relative overflow-hidden select-none shadow-xs shrink-0">
                <div className="absolute top-0 right-0 w-16 h-16 bg-primary/10 rounded-full blur-xl pointer-events-none" />
                <Medal className="w-4 h-4 mx-auto text-slate-400 animate-pulse" />
                <div>
                  <p className="text-slate-900 dark:text-white font-black text-[10px] sm:text-xs">
                    {isAr ? 'الفضية — للطالب' : 'Silver — for Students'}
                  </p>
                  <p className="text-[9px] text-slate-600 dark:text-slate-400 leading-normal font-medium hidden sm:block mt-0.5">
                    {isAr ? 'احصل على ميزات طباعة تقارير الإجابات PDF.' : 'Unlock downloading professional PDF analysis.'}
                  </p>
                </div>
                <button
                  onClick={() => setTab('billing')}
                  className="bg-[#EE8361] hover:brightness-110 text-[#14100c] text-[9px] font-black py-1 px-2 rounded-xl w-full hover:scale-102 transition-transform cursor-pointer shadow-md shadow-[#EE8361]/20"
                >
                  {isAr ? 'ترقية للباقة الذهبية' : 'Upgrade to Gold'}
                  <Crown className="w-2 h-2 inline ml-1" />
                </button>
              </div>
            );
          } else {
            // Free / Guest tier
            return (
              <div className="sidebar-plan-card uipro-glass-surface bg-slate-100/70 dark:bg-slate-900/60 border border-slate-200/80 dark:border-primary/20 p-2 rounded-2xl text-center space-y-1 relative overflow-hidden select-none shadow-xs shrink-0">
                <div className="absolute top-0 right-0 w-16 h-16 bg-primary/10 rounded-full blur-xl pointer-events-none" />
                <Crown className="w-4 h-4 mx-auto text-primary animate-pulse" />
                <div>
                  <p className="text-slate-900 dark:text-white font-black text-[10px] sm:text-xs">
                    {isAr ? 'الترقية للميزات الكبرى ' : 'Unlock Educator Pro '}
                  </p>
                  <p className="text-[9px] text-slate-600 dark:text-slate-400 leading-normal hidden sm:block mt-0.5">
                    {isAr ? 'توليد غير محدود بالذكاء الاصطناعي وبدون إعلانات.' : 'Uncaps AI creation features forever.'}
                  </p>
                </div>
                <button
                  onClick={() => setTab('billing')}
                  className="bg-[#EE8361] hover:brightness-110 text-[#14100c] text-[9px] font-black py-1.5 px-2 rounded-xl w-full hover:scale-102 transition-transform cursor-pointer shadow-md shadow-[#EE8361]/20"
                >
                  {isAr ? 'ترقية وتفعيل الآن ' : 'Unlock Now '}
                </button>
              </div>
            );
          }
        })()}
      </div>
    </aside>
  );
}
