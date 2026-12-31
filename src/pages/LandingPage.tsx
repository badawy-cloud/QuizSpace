/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import React from 'react';
import { quizQuestionCount } from '../lib/quizQuestionCount';
import gsap from 'gsap';
import { useGSAP } from '@gsap/react';
import { Quiz } from '../types';
import {
  Gem,
  Play,
  BookOpen,
  Flame,
  Clock,
  HelpCircle,
  Zap,
  Users,
  Star,
  X,
} from 'lucide-react';
import DailyQuizCard from '../components/DailyQuizCard';
import SpotlightCard from '../components/SpotlightCard';
import MagneticButton from '../components/reactbits/MagneticButton';
import LatestQuizzesRail from '../components/home/LatestQuizzesRail';
import CountUp from '../components/reactbits/CountUp';
import { CosmoMascot } from '../components/mascot/CosmoMascot';
import HomeStorySections from '../components/home/HomeStorySections';
import { CouponBar } from '../components/rewards/CouponBar';
import { getActiveDisplayCoupon, type DisplayCoupon } from '../lib/couponDisplay';
import { useCouponBarVisibility } from '../lib/useCouponBarVisibility';

gsap.registerPlugin(useGSAP);

export interface LandingPageProps {
  quizzes: Quiz[];
  isLoading: boolean;
  currentUserEmail?: string | null;
  currentUserId?: string | null;
  isAdmin?: boolean;
  onRefresh: () => void;
  onStartQuiz: (quizId: string) => void;
  onCreateQuizTab: (topic?: string) => void;
  onShareQuiz: (quizId: string, quizTitle: string, quizDescription?: string) => void;
  onEditQuiz?: (quiz: Quiz) => void;
  onViewProfile?: (creatorId: string) => void;
  onDeleteQuiz?: (quizId: string) => void;
  /** The explore screen: the button under the newest-quizzes row goes there. */
  onExplore: () => void;
  /** Side screens the sections below the stream open (classrooms, achievements). */
  onNavigateTab: (tab: string) => void;
  lang?: 'ar' | 'en';
  onLoginClick?: () => void;
  planName?: string;
  isPremium?: boolean;
  viewMode?: 'grid' | 'list';
  onToggleViewMode?: () => void;
  dailyQuiz?: {
    userId?: string | null;
    planName?: string;
    isPremium?: boolean;
    onStartQuiz: (quizId: string) => void;
    onLoginClick?: () => void;
  };
}

export default function LandingPage({
  quizzes,
  isLoading,
  currentUserEmail,
  currentUserId,
  isAdmin = false,
  onRefresh,
  onStartQuiz,
  onCreateQuizTab,
  onShareQuiz,
  onEditQuiz,
  onDeleteQuiz,
  onViewProfile,
  onExplore,
  onNavigateTab,
  lang = 'ar',
  onLoginClick,
  planName = 'free',
  isPremium = false,
  dailyQuiz,
}: LandingPageProps) {
  const isAr = lang === 'ar';
  const couponLang = lang === 'en' ? 'en' : 'ar';
  // The same ticker the games page carries, here in the home flow. It reads the coupon
  // table, obeys the coupon section's switch, and renders nothing when no coupon can
  // still be redeemed.
  const [homeCoupon, setHomeCoupon] = React.useState<DisplayCoupon | null>(null);
  const [couponBarVisible] = useCouponBarVisibility();

  React.useEffect(() => {
    let active = true;
    void getActiveDisplayCoupon(couponLang).then((row) => {
      if (active) setHomeCoupon(row);
    });
    return () => {
      active = false;
    };
  }, [couponLang]);
  const ownedQuizzes = React.useMemo(
    () => quizzes.filter((quiz) => Boolean(currentUserId && quiz.creatorId === currentUserId)),
    [quizzes, currentUserId],
  );
  const dashboardStats = React.useMemo(() => {
    const totalQuestions = ownedQuizzes.reduce((sum, quiz) => sum + quizQuestionCount(quiz), 0);
    const totalPlays = ownedQuizzes.reduce((sum, quiz) => sum + (quiz.totalPlays || 0), 0);
    const ratedQuizzes = ownedQuizzes.filter((quiz) => Number(quiz.avgRating) > 0);
    const averageRating = ratedQuizzes.length
      ? ratedQuizzes.reduce((sum, quiz) => sum + Number(quiz.avgRating), 0) / ratedQuizzes.length
      : 0;
    return { totalQuestions, totalPlays, averageRating };
  }, [ownedQuizzes]);
  const [aiPromptInput, setAiPromptInput] = React.useState('');
  const [recentPrompts, setRecentPrompts] = React.useState<string[]>(() => {
    try {
      const saved = JSON.parse(localStorage.getItem('quizspace_recent_prompts') || '[]');
      return Array.isArray(saved) ? saved.filter((value): value is string => typeof value === 'string').slice(0, 3) : [];
    } catch (_) { return []; }
  });
  const [animatedTopic, setAnimatedTopic] = React.useState('');
  const topicExamples = isAr
    ? ['الذكاء الاصطناعي التوليدي', 'تشريح القلب والدورة الدموية', 'تاريخ مصر القديمة', 'أساسيات لغة Python', 'إدارة الوقت والمذاكرة']
    : ['Generative AI', 'Cardiovascular anatomy', 'Ancient Egyptian history', 'Python fundamentals', 'Study time management'];

  React.useEffect(() => {
    let topicIndex = 0;
    let characterIndex = 0;
    let deleting = false;
    let timer: number | undefined;
    const tick = () => {
      const topic = topicExamples[topicIndex % topicExamples.length];
      if (!deleting) {
        characterIndex += 1;
        setAnimatedTopic(topic.slice(0, characterIndex));
        if (characterIndex >= topic.length) {
          deleting = true;
          timer = window.setTimeout(tick, 1450);
          return;
        }
      } else {
        characterIndex -= 1;
        setAnimatedTopic(topic.slice(0, characterIndex));
        if (characterIndex <= 0) {
          deleting = false;
          topicIndex += 1;
        }
      }
      timer = window.setTimeout(tick, deleting ? 38 : 72);
    };
    timer = window.setTimeout(tick, 500);
    return () => { if (timer) window.clearTimeout(timer); };
  }, [isAr, topicExamples.join('|')]);

  const topicPlaceholderRef = React.useRef<HTMLSpanElement>(null);
  useGSAP(() => {
    if (!topicPlaceholderRef.current || aiPromptInput) return;
    gsap.fromTo(topicPlaceholderRef.current, { opacity: 0.35, y: 3 }, { opacity: 1, y: 0, duration: 0.18, ease: 'power2.out' });
  }, { dependencies: [animatedTopic, aiPromptInput], scope: topicPlaceholderRef });

  const quickPrompts = isAr
    ? ['فيزياء الكم والكون', 'تاريخ مصر القديمة', 'أساسيات بايثون', 'الذكاء الاصطناعي التوليدي']
    : ['Quantum Physics', 'Ancient Egypt', 'Python Basics', 'Generative AI'];

  /** The file card hands the create screen the PDF/image flow, once. */
  const openFileGeneration = () => {
    try {
      localStorage.setItem('quizspace_create_mode', 'ocr');
    } catch (_) { /* storage blocked: the create screen keeps its own default mode */ }
    onCreateQuizTab();
  };

  const handleInstantGenerate = (e: React.FormEvent) => {
    e.preventDefault();
    const topic = aiPromptInput.trim();
    if (topic) {
      localStorage.setItem('quiz_prefill_topic', topic);
      const nextRecent = [topic, ...recentPrompts.filter((item) => item.toLowerCase() !== topic.toLowerCase())].slice(0, 3);
      setRecentPrompts(nextRecent);
      localStorage.setItem('quizspace_recent_prompts', JSON.stringify(nextRecent));
      onCreateQuizTab(topic);
    } else {
      onCreateQuizTab();
    }
  };

  return (
    <div className="w-full min-h-dvh pb-32 select-none theme-page" dir={isAr ? 'rtl' : 'ltr'}>
      {/* Today's challenge leads the signed-in dashboard: a customer opening the app should see
          the thing they can do right now, not the marketing hero. */}
      {/* Tier-aware private daily challenge — rotates from the bank per plan window. */}
      <section className="qs-home-rise max-w-5xl mx-auto px-4 sm:px-6 lg:px-8 mb-10">
        {dailyQuiz ? <DailyQuizCard
          lang={lang}
          userId={dailyQuiz.userId || undefined}
          planName={dailyQuiz.planName}
          isPremium={dailyQuiz.isPremium}
          onStartQuiz={dailyQuiz.onStartQuiz}
          onLoginClick={dailyQuiz.onLoginClick}
        /> : <div className="relative p-6 sm:p-8 rounded-3xl bg-gradient-to-r from-amber-500/[0.08] via-orange-500/[0.05] to-transparent border border-amber-500/20 dark:border-amber-400/15 backdrop-blur-xl flex flex-col md:flex-row items-start md:items-center justify-between gap-6 shadow-sm">
          <div className="space-y-2 max-w-2xl text-right">
            <div className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full bg-amber-500/15 text-amber-600 dark:text-amber-400 text-xs font-black tracking-wide border border-amber-500/20">
              <Flame className="w-3.5 h-3.5 text-amber-500 animate-bounce" />
              <span>{isAr ? 'تحدي اليوم الحصري ' : 'Daily Spotlight Challenge '}</span>
            </div>
            <h2 className="font-display font-black text-xl sm:text-2xl text-slate-900 dark:text-white">
              {isAr ? 'اختبر معلوماتك العامة والذكاء الاصطناعي' : 'Test Your AI & General Knowledge'}
            </h2>
            <p className="text-xs sm:text-sm text-slate-600 dark:text-slate-300 font-medium leading-relaxed">
              {isAr
                ? 'اختبار سريع ومتجدد يومياً لتطوير مهاراتك ورفع رتبتك في لوحة المتصدرين مع مكافأة +150 XP.'
                : 'A rapid daily test to build your streak, raise your rank on the leaderboard and earn +150 XP.'}
            </p>
            <div className="flex items-center gap-3 sm:gap-4 text-xs text-slate-500 dark:text-slate-400 pt-1 font-bold flex-wrap">
              <span className="flex items-center gap-1.5 text-sky-600 dark:text-sky-400">
                <Clock className="w-3.5 h-3.5" />
                <span>5 {isAr ? 'دقائق' : 'mins'}</span>
              </span>
              <span className="flex items-center gap-1.5 text-emerald-600 dark:text-emerald-400">
                <HelpCircle className="w-3.5 h-3.5" />
                <span>10 {isAr ? 'أسئلة' : 'questions'}</span>
              </span>
              <span className="flex items-center gap-1 px-2.5 py-0.5 rounded-full bg-amber-500/20 text-amber-700 dark:text-amber-300 font-black">
                <Star className="w-3.5 h-3.5 fill-current" />
                <span>+150 XP</span>
              </span>
            </div>
          </div>

          <button
            type="button"
            onClick={() => {
              if (quizzes.length > 0) {
                onStartQuiz(quizzes[0].id);
              } else {
                onCreateQuizTab();
              }
            }}
            className="w-full md:w-auto min-h-[46px] px-7 rounded-full bg-gradient-to-r from-amber-500 to-orange-500 hover:from-amber-400 hover:to-orange-400 text-white font-black text-xs sm:text-sm shadow-lg shadow-amber-500/25 shrink-0 flex items-center justify-center gap-2 transition-transform duration-200 active:scale-95 cursor-pointer"
          >
            <Play className="w-4 h-4 fill-white" />
            <span>{isAr ? 'خُض التحدي الآن' : 'Start Challenge Now'}</span>
          </button>
        </div>}
      </section>

      {/* The discount bar sits between the daily challenge and the interactive tests space,
          the same bar the games page carries. Full width on a phone, aligned with the
          column above it on wider screens, and absent entirely when no coupon is live. */}
      {currentUserId && (
        <div className="mx-auto max-w-5xl px-4 sm:px-6 lg:px-8 mb-8">
          <CouponBar
            coupon={homeCoupon}
            lang={couponLang}
            visible={couponBarVisible}
            onOpenBilling={() => onNavigateTab('billing')}
            className="-mx-4 sm:mx-0"
          />
        </div>
      )}

      {/* Hero Atmosphere — Modern, Balanced & Elevated Canvas */}
      <section className="qs-home-rise relative px-4 sm:px-6 lg:px-8 pt-6 sm:pt-12 pb-10 max-w-5xl mx-auto text-center" style={{ animationDelay: '70ms' }}>
        {/* Balanced Ambient Glow Aura */}
        <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[340px] sm:w-[600px] h-[280px] bg-gradient-to-tr from-[#007472]/15 via-[#2AC3BB]/10 to-[#EE8361]/10 rounded-full blur-[110px] pointer-events-none -z-10" />

        <div className="mb-4 flex justify-center">
          <CosmoMascot state="welcome" size={116} />
        </div>
        <div className="inline-flex items-center gap-2 px-4 py-1.5 rounded-full bg-[#007472]/15 text-[#007472] dark:text-[#2AC3BB] border border-[#2AC3BB]/30 text-xs font-black tracking-wide mb-5 shadow-xs">
          <Zap className="w-3.5 h-3.5 text-[#EE8361] animate-pulse" />
          <span>{isAr ? 'فضاء الاختبارات التفاعلية • الجيل الجديد' : 'Interactive Assessment Universe • Next-Gen'}</span>
        </div>

        {/* Large Canvas Headline with Iridescent Multi-Color Gradient */}
        <h1 className="font-display font-black text-4xl sm:text-6xl lg:text-7xl tracking-tight text-slate-900 dark:text-[#FCF6EE] leading-[1.14]">
          {isAr ? (
            <>
              اصنع <span className="text-transparent bg-clip-text bg-gradient-to-r from-[#2AC3BB] via-[#007472] to-[#EE8361]">•</span> اختبر{' '}
              <span className="text-transparent bg-clip-text bg-gradient-to-r from-[#2AC3BB] via-[#007472] to-[#EE8361]">•</span> وتصدّر
            </>
          ) : (
            <>
              Create <span className="text-transparent bg-clip-text bg-gradient-to-r from-[#2AC3BB] via-[#007472] to-[#EE8361]">•</span> Test{' '}
              <span className="text-transparent bg-clip-text bg-gradient-to-r from-[#2AC3BB] via-[#007472] to-[#EE8361]">•</span> Excel
            </>
          )}
        </h1>

        <p className="mt-4 text-sm sm:text-base lg:text-lg text-slate-600 dark:text-slate-300 max-w-2xl mx-auto leading-relaxed font-medium">
          {isAr
            ? 'حوّل أي مادة أو فكرة إلى اختبار ذكي فوري بالذكاء الاصطناعي دون تعقيد أو حواجز.'
            : 'Transform lectures, files, and ideas into instant interactive quizzes seamlessly.'}
        </p>

        {/* AI Prompt Input Bar — High-Contrast Clean Frosted Capsule */}
        <div className="mt-8 max-w-2xl mx-auto">
          <form
            onSubmit={handleInstantGenerate}
            className="group relative flex flex-col sm:flex-row items-center gap-2 p-1.5 sm:p-2 rounded-2xl sm:rounded-full bg-white/80 dark:bg-slate-900/80 shadow-xl shadow-black/5 ring-1 ring-black/10 dark:ring-white/15 focus-within:ring-2 focus-within:ring-[#2AC3BB]/50 transition-all duration-300 backdrop-blur-xl"
          >
            <div className="flex items-center gap-3 px-4 py-2 flex-1 w-full text-start">
              <Gem className="w-5 h-5 text-[#2AC3BB] shrink-0 animate-pulse" />
              <input
                type="text"
                value={aiPromptInput}
                onChange={(e) => setAiPromptInput(e.target.value)}
                placeholder=""
                className="w-full bg-transparent border-none outline-none text-start text-xs sm:text-sm text-slate-900 dark:text-white placeholder:text-slate-400 font-semibold"
              />
              {!aiPromptInput && (
                <span ref={topicPlaceholderRef} aria-hidden="true" className="pointer-events-none absolute start-14 end-4 truncate text-start text-xs font-semibold text-slate-400 sm:end-40 sm:text-sm">
                  {animatedTopic || (isAr ? 'اكتب أي موضوع...' : 'Type any study topic...')}
                  <span className="ms-0.5 inline-block h-4 w-px translate-y-0.5 animate-pulse bg-[#2AC3BB] align-middle" />
                </span>
              )}
              {aiPromptInput && (
                <button
                  type="button"
                  onClick={() => setAiPromptInput('')}
                  className="p-1 rounded-full text-slate-400 hover:text-slate-600 dark:hover:text-white"
                >
                  <X className="w-3.5 h-3.5" />
                </button>
              )}
            </div>
            <MagneticButton
              type="submit"
              className="w-full sm:w-auto min-h-[44px] px-6 rounded-xl sm:rounded-full bg-[#EE8361] hover:brightness-110 text-[#14100c] font-black text-xs sm:text-sm shadow-md shadow-[#EE8361]/30 flex items-center justify-center gap-2 shrink-0 transition-transform duration-200 active:scale-95 cursor-pointer"
            >
              <Zap className="w-4 h-4 text-[#14100c] fill-[#14100c]" />
              <span>{isAr ? 'توليد فوري' : 'Generate'}</span>
            </MagneticButton>
          </form>

          {/* Quick Trending Topics Pills */}
          <div className="flex items-center justify-center gap-2 flex-wrap mt-3.5">
            <span className="text-xs text-slate-400 font-bold">
              {isAr ? 'مواضيع مقترحة:' : 'Popular:'}
            </span>
            {quickPrompts.map((prompt) => (
              <button
                key={prompt}
                type="button"
                onClick={() => setAiPromptInput(prompt)}
                className="text-xs font-semibold px-3 py-1 rounded-full text-slate-700 dark:text-slate-300 hover:text-[#2AC3BB] bg-black/5 dark:bg-white/5 hover:bg-[#2AC3BB]/10 transition-all duration-150 active:scale-95 cursor-pointer border border-black/5 dark:border-white/5"
              >
                {prompt}
              </button>
            ))}
            {recentPrompts.map((prompt) => (
              <button
                key={`recent-${prompt}`}
                type="button"
                onClick={() => setAiPromptInput(prompt)}
                className="text-xs font-semibold px-3 py-1 rounded-full text-[#007472] dark:text-[#2AC3BB] bg-[#007472]/10 hover:bg-[#007472]/20 transition-all duration-150 active:scale-95 cursor-pointer border border-[#007472]/15 dark:border-[#2AC3BB]/15"
              >
                {prompt}
              </button>
            ))}
          </div>
        </div>
      </section>

      {/* Dashboard overview — glanceable metrics and quick actions */}
      <section className="mx-auto mb-8 grid max-w-5xl grid-cols-2 gap-3 px-4 sm:grid-cols-4 sm:px-6 lg:px-8" aria-label={isAr ? 'ملخص لوحة التحكم' : 'Dashboard overview'}>
        {[
          { label: isAr ? 'اختباراتي' : 'My quizzes', value: isLoading && quizzes.length === 0 ? '…' : ownedQuizzes.length, detail: isAr ? 'اختبارات منشورة' : 'Published quizzes', icon: BookOpen, iconClass: 'bg-[#007472]/15 text-[#007472] dark:text-[#2AC3BB]', glowClass: 'bg-[#007472]/10', spotlight: 'rgba(0,116,114,0.22)' },
          { label: isAr ? 'الأسئلة' : 'Questions', value: isLoading && quizzes.length === 0 ? '…' : dashboardStats.totalQuestions, detail: isAr ? 'سؤال محفوظ' : 'Saved questions', icon: HelpCircle, iconClass: 'bg-[#2AC3BB]/15 text-[#2AC3BB]', glowClass: 'bg-[#2AC3BB]/10', spotlight: 'rgba(42,195,187,0.22)' },
          { label: isAr ? 'مرات الحل' : 'Attempts', value: isLoading && quizzes.length === 0 ? '…' : dashboardStats.totalPlays, detail: isAr ? 'تفاعل مع اختباراتك' : 'Quiz interactions', icon: Users, iconClass: 'bg-emerald-500/10 text-emerald-600 dark:text-emerald-300', glowClass: 'bg-emerald-500/10', spotlight: 'rgba(16,185,129,0.22)' },
          { label: isAr ? 'التقييم' : 'Rating', value: dashboardStats.averageRating ? Number(dashboardStats.averageRating.toFixed(1)) : '—', detail: isAr ? 'متوسط التقييم' : 'Average rating', icon: Star, iconClass: 'bg-[#EE8361]/15 text-[#EE8361]', glowClass: 'bg-[#EE8361]/10', spotlight: 'rgba(238,131,97,0.25)' },
        ].map(({ label, value, detail, icon: Icon, iconClass, glowClass, spotlight }, statIndex) => (
          <SpotlightCard
            key={label}
            spotlightColor={spotlight}
            style={{ animationDelay: `${140 + statIndex * 55}ms` }}
            className="qs-home-rise group relative overflow-hidden rounded-[22px] border border-slate-200/80 bg-white/70 !p-3.5 shadow-[0_10px_30px_rgba(15,23,42,0.05)] backdrop-blur-xl transition-all duration-300 hover:-translate-y-0.5 hover:shadow-lg active:scale-[0.98] dark:border-white/10 dark:bg-slate-900/60 sm:!p-4"
          >
            <div className={`absolute -end-5 -top-6 h-20 w-20 rounded-full ${glowClass} blur-2xl transition-transform duration-500 group-hover:scale-150`} />
            <div className="relative flex items-start justify-between gap-2">
              <div className={`flex h-9 w-9 items-center justify-center rounded-xl ${iconClass}`}><Icon className="h-4 w-4" /></div>
              <div className="text-end">
                <p className="text-xs font-black uppercase tracking-wide text-slate-500 dark:text-slate-400">{label}</p>
                <p className="mt-1 text-xl font-black tracking-tight text-slate-950 dark:text-white sm:text-2xl">{typeof value === 'number' ? <CountUp to={value} duration={0.8} separator="," decimals={Number.isInteger(value) ? 0 : 1} /> : value}</p>
              </div>
            </div>
            <p className="relative mt-2 truncate text-xs font-semibold text-slate-500 dark:text-slate-400">{detail}</p>
          </SpotlightCard>
        ))}
      </section>

      {/* The only quizzes on the home page: one rotating row of the newest, and the way out to Explore.
          The full listing lives on Explore, so nothing here repeats it. The row carries the guide's
          "start here" anchor that the old stream used to hold. */}
      <div data-guide="home-start">
        <LatestQuizzesRail quizzes={quizzes} isAr={isAr} onOpenQuiz={onStartQuiz} onExplore={onExplore} />
      </div>
      <HomeStorySections isAr={isAr} onCreateFromFile={openFileGeneration} onNavigateTab={onNavigateTab} />
    </div>
  );
}
