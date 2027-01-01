import React, { useState, useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { supabase } from '../lib/supabaseClient';
import { getApiUrl, getPublicQuizShareUrl } from '../lib/origin';
import gsap from 'gsap';
import PlanBadge from './PlanBadge';
import { useGSAP } from '@gsap/react';
import { NeumorphismToggle } from './NeumorphismToggle';
import { LiquidGlassSwitch } from './LiquidGlassSwitch';
import { lazyWithChunkRecovery } from '../lib/lazyChunk';
// Only the Settings tab renders these two, and they are whole screens of account management. Imported
// on demand so Explore, Categories and the rest never download them, through the same recovery every
// other lazy load uses: a tab left open across a deploy asks for a chunk that is gone, and the load
// reloads it onto the deployed build instead of failing into the error card.
const Security = lazyWithChunkRecovery(() => import('../pages/settings/Security'), 'settings-security');
const Notifications = lazyWithChunkRecovery(() => import('../pages/settings/Notifications'), 'settings-notifications');
// The member's own Drive backup: a whole screen of its own, loaded the same way.
const DriveBackup = lazyWithChunkRecovery(() => import('../pages/settings/DriveBackup'), 'settings-drive-backup');
import {
  Compass, Layers, Users, Bookmark, Trophy, Award, Gem, Search, MessageSquare,
  Send, ThumbsUp, Trash2, PlusCircle, CheckCircle, Flame, Clock, Heart, Shield, Settings, Pencil,
  Volume2, VolumeX, Eye, BookOpen, Star, HelpCircle, User, Zap, Info, X, Bell, Globe, LockKeyhole,
  Laugh, Frown, SmilePlus, type LucideIcon,
  Crown, HardDrive
} from 'lucide-react';
import { Quiz, QuizCompletion, GlobalLeaderboardUser } from '../types';
import TitleAvatarBadge from './TitleAvatarBadge';
import { categoryLabel, categoryLook, orderCategories } from '../lib/quizCategories';
import { translations } from '../lib/i18n';
import { THEME_PRESETS } from '../lib/themePresets';
import { readMotionPreference, setMotionPreference, type MotionPreference } from '../lib/motionPreference'; // quiz_motion_preference
import {
  getCommunityPosts,
  COMMUNITY_POSTS_PAGE_SIZE,
  createCommunityPost,
  likeCommunityPost,
  deleteCommunityPost,
  togglePostReaction,
  getReactionsForPosts,
  ReactionType,
  getNotifications,
  getRecentCompletions,
  getGlobalLeaderboard,
  getUserProfileStats,
  saveUserProfile,
  getBookmarkedQuizIds,
  getFollowingList,
  addBookmark,
  removeBookmark,
  updateBadgeAndNameColor,
  getVerificationBadges,
  getSelectableVerificationBadgeIds,
  setActiveVerificationBadge,
  COSMO_ADMIN_UID,
  updateCommunityPost
} from '../lib/db';
import { PremiumNameTag, NAME_COLOR_PRESETS, availableBadgeTiers, availableNameColors, BADGE_LABELS, BadgeTier, NameColorKey } from './PremiumNameTag';
import { TelegramBadge } from './ProfileStatsView';
import ThreeDIcon from './ThreeDIcon';
import ParallaxTiltCard from './ParallaxTiltCard';
import { UserBadge } from './UserBadge';
import { playChimeSound } from '../lib/chime';
import { ShowMoreButton } from './ShowMoreButton';
import type { PlayerStats } from '../lib/playerStats';
import { useTheme } from '../context/ThemeContext';
import { InteractiveQuizCard } from './InteractiveQuizCard';
import {showToast, showAppMessage} from './Toast';
import VerificationBadge from './VerificationBadge';
import type { VerificationBadgeData } from './VerificationBadge';

export { playChimeSound } from '../lib/chime';

interface ExtraFeaturesProps {
  quizzes: Quiz[];
  onStartQuiz: (id: string) => void;
  lang: 'ar' | 'en';
  userId: string;
  userName: string;
  colorTheme: string;
  setColorTheme: (theme: string) => void;
  darkMode: boolean;
  setDarkMode: (dark: boolean) => void;
  completions: QuizCompletion[];
}

interface CommunityPost {
  id: string;
  text: string;
  authorName: string;
  authorId: string;
  createdAt: string;
  updatedAt?: string | null;
  likes: number;
  likedBy: string[];
  reactions?: Partial<Record<ReactionType, number>>;
  myReaction?: ReactionType | null;
  authorBadgeSymbol?: string;
  authorBadgeColor?: string;
  authorBadgeTier?: BadgeTier;
  authorNameColor?: NameColorKey;
  viewsCount?: number;
  viewers?: any[];
}

// Write one query parameter into the address bar without disturbing the rest.
// src/hooks/useSearchParams.ts notifies the dashboard on every replaceState, so a
// no-op write is skipped rather than fired.
function writeUrlParam(key: string, value: string | null): void {
  if (typeof window === 'undefined') return;
  const url = new URL(window.location.href);
  const hash = url.hash;
  const at = hash.indexOf('?');
  const params = new URLSearchParams(at >= 0 ? hash.slice(at + 1) : url.search);
  const before = params.toString();
  if (value) params.set(key, value);
  else params.delete(key);
  const after = params.toString();
  if (before === after) return;
  if (at >= 0) {
    const base = window.location.pathname + window.location.search;
    window.history.replaceState(window.history.state, '', `${base}${hash.slice(0, at)}${after ? `?${after}` : ''}`);
    return;
  }
  if (hash) {
    const base = window.location.pathname + window.location.search;
    window.history.replaceState(window.history.state, '', `${base}${hash}${after ? `?${after}` : ''}`);
    return;
  }
  window.history.replaceState(window.history.state, '', `${url.pathname}${after ? `?${after}` : ''}`);
}

function readUrlParam(key: string): string | null {
  if (typeof window === 'undefined') return null;
  const hash = window.location.hash;
  const at = hash.indexOf('?');
  const params = new URLSearchParams(at >= 0 ? hash.slice(at + 1) : window.location.search);
  return params.get(key);
}

// ----------------------------------------------------
// CATEGORIES SECTION
// ----------------------------------------------------
function usePrefersReducedMotion(): boolean {
  const [reduced, setReduced] = useState(() => {
    if (typeof window === 'undefined' || !window.matchMedia) return false;
    return window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  });
  useEffect(() => {
    if (typeof window === 'undefined' || !window.matchMedia) return;
    const query = window.matchMedia('(prefers-reduced-motion: reduce)');
    const update = () => setReduced(query.matches);
    update();
    query.addEventListener('change', update);
    return () => query.removeEventListener('change', update);
  }, []);
  return reduced;
}

const CATEGORY_DRIFT_SPEED = 26; // px per second: slow enough to read a card while it moves
const CATEGORY_CARD_WIDTH = 'w-[15.5rem]';

/**
 * One row of subject cards. On wide screens the row drifts sideways at a constant
 * speed, alternating direction row by row, and pauses while someone hovers or
 * focuses a card. The row is duplicated just enough to stay full while one set
 * slides out, so the loop has no seam and no horizontal scrollbar. Narrow screens,
 * reduced-motion users and short rows keep the plain grid.
 */
function CategoryDriftRow({
  cards,
  direction,
  drift,
  gridClassName,
  cardDirection,
}: {
  cards: React.ReactNode[];
  direction: 1 | -1;
  drift: boolean;
  gridClassName: string;
  cardDirection: 'rtl' | 'ltr';
}) {
  const viewportRef = useRef<HTMLDivElement>(null);
  const trackRef = useRef<HTMLDivElement>(null);
  const tweenRef = useRef<gsap.core.Tween | null>(null);
  const [copies, setCopies] = useState(2);
  const reducedMotion = usePrefersReducedMotion();
  const animate = drift && !reducedMotion && cards.length > 0;

  // Enough copies that the viewport never runs out of cards mid-loop.
  useEffect(() => {
    if (!animate) return;
    const viewport = viewportRef.current;
    const track = trackRef.current;
    if (!viewport || !track) return;
    const firstSet = track.firstElementChild as HTMLElement | null;
    if (!firstSet) return;
    const setWidth = firstSet.getBoundingClientRect().width;
    if (!setWidth) return;
    const needed = Math.ceil(viewport.clientWidth / setWidth) + 1;
    if (needed > copies) setCopies(needed);
  }, [animate, copies, cards.length]);

  // One period of the loop is a set plus the gap that follows it, so the tween does
  // not have to care how many copies are on screen and never restarts mid-drift.
  useEffect(() => {
    if (!animate) return;
    const track = trackRef.current;
    if (!track) return;
    const firstSet = track.firstElementChild as HTMLElement | null;
    if (!firstSet) return;
    const gap = parseFloat(getComputedStyle(track).columnGap || '0') || 0;
    const period = firstSet.getBoundingClientRect().width + gap;
    if (!period) return;
    gsap.set(track, { x: direction === 1 ? -period : 0 });
    const tween = gsap.to(track, {
      x: direction === 1 ? 0 : -period,
      duration: period / CATEGORY_DRIFT_SPEED,
      ease: 'none',
      repeat: -1,
    });
    tweenRef.current = tween;
    return () => {
      tween.kill();
      if (tweenRef.current === tween) tweenRef.current = null;
    };
  }, [animate, direction, cards.length]);

  const pause = () => tweenRef.current?.pause();
  const resume = () => tweenRef.current?.resume();

  if (!animate) {
    return <div className={gridClassName}>{cards}</div>;
  }

  return (
    // The drift geometry is physical (a w-max track translated on x). In an RTL
    // page the track anchors to the right and overflows to the left, so the
    // same transform clipped the row at the left edge instead of looping it.
    // Keep the track LTR and restore the reading direction inside each card.
    <div
      ref={viewportRef}
      dir="ltr"
      className="overflow-hidden py-1 [mask-image:linear-gradient(to_right,transparent_0,black_1.5rem,black_calc(100%-1.5rem),transparent_100%)] [-webkit-mask-image:linear-gradient(to_right,transparent_0,black_1.5rem,black_calc(100%-1.5rem),transparent_100%)]"
      onMouseEnter={pause}
      onMouseLeave={resume}
      onFocusCapture={pause}
      onBlurCapture={resume}
    >
      <div ref={trackRef} className="flex w-max gap-4 will-change-transform">
        {Array.from({ length: copies }).map((_, copyIndex) => (
          <div
            key={`set-${copyIndex}`}
            className="flex shrink-0 gap-4"
            aria-hidden={copyIndex > 0 ? true : undefined}
            style={copyIndex > 0 ? { pointerEvents: 'none' } : undefined}
          >
            {cards.map((card, cardIndex) => (
              <div key={`${copyIndex}-${cardIndex}`} dir={cardDirection} className={`${CATEGORY_CARD_WIDTH} shrink-0`}>
                {card}
              </div>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
}

export function CategoriesSection({ quizzes, onStartQuiz, lang, onViewProfile }: { quizzes: Quiz[], onStartQuiz: (id: string) => void, lang: 'ar' | 'en', onViewProfile?: (creatorId: string) => void }) {
  const [selectedCat, setSelectedCat] = useState<string | null>(null);
  const [currentUserId, setCurrentUserId] = useState<string | null>(null);
  const isAr = lang === 'ar';
  const publicQuizzes = quizzes.filter(q => !q.distributionRouting || q.distributionRouting === 'public');

  useEffect(() => {
    let cancelled = false;
    supabase.auth.getSession().then(({ data }) => {
      if (!cancelled) setCurrentUserId(data.session?.user?.id || null);
    }).catch(() => {});
    return () => { cancelled = true; };
  }, []);

  // The rows only drift where there is room for them to drift: on a narrow screen a
  // single card sliding sideways is harder to tap, so those widths keep the grid.
  const [isWide, setIsWide] = useState(false);
  useEffect(() => {
    if (typeof window === 'undefined' || !window.matchMedia) return;
    const query = window.matchMedia('(min-width: 1024px)');
    const update = () => setIsWide(query.matches);
    update();
    query.addEventListener('change', update);
    return () => query.removeEventListener('change', update);
  }, []);

  // One card per subject that actually holds quizzes. The subject is the stored
  // category the classifier assigned, not a guess from the title: the old keyword
  // matching filed a quiz under "AI" whenever the word appeared anywhere in it.
  const categoryCounts = new Map<string, number>();
  for (const quiz of publicQuizzes) {
    const label = (quiz.category || '').trim();
    if (!label) continue;
    categoryCounts.set(label, (categoryCounts.get(label) || 0) + 1);
  }
  const categories = orderCategories(Array.from(categoryCounts.keys())).map(label => ({
    id: label,
    titleAr: categoryLabel(label, 'ar'),
    titleEn: categoryLabel(label, 'en'),
    iconName: categoryLook(label).iconName,
    color: categoryLook(label).color,
  }));

  const getFilteredQuizzes = (catId: string) =>
    publicQuizzes.filter(quiz => (quiz.category || '').trim() === catId);

  const activeCategoryQuizzes = selectedCat ? getFilteredQuizzes(selectedCat) : publicQuizzes;
  const activeCategoryObj = categories.find(c => c.id === selectedCat);

  const renderCategoryCard = (cat: typeof categories[number], idx: number) => {
    const matchedCount = getFilteredQuizzes(cat.id).length;
    const isSelected = selectedCat === cat.id;
    return (
      <ParallaxTiltCard key={cat.id}
        idx={idx}
        onClick={() => { playChimeSound('click'); setSelectedCat(isSelected ? null : cat.id); }}
        className={`uipro-clay-card relative overflow-hidden p-5 rounded-[26px] cursor-pointer border transition-all ${
          isSelected
            ? 'bg-gradient-to-br from-primary/15 via-[#2AC3BB]/10 to-[#EE8361]/10 border-primary shadow-xl ring-2 ring-primary/40'
            : 'bg-white dark:bg-slate-900 border-slate-200/80 dark:border-slate-800 hover:border-primary/40'
        }`}
      >
        <div className="space-y-3.5">
          <div className={`w-11 h-11 rounded-2xl bg-gradient-to-tr ${cat.color} flex items-center justify-center text-white font-bold shadow-md shadow-primary/20`}>
            <ThreeDIcon name={cat.iconName} className="w-6 h-6 text-white" />
          </div>
          <div className="space-y-1 text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
            <h3 className={`font-display font-black text-sm leading-tight ${isSelected ? 'text-primary dark:text-white' : 'text-slate-900 dark:text-slate-100'}`}>
              {isAr ? cat.titleAr : cat.titleEn}
            </h3>
            <span dir={isAr ? 'rtl' : 'ltr'} className="uipro-pill-badge bg-slate-100 dark:bg-slate-800 text-slate-500 dark:text-slate-400 text-xs">
              {isAr ? `${matchedCount} اختبار` : `${matchedCount} ${matchedCount === 1 ? 'quiz' : 'quizzes'}`}
            </span>
          </div>
        </div>
      </ParallaxTiltCard>
    );
  };

  // Five cards to a row on wide screens, the same count the grid used to show.
  const categoryRows: Array<typeof categories> = [];
  if (categories.length) {
    if (isWide) {
      for (let index = 0; index < categories.length; index += 5) {
        categoryRows.push(categories.slice(index, index + 5));
      }
    } else {
      categoryRows.push(categories);
    }
  }

  return (
    // pt-6: same clip as the community heading - the first line sat flush against the panel's top edge.
    <div className="space-y-8 animate-fade-in px-4 sm:px-6 pt-6" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <div data-guide="categories-head">
        <h2 className="text-2xl sm:text-3xl font-black font-display text-slate-900 dark:text-white flex items-center gap-2.5">
          <span className="p-2 rounded-2xl bg-primary/10 text-primary dark:text-primary-light flex items-center justify-center">
            <Layers className="w-5 h-5 text-primary" />
          </span>
          <span>{isAr ? 'الفئات والمسارات الأكاديمية' : 'Academic Classifications'}</span>
        </h2>
        <p dir={isAr ? 'rtl' : 'ltr'} className="text-start text-xs sm:text-sm text-slate-500 dark:text-slate-400 mt-1.5 font-medium">
          {isAr ? 'تصفح مسارات علمية حية ومنتقاة بعناية لزيادة تحصيلك المعرفي والتفوق الأكاديمي.' : 'Browse selective knowledge paths targeted to maximize scientific achievements.'}
        </p>
        <p dir={isAr ? 'rtl' : 'ltr'} className="text-start text-xs text-slate-400 dark:text-slate-500 mt-1">
          {isAr
            ? 'كل اختبار بيتحط في مسار واحد حسب مادته، والذكاء الاصطناعي هو اللي بيحدده وقت الإنشاء أو الاستخراج. اضغط على مسار تشوف اختباراته.'
            : 'Each quiz is filed under one subject, chosen by the AI when the quiz is created or extracted. Tap a track to see its quizzes.'}
        </p>
      </div>

      {/* Subject rows: each row drifts at a constant speed, alternating direction */}
      <div className="space-y-4">
        {categoryRows.map((row, rowIndex) => (
          <CategoryDriftRow
            key={`category-row-${rowIndex}`}
            direction={rowIndex % 2 === 0 ? 1 : -1}
            drift={isWide}
            cardDirection={isAr ? 'rtl' : 'ltr'}
            gridClassName="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-5 gap-4"
            cards={row.map((cat, idx) => renderCategoryCard(cat, rowIndex * 5 + idx))}
          />
        ))}
      </div>

      {/* Category Quizzes Details */}
      <div className="space-y-6 pt-2">
        <div className="flex items-center justify-between border-b border-slate-200/80 dark:border-slate-800 pb-4">
          <h3 className="font-display font-black text-base text-slate-900 dark:text-white flex items-center gap-2">
            <Gem className="w-4 h-4 text-[#EE8361]" />
            <span>{isAr ? 'الاختبارات المتوفرة:' : 'Quizzes in this track:'}</span>
            {activeCategoryObj && (
              <span className="uipro-pill-badge bg-primary/15 text-primary dark:text-primary-light border border-primary/25">
                {isAr ? activeCategoryObj.titleAr : activeCategoryObj.titleEn}
              </span>
            )}
          </h3>
          <span dir={isAr ? 'rtl' : 'ltr'} className="text-xs font-bold text-slate-400">
            {isAr ? `${activeCategoryQuizzes.length} اختبار متاح` : `${activeCategoryQuizzes.length} ${activeCategoryQuizzes.length === 1 ? 'quiz' : 'quizzes'} available`}
          </span>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
          {activeCategoryQuizzes.length === 0 && (
            <div className="col-span-full py-14 bg-white/60 dark:bg-slate-900/40 border border-dashed border-slate-200 dark:border-slate-800 rounded-3xl text-center space-y-2 p-8">
              <Gem className="w-9 h-9 mx-auto text-[#EE8361]" />
              <h4 className="font-display font-black text-sm text-slate-800 dark:text-slate-200">
                {isAr ? 'المسار ده لسه مفيش فيه اختبارات' : 'No quizzes in this track yet'}
              </h4>
              <p className="text-xs text-slate-400">
                {isAr ? 'اختار مسار تاني من فوق، أو اضغط تاني على نفس المسار عشان ترجع لكل الاختبارات.' : 'Pick another track above, or tap the same track again to see every quiz.'}
              </p>
            </div>
          )}
          {activeCategoryQuizzes.map((quiz, idx) => (
            <InteractiveQuizCard
              key={quiz.id}
              quiz={quiz}
              idx={idx}
              isAr={isAr}
              t={translations[lang]}
              currentUserId={currentUserId}
              onStartQuiz={onStartQuiz}
              onShareQuiz={(id, title, desc) => {
                if (navigator.share) {
                  navigator.share({ title, text: desc, url: getPublicQuizShareUrl(id, title, false, lang) });
                }
              }}
              onViewProfile={onViewProfile}
            />
          ))}
          {activeCategoryQuizzes.length === 0 && (
            <div className="col-span-full flex flex-col items-center justify-center py-12 px-4 bg-slate-50/60 dark:bg-slate-900/40 border border-dashed border-slate-200 dark:border-slate-800 rounded-3xl text-center">
              <div className="w-14 h-14 rounded-2xl bg-gradient-to-br from-[#007472]/15 via-[#2AC3BB]/20 to-[#EE8361]/15 border border-[#2AC3BB]/30 flex items-center justify-center mb-3 shadow-inner">
                <Compass className="w-7 h-7 text-[#007472] dark:text-[#2AC3BB]" />
              </div>
              <p className="text-sm font-bold text-slate-700 dark:text-slate-300 mb-1">
                {isAr ? 'لا توجد اختبارات مضافة في هذه الفئة حالياً' : 'No quizzes in this track yet'}
              </p>
              <p className="text-xs text-slate-500 dark:text-slate-400 max-w-sm">
                {isAr ? 'كن أول من ينشئ اختباراً في هذا المسار ويشارك علمه مع مجتمع كويز سبيس!' : 'Be the first to create a quiz in this track and share your knowledge!'}
              </p>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

// ----------------------------------------------------
// COMMUNITY / DISCUSSION SECTION
// ----------------------------------------------------
function CommunityPostCard({
  post,
  userId,
  userName,
  userEmail,
  isAdmin,
  isAr,
  handleReact,
  onDelete,
  onEdit,
  canEdit,
  canDelete,
  onOpenInsights,
  onViewRecorded
}: {
  post: CommunityPost;
  userId: string;
  userName: string;
  userEmail?: string;
  isAdmin: boolean;
  isAr: boolean;
  handleReact: (postId: string, reaction: ReactionType, e: React.MouseEvent) => void;
  onDelete: (postId: string) => void;
  onEdit: (postId: string, text: string) => Promise<void>;
  canEdit: boolean;
  canDelete: boolean;
  onOpenInsights?: (post: CommunityPost) => void;
  onViewRecorded?: (postId: string, viewsCount: number) => void;
}) {
  const hasTriggeredView = React.useRef(false);
  const [isEditing, setIsEditing] = useState(false);
  const [draftText, setDraftText] = useState(post.text);
  const [isSaving, setIsSaving] = useState(false);

  useEffect(() => {
    if (!post.id || hasTriggeredView.current) return;
    hasTriggeredView.current = true;

    const recordView = async () => {
      try {
        const activeUserId = userId || 'user-guest';
        const activeUserName = userName || (isAr ? 'زائر متميز' : 'Guest Scholar');
        const { data: postData, error: readError } = await supabase
          .from('community_posts')
          .select('views_count, viewers')
          .eq('id', post.id)
          .single();
        if (readError) throw readError;
        if (postData) {
          const existingViewers = Array.isArray(postData.viewers) ? postData.viewers : [];
          const alreadyRecorded = existingViewers.some((viewer: any) => viewer?.userId === activeUserId);
          if (alreadyRecorded) {
            onViewRecorded?.(post.id, Number(postData.views_count || 0));
            return;
          }
          const viewer = { userId: activeUserId, userName: activeUserName, createdAt: new Date().toISOString() };
          const nextViewers = [...existingViewers, viewer];
          const newViews = Number(postData.views_count || 0) + 1;
          const { error: updateError } = await supabase
            .from('community_posts')
            .update({ views_count: newViews, viewers: nextViewers })
            .eq('id', post.id);
          if (updateError) throw updateError;
          onViewRecorded?.(post.id, newViews);
        }
      } catch (err) {
        console.warn('Failed to record post view:', err);
      }
    };
    recordView();
  }, [post.id, userId, userName, isAr]);

  return (
    <div
      className="uipro-clay-card p-6 rounded-[28px] space-y-4 text-right relative overflow-hidden"
    >
      <div className="flex items-center justify-between text-right" dir={isAr ? 'rtl' : 'ltr'}>
        <div className="flex items-center gap-2">
          <div className="w-8 h-8 rounded-full bg-gradient-to-tr from-primary to-indigo-600 flex items-center justify-center text-xs font-bold text-white uppercase sm:text-xs">
            {post.authorName ? post.authorName.substring(0, 1) : ''}
          </div>
          <div>
            <div className="flex items-center gap-1.5 flex-row-reverse justify-end">
              <PremiumNameTag
                name={post.authorName}
                isPremium={true}
                nameColor={post.authorNameColor}
                badgeTier={post.authorBadgeTier}
                badgeSize="sm"
                className="text-xs font-black text-slate-800 dark:text-white"
              />
            </div>
            <p className="text-xs text-slate-500 font-bold mt-0.5">
              {new Date(post.createdAt).toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US', { hour: '2-digit', minute: '2-digit' })}
            </p>
          </div>
        </div>
        {(canEdit || canDelete) && (
          <div className="flex items-center gap-1">
            {canEdit && !isEditing && (
              <button type="button" onClick={() => { setDraftText(post.text); setIsEditing(true); }}
                className="p-2 text-slate-500 hover:text-primary hover:bg-primary/10 rounded-xl transition-colors cursor-pointer"
                title={isAr ? 'تعديل خلال دقيقتين' : 'Edit within two minutes'} aria-label={isAr ? 'تعديل المنشور' : 'Edit post'}>
                <Pencil className="w-4 h-4" />
              </button>
            )}
            {canDelete && (
              <button type="button" onClick={() => onDelete(post.id)}
                className="p-2 text-red-500 hover:bg-red-50 dark:hover:bg-red-950/20 rounded-xl transition-colors cursor-pointer"
                title={isAr ? 'حذف' : 'Delete'} aria-label={isAr ? 'حذف المنشور' : 'Delete post'}>
                <Trash2 className="w-4 h-4" />
              </button>
            )}
          </div>
        )}
      </div>

      {isEditing ? (
        <div className="space-y-2">
          <textarea value={draftText} onChange={(e) => setDraftText(e.target.value)} rows={3} maxLength={5000} autoFocus
            className="w-full rounded-2xl border border-primary/40 bg-slate-50 dark:bg-slate-800 p-3 text-xs text-slate-800 dark:text-slate-100 outline-none focus:ring-2 focus:ring-primary/20 resize-none"
            dir={isAr ? 'rtl' : 'ltr'} aria-label={isAr ? 'نص المنشور' : 'Post text'} />
          <div className="flex items-center justify-end gap-2" dir={isAr ? 'rtl' : 'ltr'}>
            <button type="button" onClick={() => setIsEditing(false)} className="min-h-10 rounded-xl px-3 text-xs font-bold text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800 cursor-pointer">
              {isAr ? 'إلغاء' : 'Cancel'}
            </button>
            <button type="button" disabled={!draftText.trim() || isSaving} onClick={async () => {
              if (!draftText.trim() || isSaving) return;
              setIsSaving(true);
              try { await onEdit(post.id, draftText.trim()); setIsEditing(false); } finally { setIsSaving(false); }
            }} className="min-h-10 inline-flex items-center gap-1.5 rounded-xl bg-primary px-3 text-xs font-bold text-white hover:bg-primary-hover disabled:opacity-50 cursor-pointer">
              <CheckCircle className="w-3.5 h-3.5" />
              {isSaving ? (isAr ? 'جارٍ الحفظ...' : 'Saving...') : (isAr ? 'حفظ التعديل' : 'Save edit')}
            </button>
          </div>
        </div>
      ) : (
        <p className="text-sm text-slate-700 dark:text-slate-200 leading-relaxed text-right font-semibold" style={{ textAlign: isAr ? 'right' : 'left' }}>
          {post.text}
          {post.updatedAt && <span className="block mt-1 text-xs font-medium text-slate-400">{isAr ? 'تم التعديل' : 'Edited'}</span>}
        </p>
      )}

      <div className="border-t border-slate-100 dark:border-slate-800/50 pt-2 flex w-full min-w-0 flex-wrap items-center justify-start gap-2" dir={isAr ? 'rtl' : 'ltr'}>
        <ReactionButton post={post} isAr={isAr} onReact={(reaction, e) => handleReact(post.id, reaction, e)} />

        {isAdmin && (
          <button
            onClick={() => onOpenInsights && onOpenInsights(post)}
            className="flex items-center gap-1.5 text-xs font-medium py-1 px-3.5 rounded-lg border bg-slate-50 dark:bg-slate-800/50 border-slate-200 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:text-primary dark:hover:text-primary-hover hover:border-primary/20 cursor-pointer"
            title={isAr ? 'عرض المشاهدات' : 'View counts'}
          >
            <Eye className="w-3.5 h-3.5 text-primary" />
            <span>{post.viewsCount || 0}</span>
          </button>
        )}
      </div>
    </div>
  );
}

// ----------------------------------------------------
// REACTION PICKER — six reaction types instead of a single like.
// Hover (desktop) or long-press (mobile) reveals the picker; a quick tap
// toggles the user's current reaction (or defaults to 'like').
// ----------------------------------------------------
const REACTION_META: Record<ReactionType, { Icon: LucideIcon; labelAr: string; labelEn: string; activeClasses: string }> = {
  like:  { Icon: ThumbsUp, labelAr: 'إعجاب',       labelEn: 'Like',  activeClasses: 'bg-[#2AC3BB]/10 dark:bg-[#2AC3BB]/15 border-[#2AC3BB]/40 dark:border-[#2AC3BB]/30 text-[#007472] dark:text-[#2AC3BB]' },
  love:  { Icon: Heart,    labelAr: 'حب',          labelEn: 'Love',  activeClasses: 'bg-[#EE8361]/10 dark:bg-[#EE8361]/15 border-[#EE8361]/40 dark:border-[#EE8361]/30 text-[#EE8361]' },
  laugh: { Icon: Laugh,    labelAr: 'ضحك',         labelEn: 'Haha',  activeClasses: 'bg-[#FBDFC7]/40 dark:bg-[#FBDFC7]/15 border-[#FBDFC7] dark:border-[#FBDFC7]/40 text-[#007472] dark:text-[#FBDFC7]' },
  wow:   { Icon: SmilePlus,labelAr: 'إعجاب شديد',   labelEn: 'Wow',   activeClasses: 'bg-[#2AC3BB]/10 dark:bg-[#2AC3BB]/15 border-[#2AC3BB]/40 dark:border-[#2AC3BB]/30 text-[#007472] dark:text-[#2AC3BB]' },
  sad:   { Icon: Frown,    labelAr: 'حزن',          labelEn: 'Sad',   activeClasses: 'bg-[#007472]/10 dark:bg-[#007472]/25 border-[#007472]/30 dark:border-[#007472]/40 text-[#007472] dark:text-[#8BAEAD]' },
  fire:  { Icon: Flame,    labelAr: 'نار',          labelEn: 'Fire',  activeClasses: 'bg-[#EE8361]/15 dark:bg-[#EE8361]/20 border-[#EE8361]/50 dark:border-[#EE8361]/40 text-[#EE8361]' },
};
const REACTION_ORDER: ReactionType[] = ['like', 'love', 'laugh', 'wow', 'sad', 'fire'];

function ReactionButton({ post, isAr, onReact }: {
  post: CommunityPost;
  isAr: boolean;
  onReact: (reaction: ReactionType, e: React.MouseEvent) => void;
}) {
  const [showPicker, setShowPicker] = useState(false);
  const pickerRef = useRef<HTMLDivElement>(null);
  const longPressTimer = useRef<number | null>(null);

  useEffect(() => {
    if (showPicker && pickerRef.current) {
      gsap.fromTo(pickerRef.current.children,
        { scale: 0, y: 8, opacity: 0 },
        { scale: 1, y: 0, opacity: 1, duration: 0.25, stagger: 0.03, ease: 'back.out(2.5)' }
      );
    }
  }, [showPicker]);

  const counts = post.reactions || {};
  const total = Object.values(counts).reduce((sum, n) => sum + (n || 0), 0) || post.likes || 0;
  const topReactions = REACTION_ORDER.filter(r => (counts[r] || 0) > 0)
    .sort((a, b) => (counts[b] || 0) - (counts[a] || 0))
    .slice(0, 3);
  const myReaction = post.myReaction;
  const buttonMeta = myReaction ? REACTION_META[myReaction] : null;

  const startLongPress = () => {
    longPressTimer.current = window.setTimeout(() => setShowPicker(true), 400);
  };
  const cancelLongPress = () => {
    if (longPressTimer.current) window.clearTimeout(longPressTimer.current);
  };

  return (
    <div
      className="relative"
      onMouseEnter={() => setShowPicker(true)}
      onMouseLeave={() => setShowPicker(false)}
      onTouchStart={startLongPress}
      onTouchEnd={cancelLongPress}
    >
      {showPicker && (
        <div
          ref={pickerRef}
          className="absolute bottom-full mb-2 flex max-w-[min(90vw,260px)] flex-wrap items-center justify-center gap-1 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-700 rounded-2xl px-2 py-1.5 shadow-xl z-20"
          style={{ [isAr ? 'right' : 'left']: 0 }}
          onMouseLeave={() => setShowPicker(false)}
        >
          {REACTION_ORDER.map((r) => (
            <button
              key={r}
              type="button"
              title={isAr ? REACTION_META[r].labelAr : REACTION_META[r].labelEn}
              onClick={(e) => { onReact(r, e); setShowPicker(false); }}
              className="flex h-8 w-8 items-center justify-center rounded-full hover:scale-125 hover:-translate-y-1 transition-transform cursor-pointer text-[#007472] dark:text-[#2AC3BB]"
            >
              {(() => { const Icon = REACTION_META[r].Icon; return <Icon className="h-5 w-5" aria-hidden="true" />; })()}
            </button>
          ))}
        </div>
      )}

      <div className="flex flex-wrap items-center gap-1.5">
        <button
          type="button"
          onClick={(e) => onReact(myReaction || 'like', e)}
          className={`inline-flex items-center gap-1.5 whitespace-nowrap rounded-lg border px-2.5 py-1.5 text-xs font-semibold transition-all cursor-pointer ${
            buttonMeta
              ? buttonMeta.activeClasses
              : 'bg-slate-50 dark:bg-slate-800/70 border-slate-200 dark:border-slate-700 text-slate-700 dark:text-slate-300 hover:text-primary dark:hover:text-white hover:border-primary/40'
          }`}
          title={isAr ? 'إضافة إعجاب' : 'Add like'}
        >
          {buttonMeta ? <buttonMeta.Icon className="h-3.5 w-3.5 shrink-0" aria-hidden="true" /> : <ThumbsUp className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />}
          <span>{isAr ? 'تفاعل' : 'React'}</span>
          <span className="min-w-4 text-center">{total}</span>
        </button>
        {REACTION_ORDER.map((r) => {
          const count = counts[r] || 0;
          const meta = REACTION_META[r];
          const isActive = myReaction === r;
          return (
            <button
              key={r}
              type="button"
              onClick={(e) => onReact(r, e)}
              title={isAr ? meta.labelAr : meta.labelEn}
              className={`inline-flex items-center gap-1 rounded-lg border px-2 py-1.5 text-xs font-semibold transition-all cursor-pointer ${
                isActive
                  ? meta.activeClasses
                  : 'bg-slate-50/90 dark:bg-slate-900/70 border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300 hover:border-slate-400 dark:hover:border-slate-500 hover:bg-white dark:hover:bg-slate-800'
              }`}
            >
              <meta.Icon className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
              <span className="tabular-nums">{count}</span>
            </button>
          );
        })}
      </div>
    </div>
  );
}

export function CommunitySection({ lang, userId, userName, userEmail, userRole, isGuest = false, isAdmin: isAdminProp }: { lang: 'ar' | 'en', userId: string, userName: string, userEmail?: string, userRole?: string, isGuest?: boolean, isAdmin?: boolean }) {
  const [posts, setPosts] = useState<CommunityPost[]>([]);
  const postsRef = useRef<CommunityPost[]>([]);
  const [inputText, setInputText] = useState('');
  const [isPublishing, setIsPublishing] = useState(false);
  const [currentUserProfile, setCurrentUserProfile] = useState<{ badgeTier?: BadgeTier; nameColor?: NameColorKey } | null>(null);
  const isAr = lang === 'ar';

  const [selectedPostForInsights, setSelectedPostForInsights] = useState<CommunityPost | null>(null);
  const [isInsightsOpen, setIsInsightsOpen] = useState(false);
  const loadRequestRef = useRef(0);
  const pendingReactionIds = useRef<Set<string>>(new Set());
  // «عرض المزيد» state: whether an older page exists, and whether one is
  // already on its way. The ref mirrors hasMore for the poll, which must
  // not resurrect the button after the last page landed.
  const [postsHasMore, setPostsHasMore] = useState(false);
  const postsHasMoreRef = useRef(false);
  const [loadingMorePosts, setLoadingMorePosts] = useState(false);

  const handleOpenInsights = (post: CommunityPost) => {
    const isAdmin = isAdminProp === true;
    if (!isAdmin) {
      showAppMessage(isAr ? 'عذراً، هذه الإحصائيات التفصيلية للمشاهدات متاحة فقط للمشرف الإداري.' : 'Sorry, detailed viewer insights are only available to admins.');
      return;
    }
    setSelectedPostForInsights(post);
    setIsInsightsOpen(true);
  };

  const [activeSubTab, setActiveSubTab] = useState<'discussions' | 'solvers'>(
    () => (readUrlParam('communityView') === 'solvers' ? 'solvers' : 'discussions')
  );

  // The sub-tab rides in the address bar so a reload comes back to the same view.
  // The first render is skipped: writing on mount would notify the router and
  // remount this tab, which is the trap the explore filters fell into.
  const communityUrlArmed = useRef(false);
  useEffect(() => {
    if (!communityUrlArmed.current) {
      communityUrlArmed.current = true;
      return;
    }
    writeUrlParam('communityView', activeSubTab === 'solvers' ? 'solvers' : null);
  }, [activeSubTab]);
  const [recentSolvers, setRecentSolvers] = useState<QuizCompletion[]>([]);
  const [loadingSolvers, setLoadingSolvers] = useState(false);

  useEffect(() => {
    if (activeSubTab !== 'solvers') return;
    async function loadSolvers() {
      setLoadingSolvers(true);
      try {
        const data = await getRecentCompletions(40);
        setRecentSolvers(data || []);
      } catch (err) {
        console.warn('Failed to load recent solvers in community:', err);
      } finally {
        setLoadingSolvers(false);
      }
    }
    loadSolvers();
  }, [activeSubTab]);

  // Load current user profile for badges attachment
  useEffect(() => {
    if (!userId) return;
    async function fetchUserBadge() {
      try {
        const stats = await getUserProfileStats(userId);
        if (stats) {
          setCurrentUserProfile({
            badgeTier: stats.badgeTier || 'none',
            nameColor: stats.nameColor || 'default'
          });
        }
      } catch (e) {
        console.warn('Failed to load user badges for posts:', e);
      }
    }
    fetchUserBadge();
  }, [userId]);

  // Retrieve community posts
  useEffect(() => {
    async function loadPosts() {
      const requestId = ++loadRequestRef.current;
      try {
        const fetched = await getCommunityPosts();
        const ids = (fetched || []).map((p: any) => p.id);
        const reactionsMap = await getReactionsForPosts(ids, userId);
        if (requestId !== loadRequestRef.current) return;
        const merged = (fetched || []).map((p: any) => {
          const local = postsRef.current.find(existing => existing.id === p.id);
          // Never let a polling response that started before a click overwrite
          // the optimistic/server-confirmed reaction currently on screen.
          return pendingReactionIds.current.has(p.id) && local
            ? local
            : {
                ...p,
                reactions: reactionsMap[p.id]?.counts || {},
                myReaction: reactionsMap[p.id]?.myReaction || null,
              };
        });
        // The poll refreshes the newest page; older pages the member
        // already opened through «عرض المزيد» stay below it instead of
        // being wiped every fifteen seconds.
        const fetchedIds = new Set(merged.map((post: any) => post.id));
        const oldestFetchedAt = merged.length ? merged[merged.length - 1].createdAt : null;
        const olderTail = oldestFetchedAt
          ? postsRef.current.filter(
              (post) => !fetchedIds.has(post.id) && post.createdAt < oldestFetchedAt,
            )
          : [];
        const next = [...merged, ...olderTail];
        setPosts(next);
        postsRef.current = next;
        if (olderTail.length === 0) {
          postsHasMoreRef.current = merged.length >= COMMUNITY_POSTS_PAGE_SIZE;
          setPostsHasMore(postsHasMoreRef.current);
        }
      } catch (error) {
        if (requestId === loadRequestRef.current) console.error('Failed to load community posts:', error);
      }
    }
    loadPosts();

    // Set polling interval for live update experience
    const interval = setInterval(loadPosts, 15000);
    return () => clearInterval(interval);
  }, [userId]);

  // The next older page, by cursor: everything before the oldest post on
  // screen. Appended with id-dedupe, so a post published mid-read can
  // never appear twice.
  const loadMorePosts = async () => {
    const oldest = postsRef.current[postsRef.current.length - 1];
    if (!oldest || loadingMorePosts) return;
    setLoadingMorePosts(true);
    try {
      const fetched = await getCommunityPosts(oldest.createdAt);
      const reactionsMap = await getReactionsForPosts(
        (fetched || []).map((post: any) => post.id),
        userId,
      );
      const knownIds = new Set(postsRef.current.map((post) => post.id));
      const appended = (fetched || [])
        .filter((post: any) => !knownIds.has(post.id))
        .map((post: any) => ({
          ...post,
          reactions: reactionsMap[post.id]?.counts || {},
          myReaction: reactionsMap[post.id]?.myReaction || null,
        }));
      const next = [...postsRef.current, ...appended];
      setPosts(next);
      postsRef.current = next;
      postsHasMoreRef.current = (fetched || []).length >= COMMUNITY_POSTS_PAGE_SIZE;
      setPostsHasMore(postsHasMoreRef.current);
    } catch (error) {
      console.error('Failed to load older community posts:', error);
    } finally {
      setLoadingMorePosts(false);
    }
  };

  const handlePublish = async () => {
    if (!inputText.trim() || isPublishing) return;
    if (isGuest) {
      showAppMessage(isAr ? 'سجل الدخول للاستمرار.' : 'Sign in to continue.');
      return;
    }
    setIsPublishing(true);
    playChimeSound('click');

    const authName = userName || (isAr ? 'طالب متميز' : 'Star Scholar');
    const bTier = currentUserProfile?.badgeTier || 'none';
    const bColor = currentUserProfile?.nameColor || 'default';

    try {
      const created = await createCommunityPost(
        inputText.trim(),
        userId || 'guest',
        authName,
        undefined,
        undefined,
        bTier,
        bColor
      );

      if (created) {
        setPosts(prev => [created, ...prev]);
        setInputText('');
      }


    } catch (e) {
      console.error('Failed to write community post:', e);
    } finally {
      setIsPublishing(false);
    }
  };

  const handleReact = async (postId: string, reaction: ReactionType, e: React.MouseEvent) => {
    e.stopPropagation();
    if (isGuest) {
      showAppMessage(isAr ? 'سجل الدخول للاستمرار.' : 'Sign in to continue.');
      return;
    }
    playChimeSound('click');

    const targetPost = postsRef.current.find(p => p.id === postId) || posts.find(p => p.id === postId);
    if (!targetPost) return;
    pendingReactionIds.current.add(postId);

    const prevReaction = targetPost.myReaction || null;
    const prevCounts = { ...(targetPost.reactions || {}) };
    const nextCounts = { ...prevCounts };
    let nextMyReaction: ReactionType | null = reaction;

    // Optimistic local update, mirroring the exact toggle/replace logic the
    // toggle_post_reaction() RPC performs server-side.
    if (prevReaction === reaction) {
      nextCounts[reaction] = Math.max(0, (nextCounts[reaction] || 1) - 1);
      nextMyReaction = null;
    } else {
      if (prevReaction) {
        nextCounts[prevReaction] = Math.max(0, (nextCounts[prevReaction] || 1) - 1);
      }
      nextCounts[reaction] = (nextCounts[reaction] || 0) + 1;
    }

    const nextTotal = Object.values(nextCounts).reduce((sum, n) => sum + (n || 0), 0);

    setPosts(prev => {
      const next = prev.map(p => p.id === postId
        ? { ...p, reactions: nextCounts, myReaction: nextMyReaction, likes: nextTotal }
        : p
      );
      postsRef.current = next;
      return next;
    });

    try {
      const result = await togglePostReaction(postId, reaction);
      setPosts(prev => {
        const next = prev.map(p => {
          if (p.id === postId) {
            const total = Object.values(result.counts).reduce((sum, n) => sum + (n || 0), 0);
            return { ...p, reactions: result.counts, myReaction: result.myReaction, likes: total };
          }
          return p;
        });
        postsRef.current = next;
        return next;
      });
      pendingReactionIds.current.delete(postId);
    } catch (err) {
      console.warn('Reaction update on server failed:', err);
      // Roll back the optimistic update on failure.
      setPosts(prev => {
        const next = prev.map(p => {
          if (p.id === postId) {
            const total = Object.values(prevCounts).reduce((sum, n) => sum + (n || 0), 0);
            return { ...p, reactions: prevCounts, myReaction: prevReaction, likes: total };
          }
          return p;
        });
        postsRef.current = next;
        return next;
      });
      pendingReactionIds.current.delete(postId);
    }
  };

  return (
    // pt-6: the panel clips at its top edge, and the heading sat flush against it, so the
    // tops of the Arabic letters and the hamza were cut off on a phone.
    <div className="space-y-6 pt-6" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div data-guide="community-head">
          <h2 className="text-2xl font-black font-display text-slate-800 dark:text-white">{isAr ? ' مجتمع الفضاء الأكاديمي' : 'Academic Community Hub'}</h2>
          <p className="text-xs text-slate-500 dark:text-slate-400 mt-1">{isAr ? 'تواصل وتفاعل مع المعلمين والطلاب وتعرف على المتفوقين وحلول الاختبارات لحظياً.' : 'Connect & interact with students and educators, view recent quiz solvers and high scores live.'}</p>
        </div>

        {/* Sub-Tabs switcher */}
        <div className="inline-flex p-1.5 rounded-2xl uipro-glass-panel bg-slate-100/80 dark:bg-slate-800/80 border border-slate-200/80 dark:border-slate-700/60 shrink-0 self-start sm:self-auto gap-1">
          <button
            type="button"
            onClick={() => setActiveSubTab('discussions')}
            className={`flex items-center gap-2 px-4 py-2 rounded-xl text-xs font-black transition-all cursor-pointer ${
              activeSubTab === 'discussions'
                ? 'bg-primary text-white shadow-md shadow-primary/25 scale-[1.02]'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white'
            }`}
          >
            <MessageSquare className="w-4 h-4" />
            <span>{isAr ? 'النقاشات والمنشورات' : 'Discussions'}</span>
          </button>
          <button
            type="button"
            onClick={() => setActiveSubTab('solvers')}
            className={`flex items-center gap-2 px-4 py-2 rounded-xl text-xs font-black transition-all cursor-pointer ${
              activeSubTab === 'solvers'
                ? 'bg-gradient-to-r from-amber-500 via-orange-500 to-amber-500 text-white shadow-md shadow-amber-500/25 scale-[1.02]'
                : 'text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white'
            }`}
          >
            <Trophy className="w-4 h-4 text-amber-300" />
            <span>{isAr ? 'سجل المتفوقين والحلول ' : 'Live Solvers '}</span>
          </button>
        </div>
      </div>

      {activeSubTab === 'solvers' ? (
        <div className="space-y-4">
          <div className="uipro-clay-card bg-gradient-to-r from-amber-500/10 via-orange-500/10 to-primary/10 border border-amber-500/20 rounded-3xl p-4 sm:p-5 flex items-center justify-between gap-4">
            <div className="flex items-center gap-3">
              <div className="w-10 h-10 rounded-2xl bg-amber-500/20 text-amber-500 flex items-center justify-center shrink-0">
                <Trophy className="w-5 h-5" />
              </div>
              <div>
                <h3 className="text-sm font-black text-slate-800 dark:text-white">
                  {isAr ? 'لوحة المتفوقين وأحدث المحاولات المكتملة' : 'Live Solvers & Hall of Fame'}
                </h3>
                <p className="text-xs text-slate-500 dark:text-slate-400">
                  {isAr ? 'يتم تحديث هذه القائمة فوراً عند انتهاء أي طالب أو زائر من حل اختبار على المنصة.' : 'Real-time record of all participants who completed quizzes on Quiz Space.'}
                </p>
              </div>
            </div>
            <button
              type="button"
              onClick={async () => {
                setLoadingSolvers(true);
                try {
                  const data = await getRecentCompletions(40);
                  setRecentSolvers(data || []);
                } finally {
                  setLoadingSolvers(false);
                }
              }}
              className="uipro-pill-badge text-xs font-bold text-amber-600 dark:text-amber-400 border border-amber-500/30 bg-amber-500/10 cursor-pointer shrink-0"
            >
              {isAr ? 'تحديث ' : 'Refresh '}
            </button>
          </div>

          {loadingSolvers ? (
            <div className="py-16 text-center text-slate-500 space-y-2">
              <div className="inline-block animate-spin text-amber-500"><Trophy className="w-6 h-6" /></div>
              <p className="text-xs font-bold">{isAr ? 'جاري تحميل سجل المتفوقين...' : 'Loading solvers...'}</p>
            </div>
          ) : recentSolvers.length === 0 ? (
            <div className="uipro-clay-card rounded-3xl p-10 text-center space-y-3">
              <Trophy className="w-10 h-10 text-slate-400 mx-auto" />
              <p className="text-sm font-bold text-slate-700 dark:text-slate-300">
                {isAr ? 'لا توجد محاولات مكتملة مسجلة بعد' : 'No recorded completions yet'}
              </p>
              <p className="text-xs text-slate-500 max-w-sm mx-auto">
                {isAr ? 'كن الأول في حل أي اختبار وستظهر نتيجتك فوراً في هذه اللوحة أمام كل رواد المجتمع!' : 'Be the first to solve a quiz and your score will appear here for all community members!'}
              </p>
            </div>
          ) : (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              {recentSolvers.map((solver, index) => {
                const isPerfect = solver.totalQuestions > 0 && solver.score === solver.totalQuestions;
                const percentage = solver.totalQuestions > 0 ? Math.round((solver.score / solver.totalQuestions) * 100) : 0;
                return (
                  <div
                    key={solver.id || `${solver.takerId}-${index}`}
                    className="uipro-clay-card p-4 rounded-2xl flex items-center justify-between gap-3 text-right"
                  >
                    <div className="flex items-center gap-3 min-w-0">
                      <div className={`w-9 h-9 rounded-xl flex items-center justify-center font-black text-xs shrink-0 ${
                        index === 0
                          ? 'bg-amber-400 text-white shadow-md'
                          : index === 1
                          ? 'bg-slate-300 dark:bg-slate-700 text-slate-800 dark:text-slate-200'
                          : index === 2
                          ? 'bg-amber-700 text-white'
                          : 'bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400'
                      }`}>
                        {index < 3 ? '' : `#${index + 1}`}
                      </div>
                      <div className="min-w-0">
                        <div className="flex items-center gap-1.5 flex-wrap">
                          <p className="font-black text-xs text-slate-800 dark:text-slate-100 truncate">
                            {solver.takerName || (isAr ? 'طالب متميز' : 'Student')}
                          </p>
                          {isPerfect && (
                            <span className="text-xs px-1.5 py-0.5 rounded-md bg-amber-500/15 text-amber-600 dark:text-amber-300 font-black">
                              {isAr ? 'علامة كاملة ' : 'Perfect '}
                            </span>
                          )}
                        </div>
                        <p className="text-xs text-slate-500 dark:text-slate-400 truncate mt-0.5" title={solver.quizTitle}>
                          {isAr ? 'حل: ' : 'Solved: '}<span className="font-bold text-slate-700 dark:text-slate-300">{solver.quizTitle || (isAr ? 'اختبار' : 'Quiz')}</span>
                        </p>
                        <p className="text-xs text-slate-400 dark:text-slate-500 mt-0.5">
                          {solver.createdAt ? new Date(solver.createdAt).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-US') : ''}
                        </p>
                      </div>
                    </div>

                    <div className="flex flex-col items-end gap-1.5 shrink-0">
                      <span className={`px-2.5 py-1 rounded-xl text-xs font-black ${
                        isPerfect
                          ? 'bg-emerald-500/15 text-emerald-600 dark:text-emerald-400'
                          : percentage >= 70
                          ? 'bg-primary/15 text-primary'
                          : 'bg-slate-200 dark:bg-slate-800 text-slate-700 dark:text-slate-300'
                      }`}>
                        <span dir="ltr">{solver.score} / {solver.totalQuestions}</span> ({percentage}%)
                      </span>
                      {solver.quizId && (
                        <a
                          href={`/quiz/${solver.quizId}`}
                          className="text-xs font-bold text-primary hover:underline"
                        >
                          {isAr ? 'خوض الاختبار ' : 'Try Quiz '}
                        </a>
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      ) : (
        <>
          {/* Publish Feed Form */}
          {userId && (
            <div className="uipro-clay-card p-5 space-y-4 rounded-3xl relative overflow-hidden">
              <textarea
                data-guide="community-composer"
                rows={3}
                value={inputText}
                onChange={(e) => setInputText(e.target.value)}
                placeholder={isAr ? 'شارك رأيك في الموقع، أسئلتك، أو تجربتك هنا...' : 'Share your opinion about the site, questions or experience...'}
                className="w-full bg-slate-50/80 dark:bg-slate-800/80 border border-slate-200 dark:border-slate-700/60 rounded-2xl p-4 text-sm text-slate-800 dark:text-slate-100 outline-none focus:border-primary focus:ring-2 focus:ring-primary/20 transition-all text-right resize-none font-medium"
                style={{ direction: isAr ? 'rtl' : 'ltr', textAlign: isAr ? 'right' : 'left' }}
              />
              <div className="flex items-center justify-between">
                <p className="min-w-0 text-xs text-slate-500 dark:text-slate-400 font-bold flex items-center gap-1.5">
                  <Globe className="w-3.5 h-3.5 text-[#2AC3BB]" />
                  <span>{isAr ? 'منشورك سيظهر لجميع أعضاء مجتمع الفضاء الأكاديمي.' : 'Your post will be visible to all academic community members.'}</span>
                </p>
                <button
                  onClick={handlePublish}
                  disabled={!inputText.trim() || isPublishing}
                  className="uipro-btn-tactile shrink-0 whitespace-nowrap px-5 py-2.5 rounded-xl bg-primary hover:bg-primary-hover text-white text-xs font-black shadow-lg shadow-primary/20 flex items-center gap-2 cursor-pointer disabled:opacity-50"
                >
                  <span>{isAr ? 'نشر الآن ' : 'Post Now '}</span>
                  <Send className="w-3.5 h-3.5" />
                </button>
              </div>
            </div>
          )}

          {/* Discussion List */}
          <div className="space-y-4">
            {posts.length === 0 ? (
              <div className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800/80 rounded-3xl p-8 text-center space-y-4 shadow-sm">
                <div className="w-16 h-16 bg-primary/10 rounded-full flex items-center justify-center mx-auto text-primary">
                  <MessageSquare className="w-8 h-8" />
                </div>
                <div className="space-y-1.5">
                  <h3 className="text-sm font-bold text-slate-800 dark:text-white">
                    {isAr ? 'لا توجد منشورات حتى الآن' : 'No posts yet'}
                  </h3>
                  <p className="text-xs text-slate-500 dark:text-slate-400 max-w-sm mx-auto leading-relaxed">
                    {isAr
                      ? 'المجتمع فارغ حالياً من المنشورات الاصطناعية! شارك أفكارك، تجاربك، أو استفساراتك لتكون أول من يكتب هنا '
                      : 'The community has no artificial posts! Be the first to share your thoughts, questions, or quiz scores live '}
                  </p>
                </div>
              </div>
            ) : (
              posts.filter(post => String(post.text || '').trim()).map(post => {
                const isAdmin = isAdminProp === true;
                const isSuperAdmin = userId === COSMO_ADMIN_UID;
                const isOwner = post.authorId === userId;
                const withinEditWindow = Date.now() - new Date(post.createdAt).getTime() <= 2 * 60 * 1000;
                const canModerate = isAdmin || isSuperAdmin;
                return (
                  <CommunityPostCard
                    key={post.id}
                    post={post}
                    userId={userId}
                    userName={userName}
                    userEmail={userEmail}
                    isAdmin={canModerate}
                    isAr={isAr}
                    handleReact={handleReact}
                    canEdit={canModerate || (isOwner && withinEditWindow)}
                    canDelete={canModerate || (isOwner && withinEditWindow)}
                    onEdit={async (postId, text) => {
                      try {
                        const updated = await updateCommunityPost(postId, text);
                        setPosts(prev => {
                          const next = prev.map(item => item.id === postId ? { ...item, ...updated } : item);
                          postsRef.current = next;
                          return next;
                        });
                      } catch (err) {
                        console.error('Failed to edit community post:', err);
                        showAppMessage(isAr ? 'تعذر تعديل المنشور. ربما انتهت نافذة الدقيقتين.' : 'The post could not be edited. The two-minute window may have expired.');
                        throw err;
                      }
                    }}
                    onDelete={async (postId) => {
                      if (window.confirm(isAr ? 'هل أنت متأكد من حذف هذا المنشور؟' : 'Are you sure you want to delete this post?')) {
                        try {
                        await deleteCommunityPost(postId);
                        setPosts(prev => {
                          const next = prev.filter(p => p.id !== postId);
                          postsRef.current = next;
                          return next;
                        });
                        showToast('success', isAr ? 'تم حذف المنشور.' : 'Post deleted.');
                      } catch (err) {
                        console.error('Failed to delete post on server:', err);
                        showToast('error', isAr ? 'تعذر حذف المنشور. تحقق من الصلاحية أو نافذة الدقيقتين.' : 'The post could not be deleted. Check your permission or the two-minute window.');
                        }
                      }
                    }}
                    onOpenInsights={handleOpenInsights}
                    onViewRecorded={(postId, viewsCount) => {
                      setPosts(prev => prev.map(item => item.id === postId ? { ...item, viewsCount } : item));
                      setSelectedPostForInsights(prev => prev?.id === postId ? { ...prev, viewsCount } : prev);
                    }}
                  />
                );
              })
            )}
            {posts.length > 0 && (
              <ShowMoreButton
                isAr={isAr}
                hasMore={postsHasMore}
                loading={loadingMorePosts}
                onClick={loadMorePosts}
                endLabel={isAr ? 'وصلت لآخر المنشورات' : 'You reached the oldest posts'}
              />
            )}
          </div>
        </>
      )}

      {/* Viewer Insights Modal */}

        {isInsightsOpen && selectedPostForInsights && (
          <div className="fixed inset-0 bg-slate-950/60 backdrop-blur-xs z-[9999] flex items-center justify-center p-4">
            <div



              className="bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 rounded-3xl w-full max-w-md overflow-hidden shadow-2xl"
            >
              {/* Modal Header */}
              <div className="p-5 border-b border-slate-100 dark:border-slate-800 flex items-center justify-between" dir={isAr ? 'rtl' : 'ltr'}>
                <div className="flex items-center gap-2">
                  <Eye className="w-5 h-5 text-[#b175ff] animate-pulse" />
                  <h3 className="font-display font-black text-sm text-slate-800 dark:text-white">
                    {isAr ? 'تفاصيل وإحصائيات المشاهدات ' : 'Detailed Message Viewers '}
                  </h3>
                </div>
                <button
                  onClick={() => setIsInsightsOpen(false)}
                  className="p-1.5 rounded-xl hover:bg-slate-100 dark:hover:bg-slate-800 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 cursor-pointer"
                >
                  <X className="w-4 h-4" />
                </button>
              </div>

              {/* Modal Content */}
              <div className="p-5 max-h-[350px] overflow-y-auto space-y-3.5" dir={isAr ? 'rtl' : 'ltr'}>
                <p className="text-xs text-slate-400 dark:text-slate-500 font-extrabold tracking-wide uppercase">
                  {isAr ? `إجمالي المشاهدات الفريدة: ${selectedPostForInsights.viewsCount || 0}` : `Total Unique Viewers: ${selectedPostForInsights.viewsCount || 0}`}
                </p>

                {(!selectedPostForInsights.viewers || selectedPostForInsights.viewers.length === 0) ? (
                  <div className="p-6 text-center text-xs text-slate-400 font-semibold bg-slate-50 dark:bg-slate-950/20 rounded-2xl">
                    {isAr ? 'لا توجد مشاهدات مسجلة لهذا المنشور بعد.' : 'No recorded views for this post yet.'}
                  </div>
                ) : (
                  <div className="space-y-2.5">
                    {selectedPostForInsights.viewers.map((viewer: any, idx: number) => {
                      const timeStr = new Date(viewer.createdAt).toLocaleTimeString(isAr ? 'ar-EG-u-nu-latn' : 'en-US', { hour: '2-digit', minute: '2-digit' });
                      const dateStr = new Date(viewer.createdAt).toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US', { month: 'short', day: 'numeric' });
                      return (
                        <div
                           key={viewer.userId || idx}
                          className="flex items-center justify-between p-3 rounded-2xl bg-slate-50 dark:bg-slate-950/20 border border-slate-100 dark:border-slate-800/60"
                        >
                          <div className="flex items-center gap-3">
                            <div className="w-9 h-9 rounded-full bg-gradient-to-tr from-violet-500 to-indigo-600 flex items-center justify-center text-xs font-black text-white border-2 border-[#b175ff]/30 shadow-xs">
                              {viewer.userName ? viewer.userName.substring(0, 1) : ''}
                            </div>
                            <span className="text-xs font-extrabold text-slate-800 dark:text-slate-200">
                              {viewer.userName}
                            </span>
                          </div>
                          <span className="text-xs text-slate-400 dark:text-slate-500 font-mono font-semibold">
                            {dateStr} - {timeStr}
                          </span>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>

              {/* Modal Footer */}
              <div className="p-4 bg-slate-50 dark:bg-slate-950/20 border-t border-slate-100 dark:border-slate-800 flex justify-end">
                <button
                  onClick={() => setIsInsightsOpen(false)}
                  className="px-4 py-2 bg-slate-200 dark:bg-slate-800 hover:bg-slate-300 dark:hover:bg-slate-700 text-slate-700 dark:text-slate-300 rounded-xl font-bold text-xs cursor-pointer"
                >
                  {isAr ? 'إغلاق' : 'Close'}
                </button>
              </div>
            </div>
          </div>
        )}

    </div>
  );
}

// ----------------------------------------------------
// BOOKMARKS SECTION
// ----------------------------------------------------
export function BookmarksSection({ quizzes, onStartQuiz, lang, onViewProfile, userId }: { quizzes: Quiz[], onStartQuiz: (id: string) => void, lang: 'ar' | 'en', onViewProfile?: (creatorId: string) => void, userId: string }) {
  const [bookmarkedIds, setBookmarkedIds] = useState<string[]>([]);
  const isAr = lang === 'ar';

  useEffect(() => {
    if (!userId) { setBookmarkedIds([]); return; }
    getBookmarkedQuizIds(userId).then(setBookmarkedIds).catch(() => setBookmarkedIds([]));
  }, [userId]);

  const toggleBookmark = async (id: string, e: React.MouseEvent) => {
    e.stopPropagation();
    playChimeSound('click');
    if (!userId) return;
    const isBookmarked = bookmarkedIds.includes(id);
    const updated = isBookmarked ? bookmarkedIds.filter(bId => bId !== id) : [...bookmarkedIds, id];
    setBookmarkedIds(updated); // optimistic
    try {
      if (isBookmarked) {
        await removeBookmark(userId, id);
      } else {
        await addBookmark(userId, id);
      }
    } catch (err) {
      console.error('Failed to sync bookmark:', err);
      setBookmarkedIds(bookmarkedIds); // revert on failure
    }
  };

  const savedQuizzes = quizzes.filter(q => bookmarkedIds.includes(q.id));

  return (
    // pt-6: same clip as the community heading - the first line sat flush against the panel's top edge.
    <div className="space-y-6 px-4 sm:px-0 pt-6" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div data-guide="bookmarks-head" className="min-w-0 max-w-full">
          <h2 className="text-2xl font-black font-display text-slate-800 dark:text-white flex items-center gap-2">
            <Bookmark className="w-6 h-6 text-[#EE8361] fill-[#EE8361]/20" />
            <span>{isAr ? 'مسابقاتك المفضلة والمحفوظة' : 'My Pinned Bookmarks'}</span>
          </h2>
          <p className="text-sm leading-relaxed text-slate-500 dark:text-slate-400 mt-1 break-words ps-1">
            {isAr ? 'سرعة الوصول للاختبارات التي تود تكرار حلها ومراجعة أسئلتها الصعبة.' : 'Fast-track your access to planetary examinations you wish to repeat or memorize.'}
          </p>
        </div>
        {savedQuizzes.length > 0 && (
          <div className="uipro-pill-badge bg-primary/10 text-primary border-primary/20 text-xs px-3.5 py-1.5 self-start sm:self-auto font-black">
            <span className="inline-flex items-center gap-1.5"><Gem className="w-3.5 h-3.5 text-[#EE8361]" /> {savedQuizzes.length} {isAr ? 'اختبار محفوظ' : 'Saved Quizzes'}</span>
          </div>
        )}
      </div>

      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
        {savedQuizzes.map(quiz => (
          <InteractiveQuizCard
            key={quiz.id}
            quiz={quiz}
            lang={lang}
            onStartQuiz={onStartQuiz}
            onViewProfile={onViewProfile}
            currentUserId={userId}
          />
        ))}

        {savedQuizzes.length === 0 && (
          <div className="col-span-full py-16 uipro-clay-card border-dashed border-2 border-slate-200 dark:border-slate-800 rounded-[32px] text-center space-y-4 max-w-lg mx-auto w-full p-8">
            <div className="w-16 h-16 mx-auto rounded-2xl bg-gradient-to-br from-[#007472]/15 via-[#2AC3BB]/20 to-[#EE8361]/15 border border-[#EE8361]/30 flex items-center justify-center text-[#EE8361] shadow-inner">
              <Bookmark className="w-8 h-8 fill-[#EE8361]/20 text-[#EE8361]" />
            </div>
            <h4 className="font-display font-black text-base text-slate-800 dark:text-white">
              {isAr ? 'قائمتك المفضلة خالية تماماً' : 'No Bookmarked Quizzes'}
            </h4>
            <p className="text-xs text-slate-500 dark:text-slate-400 leading-relaxed max-w-sm mx-auto">
              {isAr
                ? 'اضغط على زر الإشارة المرجعية أو النجمة ببطاقة أي اختبار في صفحة الاستكشاف أو الرئيسية لحفظه هنا والرجوع إليه لاحقاً.'
                : 'Click the star or bookmark icon on any quiz card across explore or catalogue to pin it here for quick access anytime.'}
            </p>
          </div>
        )}
      </div>
    </div>
  );
}

// ----------------------------------------------------
// ACHIEVEMENTS / REWARDS SECTION
// ----------------------------------------------------
export function AchievementsSection({ lang, completions, quizzes, userId, isPremium, playerStats = null }: { lang: 'ar' | 'en', completions: QuizCompletion[], quizzes: Quiz[], userId: string, isPremium: boolean, playerStats?: PlayerStats | null }) {
  const isAr = lang === 'ar';
  const hasPrem = isPremium;

  // Compute Achievements stats. The counts and the XP below come from the canonical player stats,
  // so a badge list can never add up to a different XP total than the profile or the board.
  const totalSolved = playerStats?.solved ?? completions.length;
  const totalCreations = quizzes.filter(q => q.creatorId === userId).length;
  // `score` is a count of correct answers, not a percentage: printing it with a % sign is why this
  // card read 7% for a member who had just scored 58% on a twelve-question quiz. The best score is
  // the number Analytics shows for the same member - the best attempt's percentage, or the server's
  // own best when the rows in hand are one page of a longer history - and a dash when neither can
  // answer, never a zero.
  const bestPercentFromRows = completions.reduce((max, completion) => {
    if (!(completion.totalQuestions > 0)) return max;
    const percent = Math.round((completion.score / completion.totalQuestions) * 100);
    return percent > max ? percent : max;
  }, Number.NEGATIVE_INFINITY);
  const serverBest = playerStats && Number.isFinite(Number(playerStats.best)) && Number(playerStats.best) > 0
    ? Number(playerStats.best)
    : null;
  const maxScore: number | null = Number.isFinite(bestPercentFromRows) ? bestPercentFromRows : serverBest;
  // The card used to print a made-up "speed" (attempts x3, capped at 100). A member's own record
  // may not carry an invented number: this is the count of perfect attempts, which is real.
  const perfectAttempts = playerStats?.perfect
    ?? completions.filter(c => c.totalQuestions > 0 && c.score >= c.totalQuestions).length;

  const achievementsList = [
    {
      id: 'ac1',
      titleAr: 'أول الغيث ',
      titleEn: 'First Cosmo AI ',
      descAr: 'قم بإنهاء وحل مسابقة واحدة بالكامل لتسجيل علامتك بقاعدة البيانات.',
      descEn: 'Solve and fully submit your first interactive exam score globally.',
      unlocked: totalSolved >= 1,
      rewardText: '50 XP',
      img: '/badges/badge-ac1.webp',
      video: '/badges/badge-ac1.webm'
    },
    {
      id: 'ac2',
      titleAr: 'الدرجة الكاملة ',
      titleEn: 'Master of Truth ',
      descAr: 'سجل درجة كاملة بنسبة 100% في أي اختبار تفاعلي متاح بالكتالوج.',
      descEn: 'Score a perfect 100% correct answer strike on any active quiz.',
      unlocked: (maxScore ?? 0) >= 100,
      rewardText: '150 XP',
      img: '/badges/badge-ac2.webp',
      video: '/badges/badge-ac2.webm'
    },
    {
      id: 'ac3',
      titleAr: 'المهندس الـصانع ',
      titleEn: 'Grand Architect ',
      descAr: 'قم بتصميم وإنتاج أول اختبار تفاعلي مخصص يدوياً أو بالذكاء الاصطناعي.',
      descEn: 'Create & publish at least one public high-fidelity quiz.',
      unlocked: totalCreations >= 1,
      rewardText: '100 XP',
      img: '/badges/badge-ac3.webp',
      video: '/badges/badge-ac3.webm'
    },
    {
      id: 'ac4',
      titleAr: 'كاسر حواجز الوقت ',
      titleEn: 'Superluminal Solver ',
      descAr: 'حل أي اختبار وحافظ على هدوء الشفق في وقت قياسي جداً للسرعة.',
      descEn: 'Complete any selected exam within the optimal speed records.',
      unlocked: totalSolved >= 3,
      rewardText: '80 XP',
      img: '/badges/badge-ac4.webp',
      video: '/badges/badge-ac4.webm'
    },
    {
      id: 'ac5',
      titleAr: 'التاج الذهبي المعتمد ',
      titleEn: 'Imperial Crown Member ',
      descAr: 'ترقية وتفعيل حسابك للباقة الذهبية للوصول لإنشاء غير محدود للطلاب.',
      descEn: 'Unlock full-spectrum educator superpowers by activating your VIP token.',
      unlocked: hasPrem,
      rewardText: '250 XP',
      img: '/badges/badge-ac5.webp',
      video: '/badges/badge-ac5.webm'
    }
  ];

  const [celebrationMedal, setCelebrationMedal] = useState<any | null>(null);

  // Level and XP are the same 1-100 progression every other screen shows. A badge's reward text
  // is a description of what it is worth, not a second XP ledger.
  const totalXp = playerStats?.xp ?? 0;
  const levelInfo = playerStats?.levelInfo;
  const level = playerStats?.level ?? 1;
  const LEVEL_STEP = levelInfo?.xpRequiredForNext || 500;
  const xpIntoLevel = levelInfo?.xpInLevel ?? 0;

  // Stagger animation definitions
  const containerVariants = {
    hidden: { opacity: 0 },
    show: {
      opacity: 1,
      transition: {
        staggerChildren: 0.12,
        delayChildren: 0.05
      }
    }
  };

  const itemVariants = {
    hidden: { y: 20, opacity: 0, scale: 0.96 },
    show: {
      y: 0,
      opacity: 1,
      scale: 1,
      transition: { type: "spring", stiffness: 120, damping: 15 }
    }
  };

  const triggerCelebration = (item: any) => {
    setCelebrationMedal(item);
    playChimeSound('completion');
  };

  return (
    // pt-6: same clip as the community heading - the first line sat flush against the panel's top edge.
    <div className="space-y-6 pt-6" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div data-guide="achievements-head">
          <h2 className="text-2xl font-black font-display text-slate-900 dark:text-white flex items-center gap-2">
            <Award className="w-6 h-6 text-amber-500 fill-amber-500/20" />
            <span>{isAr ? 'شارات التوثيق المستحقة' : 'My Accomplishments & Trophies'}</span>
          </h2>
          <p className="text-xs text-slate-400 mt-1">
            {isAr ? 'احصد نقاط المعرفة (XP) وافتح بطاقات الإنجاز لتتوج بلقب بروفيسور الفضاء.' : 'Compile academic XP points, unlock custom status cards & raise your rank to space professor.'}
          </p>
        </div>

      </div>

      {/* Interactive Suggestion Ticker */}
      <div className="uipro-glass-panel bg-gradient-to-r from-teal-500/10 via-amber-500/10 to-transparent border border-teal-500/25 rounded-2xl p-4 flex flex-col sm:flex-row items-center justify-between gap-3 text-xs">
        <div className="flex items-center gap-2.5">
          <Gem className="w-5 h-5 text-[#2AC3BB] animate-bounce shrink-0" />
          <span className="text-slate-700 dark:text-slate-300 font-extrabold leading-relaxed">
            {isAr ? 'تم دمج حركات غامرة مستقلة! اضغط على أي بطاقة شارة بالأسفل لتجربة لوحة الاحتفال ثلاثية الأبعاد.' : 'Immersive motion integrated! Click any badge below to launch details and celebratory playback.'}
          </span>
        </div>
      </div>

      {/* Visual Stats Row with Scale-in Animations */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        {[
          { label: isAr ? 'نقاط الخبرة (XP)' : 'Knowledge XP', val: `${totalXp.toLocaleString('en-US')} XP`, color: 'text-amber-500 dark:text-amber-400', icon: Gem },
          { label: isAr ? 'أعلى علامة مسجلة' : 'Best score', val: maxScore === null ? '—' : `${maxScore}%`, color: 'text-[#2AC3BB] dark:text-[#2AC3BB]', icon: Trophy },
          { label: isAr ? 'محاولات كاملة' : 'Perfect attempts', val: `${perfectAttempts}`, color: 'text-emerald-500 dark:text-emerald-400', icon: Zap },
          { label: isAr ? 'الشارات المفتوحة' : 'Platinum Trophies', val: `${achievementsList.filter(a => a.unlocked).length} / ${achievementsList.length}`, color: 'text-amber-600 dark:text-amber-300', icon: Award }
        ].map((stat, sIdx) => {
          const StatIcon = stat.icon;
          return (
            <div
              key={sIdx}
              className="uipro-clay-card p-4.5 rounded-2xl text-right relative overflow-hidden"
            >
              <div className="flex items-center justify-between mb-1.5">
                <span className="text-xs text-slate-500 dark:text-slate-400 block uppercase font-bold">{stat.label}</span>
                <div className={`w-7 h-7 rounded-lg bg-slate-100 dark:bg-slate-800 flex items-center justify-center ${stat.color}`}>
                  <StatIcon className="w-3.5 h-3.5" />
                </div>
              </div>
              <span className={`text-xl font-black ${stat.color} block font-display tracking-tight`}>{stat.val}</span>
            </div>
          );
        })}
      </div>

      {/* Level ladder derived from XP */}
      <div className="uipro-clay-card p-4.5 rounded-2xl">
        <div className="flex items-center justify-between gap-3">
          <div className="flex items-center gap-3">
            <span className="w-10 h-10 rounded-xl bg-amber-400 text-[#14100c] flex items-center justify-center font-black text-base shrink-0">{level}</span>
            <div>
              <div className="text-xs font-black text-slate-700 dark:text-slate-200">{isAr ? 'المستوى الحالي' : 'Current Level'}</div>
              <div className="text-[11px] text-slate-500 dark:text-slate-400 font-semibold mt-0.5">
                {levelInfo?.isMaxLevel
                  ? (isAr ? 'وصلت للحد الأقصى (100)' : 'Max level reached (100)')
                  : (isAr
                      ? `${xpIntoLevel.toLocaleString('en-US')} / ${LEVEL_STEP.toLocaleString('en-US')} XP للمستوى ${level + 1}`
                      : `${xpIntoLevel.toLocaleString('en-US')} / ${LEVEL_STEP.toLocaleString('en-US')} XP to level ${level + 1}`)}
              </div>
            </div>
          </div>
          <span className="text-xs font-black text-amber-700 dark:text-amber-200 shrink-0">{totalXp.toLocaleString('en-US')} XP</span>
        </div>
        <div className="mt-3 h-2 rounded-full bg-slate-200 dark:bg-slate-800 overflow-hidden">
          <div className="h-full rounded-full bg-amber-400" style={{ width: `${Math.round((xpIntoLevel / LEVEL_STEP) * 100)}%` }} />
        </div>
      </div>

      {/* Achievements Cards list with Stagger Revealing */}
      <div className="space-y-4">
        {achievementsList.map(item => (
          <div
            key={item.id}
            onClick={() => triggerCelebration(item)}
            className={`uipro-clay-card p-5 rounded-3xl border text-right transition-all flex flex-col md:flex-row items-center justify-between gap-4 cursor-pointer relative overflow-hidden group ${
              item.unlocked
                ? 'bg-gradient-to-br from-teal-50/60 via-white to-amber-50/30 dark:from-[#072424] dark:via-[#031717] dark:to-[#072424] border-teal-200/70 dark:border-teal-500/25 shadow-md'
                : 'bg-slate-100/60 dark:bg-[#11131c]/40 border-slate-200 dark:border-slate-900/80 grayscale opacity-60'
            }`}
            dir={isAr ? 'rtl' : 'ltr'}
          >
            {/* Ambient hover glow ring */}
            <div className="absolute inset-0 bg-gradient-to-r from-primary/5 to-transparent opacity-0 group-hover:opacity-100 transition-opacity pointer-events-none" />

            <div className="flex items-center gap-4 text-right z-10">
              <div className="shrink-0 w-14 h-14 rounded-2xl border border-teal-500/20 bg-[#072424] shadow-sm flex items-center justify-center overflow-hidden">
                <img
                  src={item.img}
                  alt={isAr ? item.titleAr : item.titleEn}
                  width={40}
                  height={40}
                  loading="lazy"
                  decoding="async"
                  className="w-11 h-11 object-contain"
                />
              </div>
              <div className="space-y-1 block" style={{ textAlign: isAr ? 'right' : 'left' }}>
                <h4 className="font-display font-black text-sm text-slate-800 dark:text-white flex items-center gap-2">
                  <span>{isAr ? item.titleAr : item.titleEn}</span>
                  {item.unlocked ? (
                    <span className="text-xs bg-amber-400 text-[#14100c] font-bold px-2.5 py-0.5 rounded-full select-none shadow-xs border border-amber-500/40">
                       {isAr ? 'تم الفتح' : 'Unlocked'}
                    </span>
                  ) : (
                    <span className="text-xs bg-slate-200 dark:bg-slate-800 text-slate-600 dark:text-slate-400 font-bold px-2.5 py-0.5 rounded-full select-none">
                       {isAr ? 'مقفل' : 'Locked'}
                    </span>
                  )}
                </h4>
                <p className="text-xs text-slate-500 dark:text-slate-400 max-w-sm font-semibold leading-relaxed">
                  {isAr ? item.descAr : item.descEn}
                </p>
              </div>
            </div>

            <div className="flex items-center gap-3 shrink-0 z-10">
              <span className={`text-xs font-black px-3.5 py-1.5 rounded-xl border ${
                item.unlocked
                  ? 'bg-amber-500/15 text-amber-700 dark:text-amber-200 border-amber-500/40'
                  : 'bg-slate-100 dark:bg-slate-800 text-slate-500 dark:text-slate-400 border-slate-200 dark:border-slate-700'
              }`}>
                 {item.rewardText}
              </span>
            </div>
          </div>
        ))}
      </div>

      {/* Holographic Fullscreen Medal Unlocked Celebration Modal */}
      {celebrationMedal && createPortal(
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-950/80 backdrop-blur-xl animate-in fade-in duration-200">
          <div className="absolute inset-0 overflow-hidden pointer-events-none select-none">
            <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[700px] h-[700px] bg-amber-500/10 rounded-full blur-[140px] animate-pulse" />
            <div className="absolute top-1/2 left-1/2 -translate-x-1/2 -translate-y-1/2 w-[500px] h-[500px] bg-primary/10 rounded-full blur-[120px]" />
          </div>

          <div
            className="w-full max-w-md uipro-clay-card bg-white dark:bg-slate-900 border-2 border-amber-500/50 rounded-[36px] p-8 text-center relative overflow-hidden shadow-2xl"
            dir={isAr ? 'rtl' : 'ltr'}
          >
            <div className="absolute top-12 left-1/2 -translate-x-1/2 w-48 h-48 bg-gradient-to-tr from-amber-500 to-yellow-400 rounded-full opacity-20 blur-3xl" />

            <div className="space-y-6 relative z-10">
              <div className="w-44 h-44 mx-auto rounded-[32px] overflow-hidden bg-[#041615] ring-1 ring-amber-400/30 shadow-2xl shadow-amber-500/20">
                <video
                  key={celebrationMedal.id}
                  src={celebrationMedal.video}
                  poster={celebrationMedal.img}
                  autoPlay
                  muted
                  loop
                  playsInline
                  preload="metadata"
                  className="w-full h-full object-cover"
                />
              </div>

              <div className="space-y-1.5">
 <span className="inline-block px-3 py-1 bg-amber-500/20 border border-amber-400/40 rounded-full text-xs text-amber-600 dark:text-amber-300 font-extrabold uppercase">
                   {isAr
                     ? (celebrationMedal.unlocked ? 'تم منحك شارة جديدة' : 'تفاصيل الشارة')
                     : (celebrationMedal.unlocked ? 'You earned a new badge' : 'Badge details')}
                </span>
                <h3 className="font-display font-black text-2xl text-slate-800 dark:text-white tracking-tight leading-snug">
                  {isAr ? celebrationMedal.titleAr : celebrationMedal.titleEn}
                </h3>
                <p className="text-xs text-slate-500 dark:text-slate-300 font-semibold px-4 leading-relaxed">
                  {isAr ? celebrationMedal.descAr : celebrationMedal.descEn}
                </p>
              </div>

              <div className="uipro-glass-panel bg-slate-50 dark:bg-slate-800/80 border border-slate-200 dark:border-slate-700 rounded-2xl py-3.5 px-6 max-w-xs mx-auto flex items-center justify-between text-right">
                <span className="text-slate-500 dark:text-slate-400 font-bold text-xs">{isAr ? 'الجائزة المضافة:' : 'Reward Added:'}</span>
                <span className="text-base font-black text-amber-500 dark:text-amber-400 font-mono tracking-tight" dir="ltr">{celebrationMedal.rewardText}</span>
              </div>

              <div className="pt-2">
                <button
                  onClick={() => {
                    setCelebrationMedal(null);
                    playChimeSound('click');
                  }}
                  className="uipro-btn-tactile w-full py-4 rounded-2xl bg-gradient-to-r from-amber-400 via-yellow-500 to-amber-500 text-slate-950 font-black text-xs cursor-pointer shadow-xl shadow-amber-500/25 leading-none focus:outline-none"
                >
                  {isAr ? 'أغلق وتابع تجميع المعرفة ' : 'Collect & Continue Journey '}
                </button>
              </div>
            </div>
          </div>
        </div>,
        document.body
      )}
    </div>
  );
}

// ----------------------------------------------------
// SETTINGS TAB FUNCTION
// ----------------------------------------------------
export function SettingsSection({
  lang,
  userName,
  onUpdateName,
  colorTheme,
  setColorTheme,
  darkMode,
  setDarkMode,
  isPremium,
  planKnown,
  currentUserId,
  currentUserEmail,
  userPlanName = 'Free'
}: {
  lang: 'ar' | 'en';
  userName: string;
  onUpdateName: (name: string) => void;
  colorTheme: string;
  setColorTheme: (theme: string) => void;
  darkMode: boolean;
  setDarkMode: (dark: boolean) => void;
  isPremium: boolean;
  /** False when the plan could not be read and nothing was cached: unknown, not Free. */
  planKnown?: boolean;
  currentUserId?: string;
  currentUserEmail?: string | null;
  userPlanName?: 'Free' | 'Silver' | 'Gold' | 'Diamond';
}) {
  const isAr = lang === 'ar';
  const { themePreference, setThemePreference } = useTheme();

  // Tab control state (1: البيانات الأساسية, 2: إدارة الأمان, 3: تخصيص الواجهة, 4: الإشعارات, 5: النسخة الاحتياطية)
  const [activeTab, setActiveTab] = useState<1 | 2 | 3 | 4 | 5>(1);

  // Profile fields state
  const [nameInput, setNameInput] = useState(userName);
  const [usernameInput, setUsernameInput] = useState('');
  const [bioInput, setBioInput] = useState('');
  const [phoneInput, setPhoneInput] = useState('');

  // Sound effects toggle
  const [soundMuted, setSoundMuted] = useState(() => localStorage.getItem('quiz_sound_effects_muted') === 'true');
  const [motionPref, setMotionPref] = useState<MotionPreference>(() => readMotionPreference());

  // Loading & Feedback states
  const [isSavingBasic, setIsSavingBasic] = useState(false);
  const [saveBasicFeedback, setSaveBasicFeedback] = useState<string | null>(null);

  // Google Drive states
  const [driveToken, setDriveToken] = useState<string | null>(null);
  const [isDriveLoading, setIsDriveLoading] = useState(false);
  const [gdriveAccount, setGdriveAccount] = useState<string | null>(() => {
    if (!currentUserId) return null;
    try {
      return localStorage.getItem(`gdrive_account_${currentUserId}`);
    } catch (_) { return null; }
  });

  // Specialized custom branding elements (Premium badge)
  const [badgeTier, setBadgeTier] = useState<BadgeTier>('none');
  const [nameColor, setNameColor] = useState<NameColorKey>('default');
  const [isSavingBadge, setIsSavingBadge] = useState(false);
  const [badgeSaveError, setBadgeSaveError] = useState('');
  const [verificationBadges, setVerificationBadges] = useState<VerificationBadgeData[]>([]);
  const [selectableBadgeIds, setSelectableBadgeIds] = useState<Set<string>>(new Set());
  const [selectedVerificationBadgeId, setSelectedVerificationBadgeId] = useState<string | null>(null);
  const containerRef = useRef<HTMLDivElement>(null);
  useGSAP(() => {
    gsap.fromTo(containerRef.current, { opacity: 0, y: 20 }, { opacity: 1, y: 0, duration: 0.6, ease: "power3.out" });
  }, { scope: containerRef });

  useGSAP(() => {
    gsap.fromTo(".settings-tab-content", { opacity: 0, scale: 0.98, y: 15 }, { opacity: 1, scale: 1, y: 0, duration: 0.4, stagger: 0.05, ease: "back.out(1.2)", clearProps: "all" });
  }, { scope: containerRef, dependencies: [activeTab] });


  // Load existing profile details on mount
  useEffect(() => {
    if (currentUserId) {
      getUserProfileStats(currentUserId).then(stats => {
        if (stats) {
          if (stats.customId) setUsernameInput(stats.customId);
          if (stats.bio) setBioInput(stats.bio);
          if (stats.badgeTier) setBadgeTier(stats.badgeTier);
          if (stats.nameColor) setNameColor(stats.nameColor);
          if (stats.verificationBadge?.id) setSelectedVerificationBadgeId(stats.verificationBadge.id);
          if (stats.phone) setPhoneInput(stats.phone);
        }
      });
    }
  }, [currentUserId]);

  useEffect(() => {
    getVerificationBadges(true).then(setVerificationBadges).catch(() => setVerificationBadges([]));
    getSelectableVerificationBadgeIds().then(setSelectableBadgeIds).catch(() => setSelectableBadgeIds(new Set()));
  }, []);

  const handleConnectDrive = async () => {
    setIsDriveLoading(true);
    try {
      const clientId = import.meta.env.VITE_GOOGLE_OAUTH_CLIENT_ID;
      if (!clientId) throw new Error('Google OAuth client ID not configured (VITE_GOOGLE_OAUTH_CLIENT_ID).');

      // @ts-ignore - loaded via the Google Identity Services <script> tag in index.html
      const google = window.google;
      if (!google?.accounts?.oauth2) {
        throw new Error(isAr ? 'تعذر تحميل خدمة جوجل، برجاء إعادة تحميل الصفحة.' : 'Google Identity Services failed to load.');
      }

      const token: string = await new Promise((resolve, reject) => {
        const tokenClient = google.accounts.oauth2.initTokenClient({
          client_id: clientId,
          scope: 'https://www.googleapis.com/auth/drive https://www.googleapis.com/auth/drive.file',
          prompt: 'consent',
          callback: (resp: any) => {
            if (resp.error) reject(new Error(resp.error));
            else resolve(resp.access_token);
          },
        });
        tokenClient.requestAccessToken();
      });

      setDriveToken(token);
      const { data: { user } } = await supabase.auth.getUser();
      const email = user?.email || 'Google Account';
      setGdriveAccount(email);

      if (currentUserId) {
        localStorage.setItem(`gdrive_linked_${currentUserId}`, 'true');
        localStorage.setItem(`gdrive_account_${currentUserId}`, email);
      }
      showAppMessage(isAr ? 'تم ربط حساب Google Drive بنجاح!' : 'Google Drive linked successfully!');
    } catch (err: any) {
      console.error('Error linking Google Drive:', err);
      if (err.message?.includes('popup_closed') || err.message?.includes('access_denied')) {
        showAppMessage(
          isAr
            ? ' يبدو أن نافذة تسجيل الدخول قد أُغلقت أو تم حظرها من قِبل المتصفح. نظرًا لأنك في وضع المعاينة (iframe)، يرجى فتح التطبيق في علامة تبويب جديدة بالضغط على زر "فتح في علامة تبويب جديدة" أعلى اليمين والمحاولة من هناك لتجنب قيود الأمان.'
            : ' The sign-in popup was closed or blocked. Because you are inside the development preview iframe, please open the app in a new tab using the top-right button, then authorize Google Drive from there.'
        );
      } else {
        showAppMessage(isAr ? 'فشلت عملية الربط مع Google Drive.' : 'Failed to authorize Google Drive.');
      }
    } finally {
      setIsDriveLoading(false);
    }
  };

  const handleDisconnectDrive = () => {
    setDriveToken(null);
    setGdriveAccount(null);
    if (currentUserId) {
      localStorage.removeItem(`gdrive_linked_${currentUserId}`);
      localStorage.removeItem(`gdrive_account_${currentUserId}`);
      localStorage.removeItem(`gdrive_folder_id_${currentUserId}`);
    }
  };

  const themes = THEME_PRESETS.map((theme) => ({
    id: theme.id,
    name: theme.id === 'petrol' ? (isAr ? 'البترولي الملكي (الهوية الفاخرة)' : 'Royal Petrol (Luxury Brand)')
      : theme.id === 'indigo' ? (isAr ? 'البترولي الكلاسيكي' : 'Classic Petrol')
      : theme.id === 'light' ? (isAr ? 'العاجي الفاخر (فاتح)' : 'Ivory Minimalist (Light)')
      : theme.id === 'sky' ? (isAr ? 'أزرق محيطي' : 'Ocean Blue')
          : theme.id === 'blue' ? (isAr ? 'أزرق هادئ' : 'Calm Blue')
            : theme.id === 'deep-night' ? (isAr ? 'ليلي عميق جدًا' : 'Deep Night')
          : theme.id === 'emerald' ? (isAr ? 'داكن (أخضر زمردي)' : 'Emerald Green')
            : theme.id === 'sunset' ? (isAr ? 'غروب مرجاني فخم' : 'Coral Sunset')
              : theme.id === 'pastelp' ? (isAr ? 'فاتح (وردي باستيل)' : 'Pastel Pink')
                : (isAr ? 'ذهبي العسل' : 'Golden Honey'),
    color: theme.swatch,
  }));

  const handleMuteToggle = () => {
    const next = !soundMuted;
    setSoundMuted(next);
    localStorage.setItem('quiz_sound_effects_muted', String(next));
    playChimeSound('click');
  };

  const handleSaveBasicDetails = async () => {
    if (!nameInput.trim()) {
      setSaveBasicFeedback(isAr ? 'الرجاء إدخال الاسم المعروض.' : 'Please enter display name.');
      return;
    }
    setIsSavingBasic(true);
    setSaveBasicFeedback(null);
    try {
      if (currentUserId) {
        // Save via DB helper
        await saveUserProfile(
          currentUserId,
          nameInput.trim(),
          undefined,
          currentUserEmail || undefined,
          bioInput.trim(),
          undefined, // location
          undefined, // badgeSymbol (deprecated - use updateBadgeAndNameColor)
          undefined, // badgeColor (deprecated - use updateBadgeAndNameColor)
          usernameInput.trim(),
          undefined, // planId
          undefined, // isPremium
          undefined, // planName
          undefined, // isLifetime
          undefined, // isFounder
          undefined, // isSuspended
          undefined, // categoryId
          undefined, // renewalDate
          phoneInput.trim()
        );
      }
      onUpdateName(nameInput.trim());
      setSaveBasicFeedback('success');
      playChimeSound('correct');
      setTimeout(() => setSaveBasicFeedback(null), 3000);
    } catch (err) {
      console.error(err);
      setSaveBasicFeedback(isAr ? 'فشل حفظ التعديلات.' : 'Failed to save details.');
    } finally {
      setIsSavingBasic(false);
    }
  };

  const handleSaveSpecializedBranding = async () => {
    if (!currentUserId) return;
    if (!isPremium) {
      setBadgeSaveError(isAr ? 'هذه الميزة متاحة للمشتركين فقط.' : 'This feature is only available to premium subscribers.');
      return;
    }
    setIsSavingBadge(true);
    setBadgeSaveError('');
    try {
      await updateBadgeAndNameColor(currentUserId, badgeTier, nameColor);
      await setActiveVerificationBadge(selectedVerificationBadgeId);
      showAppMessage(isAr ? 'تم حفظ تفضيلات الشعار والتخصيص بنجاح!' : 'Branding customization saved successfully!');
    } catch (err: any) {
      console.error(err);
      setBadgeSaveError(err?.message || (isAr ? 'فشل حفظ التخصيص.' : 'Failed to save customization.'));
    } finally {
      setIsSavingBadge(false);
    }
  };

  const tabsConfig = [
    { id: 1 as const, label: isAr ? 'البيانات الأساسية' : 'Basic Details', icon: User },
    { id: 2 as const, label: isAr ? 'إدارة الأمان' : 'Security', icon: Shield },
    { id: 3 as const, label: isAr ? 'تخصيص الواجهة' : 'Interface', icon: Settings },
    { id: 4 as const, label: isAr ? 'الإشعارات' : 'Notifications', icon: Bell },
    { id: 5 as const, label: isAr ? 'النسخة الاحتياطية' : 'Backup', icon: HardDrive }
  ];

  return (
    <div ref={containerRef} className="mx-auto flex w-full max-w-5xl flex-col gap-5 px-4 pb-12 text-right sm:px-6 lg:px-8" style={{ textAlign: isAr ? 'right' : 'left' }}>

      <header className="relative overflow-hidden rounded-[28px] border border-slate-200/80 bg-white/75 p-5 shadow-[0_14px_40px_rgba(15,23,42,0.06)] backdrop-blur-xl dark:border-white/10 dark:bg-slate-900/65 sm:p-7">
        <div className="absolute -end-10 -top-16 h-40 w-40 rounded-full bg-sky-500/10 blur-3xl" />
        <div className="relative flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
          <div>
 <p className="text-xs font-black uppercase text-sky-500">{isAr ? 'مساحة التحكم' : 'Control center'}</p>
            <h2 className="mt-1 text-2xl font-black tracking-tight text-slate-950 dark:text-white sm:text-3xl">{isAr ? 'إعدادات الحساب' : 'Account settings'}</h2>
            <p className="mt-2 max-w-xl text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">{isAr ? 'حدّث بياناتك، أمّن حسابك، واضبط تجربة Quiz Space كما تحب.' : 'Update your details, secure your account, and shape your Quiz Space experience.'}</p>
          </div>
          <PlanBadge isPremium={isPremium} planKnown={planKnown} planName={userPlanName} isAr={isAr} />
        </div>
      </header>

      {/* Dynamic Tab Selector header with Layout Animation */}
      <div className="sticky top-20 z-20 flex items-center justify-start gap-1 overflow-x-auto rounded-2xl border border-slate-200/80 bg-white/85 p-1.5 shadow-lg shadow-slate-950/5 backdrop-blur-xl dark:border-white/10 dark:bg-slate-950/75 select-none sm:flex-wrap sm:justify-center">
        {tabsConfig.map((tab) => {
          const isActive = activeTab === tab.id;
          const TabIcon = tab.icon;
          return (
            <button
              key={tab.id}
              onClick={() => { playChimeSound('click'); setActiveTab(tab.id); }}
              className={`relative min-h-11 shrink-0 rounded-xl px-3 py-3 text-xs font-black transition-all duration-300 cursor-pointer flex items-center justify-center gap-2 sm:px-6 ${
                isActive ? 'text-white' : 'text-slate-400 hover:text-white'
              }`}
            >
              {isActive && (
                <div

                  className="absolute inset-0 bg-primary rounded-xl -z-10 shadow-lg shadow-primary/25"

                />
              )}
              <TabIcon className="h-4 w-4" />
              <span>{tab.label}</span>
            </button>
          );
        })}
      </div>

      {/* Main viewport with transition effect */}
      <div className="relative min-h-[450px] overflow-hidden rounded-[28px] border border-slate-200/80 bg-white/90 p-5 shadow-[0_18px_55px_rgba(15,23,42,0.07)] backdrop-blur-2xl dark:border-white/10 dark:bg-slate-950/65 md:p-8">

        {/* TAB 1: البيانات الأساسية */}
        {activeTab === 1 && (
          <div



            className="space-y-6"
          >
            <div>
              <h3 className="text-lg font-black text-slate-900 dark:text-white flex items-center gap-2">
                <span className="text-xl"></span>
                <span>{isAr ? 'البيانات الأساسية للملف الشخصي' : 'Basic Profile Information'}</span>
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                {isAr ? 'قم بتحديث معلوماتك العامة لتسهيل تواصلك مع الطلاب والمعلمين الآخرين' : 'Keep your identity updated to stay synchronized with classes and teachers'}
              </p>
            </div>

            <div className="grid grid-cols-1 md:grid-cols-2 gap-6 pt-2">
              <div className="space-y-2">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 block">
                  {isAr ? 'الاسم الكامل:' : 'Full Name / Display Name:'}
                </label>
                <input
                  type="text"
                  value={nameInput}
                  onChange={(e) => setNameInput(e.target.value)}
                  className="w-full bg-white dark:bg-slate-950/80 border border-slate-200 dark:border-slate-700 focus:border-[#007472] dark:focus:border-[#2AC3BB] rounded-xl px-4 py-3 text-sm text-slate-900 dark:text-white outline-none transition-all"
                  style={{ textAlign: isAr ? 'right' : 'left' }}
                  placeholder={isAr ? 'أدخل اسمك المعروض' : 'Enter your name'}
                />
              </div>

              <div className="space-y-2">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 block">
                  {isAr ? 'اسم المستخدم (معرّف فريد):' : 'Username / Unique ID:'}
                </label>
                <input
                  type="text"
                  value={usernameInput}
                  onChange={(e) => setUsernameInput(e.target.value)}
                  className="w-full bg-white dark:bg-slate-950/80 border border-slate-200 dark:border-slate-700 focus:border-[#007472] dark:focus:border-[#2AC3BB] rounded-xl px-4 py-3 text-sm text-slate-900 dark:text-white outline-none transition-all"
                  style={{ textAlign: isAr ? 'right' : 'left' }}
                  placeholder={isAr ? 'مثال: ahmed_teacher' : 'e.g. ahmed_teacher'}
                />
              </div>

              <div className="space-y-2">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 block">
                  {isAr ? 'رقم الهاتف المتنقل:' : 'Phone Number:'}
                </label>
                <input
                  type="tel"
                  value={phoneInput}
                  onChange={(e) => setPhoneInput(e.target.value)}
                  className="w-full bg-white dark:bg-slate-950/80 border border-slate-200 dark:border-slate-700 focus:border-[#007472] dark:focus:border-[#2AC3BB] rounded-xl px-4 py-3 text-sm text-slate-900 dark:text-white outline-none transition-all font-mono"
                  style={{ textAlign: isAr ? 'right' : 'left' }}
                  placeholder="+966 50 000 0000"
                />
              </div>

              <div className="space-y-2">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 block">
                  {isAr ? 'البريد الإلكتروني (غير قابل للتعديل):' : 'Email Address (Read-only):'}
                </label>
                <input
                  type="email"
                  value={currentUserEmail || ''}
                  disabled
                  className="w-full bg-slate-100 dark:bg-slate-950/40 opacity-60 border border-slate-200 dark:border-slate-800 rounded-xl px-4 py-3 text-sm text-slate-500 dark:text-slate-400 outline-none cursor-not-allowed"
                  style={{ textAlign: isAr ? 'right' : 'left' }}
                />
              </div>

              <div className="space-y-2 md:col-span-2">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 block">
                  {isAr ? 'نبذة تعريفية (Bio):' : 'Biography:'}
                </label>
                <textarea
                  value={bioInput}
                  onChange={(e) => setBioInput(e.target.value)}
                  rows={3}
                  className="w-full bg-white dark:bg-slate-950/80 border border-slate-200 dark:border-slate-700 focus:border-[#007472] dark:focus:border-[#2AC3BB] rounded-xl px-4 py-3 text-sm text-slate-900 dark:text-white outline-none transition-all resize-none"
                  style={{ textAlign: isAr ? 'right' : 'left' }}
                  placeholder={isAr ? 'اكتب نبذة قصيرة عن تخصصك أو اهتماماتك...' : 'Tell us about your background or subjects you teach...'}
                />
              </div>
            </div>

            {saveBasicFeedback === 'success' && (
              <div className="flex items-center gap-2 text-emerald-400 text-xs font-bold bg-emerald-500/10 p-3 rounded-xl border border-emerald-500/20">
                <CheckCircle className="w-4 h-4 shrink-0 animate-bounce" />
                <span>{isAr ? 'تم حفظ البيانات بنجاح!' : 'Profile details saved successfully!'}</span>
              </div>
            )}

            {saveBasicFeedback && saveBasicFeedback !== 'success' && (
              <div className="flex items-center gap-2 text-red-400 text-xs font-bold bg-red-500/10 p-3 rounded-xl border border-red-500/20">
                <span className="shrink-0"></span>
                <span>{saveBasicFeedback}</span>
              </div>
            )}

            <div className="flex justify-end pt-4">
              <button
                onClick={handleSaveBasicDetails}
                disabled={isSavingBasic}
                className="px-8 py-3 bg-[#EE8361] hover:brightness-110 text-[#14100c] text-xs font-black rounded-xl transition-all cursor-pointer shadow-lg shadow-[#EE8361]/25 hover:-translate-y-0.5"
              >
                {isSavingBasic ? (isAr ? 'جاري الحفظ...' : 'Saving...') : (isAr ? 'حفظ التعديلات الأساسية ' : 'Save Profile Details ')}
              </button>
            </div>
          </div>
        )}

        {/* TAB 2: إدارة الأمان */}
        {activeTab === 2 && (
          <div


            className="space-y-6"
          >
            <div>
              <h3 className="text-lg font-black text-slate-900 dark:text-white flex items-center gap-2">
                <span className="text-xl"></span>
                <span>{isAr ? 'إدارة الأمان والجلسات' : 'Security Settings & Active Sessions'}</span>
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                {isAr ? 'إدارة حماية الحساب، وتغيير كلمات المرور، وإنهاء الجلسات المفتوحة على الأجهزة الأخرى' : 'Protect your account, change password, and manage active system log sessions'}
              </p>
            </div>

            {/* Seamless injection of the Security subsystem */}
            <div className="pt-2">
              <React.Suspense fallback={null}>
                <Security lang={lang} />
              </React.Suspense>
            </div>
          </div>
        )}

        {/* TAB 3: تخصيص الواجهة */}
        {activeTab === 3 && (
          <div


            className="space-y-8"
          >
            {/* Theme & Prefs block */}
            <div className="space-y-6">
              <div>
                <h3 className="text-lg font-black text-slate-900 dark:text-white flex items-center gap-2">
                  <span className="text-xl"></span>
                  <span>{isAr ? 'تخصيص المظهر وتفضيلات النظام' : 'Visual Customization & System Preferences'}</span>
                </h3>
                <p className="text-xs text-slate-400 mt-1">
                  {isAr ? 'اختر السمة اللونية وقم بتهيئة إعدادات الصوت والواجهات الفاخرة' : 'Choose colors, adjust sound effects, and personalize branding options'}
                </p>
              </div>

              {/* Theme color cards */}
              <div className="space-y-3">
                <label className="text-xs font-black text-slate-600 dark:text-slate-300 block">
                  {isAr ? 'السمة اللونية للنظام (بريميوم):' : 'System Color Theme (Premium):'}
                </label>
                <div className="grid grid-cols-2 md:grid-cols-3 gap-4">
                  {themes.map(t => (
                    <button
                      key={t.id}
                      onClick={() => { if(isPremium) { playChimeSound('click'); setColorTheme(t.id); } }}
                      className={`relative flex flex-col gap-3 p-4 rounded-2xl border-2 transition-all cursor-pointer ${
                        colorTheme === t.id
                          ? 'border-primary bg-primary/10 shadow-[0_0_20px_rgba(155,81,224,0.3)] ring-2 ring-primary/30'
                          : 'bg-white/80 dark:bg-slate-900/60 border-slate-200 dark:border-slate-800 hover:border-slate-300 dark:hover:border-slate-700'
                      }`}
                    >
                      {!isPremium && t.id !== 'indigo' && (
                        <div className="absolute inset-0 bg-slate-900/40 dark:bg-slate-950/70 backdrop-blur-[1.5px] rounded-2xl z-10 flex items-center justify-center">
                          <span className="bg-gradient-to-r from-amber-500 to-yellow-600 text-white text-xs px-2 py-0.5 rounded shadow-sm font-black uppercase">Premium</span>
                        </div>
                      )}
                      <div className={`h-10 w-full rounded-xl bg-gradient-to-r ${t.color}`} />
                      <span className="text-xs font-black text-slate-800 dark:text-slate-200 text-center">{t.name}</span>
                    </button>
                  ))}
                </div>
              </div>

              {/* Toggle Switches list */}
              <div className="grid grid-cols-1 md:grid-cols-2 gap-6 pt-4 border-t border-slate-200 dark:border-slate-800">
                <div className="flex items-center justify-between gap-4 p-4 rounded-2xl bg-slate-50 dark:bg-slate-900/40 border border-slate-200 dark:border-slate-800">
                  <div>
                    <h4 className="text-xs font-bold text-slate-900 dark:text-white">{isAr ? 'الوضع الداكن الفاخر' : 'Luxury Dark Mode'}</h4>
                    <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">{isAr ? 'تبديل واجهات النظام الكاملة للوضع الداكن' : 'Toggle application-wide dark aesthetic'}</p>
                  </div>
                  <div className="shrink-0">
                    <NeumorphismToggle checked={darkMode} onChange={setDarkMode} size="sm" />
                  </div>
                </div>
                <div className="md:col-span-2 rounded-2xl bg-slate-50 dark:bg-slate-900/40 border border-slate-200 dark:border-slate-800 p-4">
                  <h4 className="text-xs font-bold text-slate-900 dark:text-white">{isAr ? 'تفضيل الثيم' : 'Theme preference'}</h4>
                  <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5 mb-3">{isAr ? 'اختَر الوضع الفاتح أو الداكن أو اتبع إعداد الجهاز تلقائيًا.' : 'Choose light, dark, or follow the device automatically.'}</p>
                  <div className="grid grid-cols-3 gap-2">
                    {(['light', 'dark', 'system'] as const).map((preference) => (
                      <button key={preference} type="button" onClick={() => setThemePreference(preference)} className={`min-h-10 rounded-xl border text-xs font-black transition ${themePreference === preference ? 'border-primary bg-primary/15 text-primary' : 'border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300 hover:border-slate-300 dark:hover:border-slate-500 hover:bg-slate-100/50 dark:hover:bg-slate-800/40'}`}>
                        {preference === 'light' ? (isAr ? 'فاتح' : 'Light') : preference === 'dark' ? (isAr ? 'داكن' : 'Dark') : (isAr ? 'حسب الجهاز' : 'System')}
                      </button>
                    ))}
                  </div>
                </div>

                <div className="md:col-span-2 rounded-2xl bg-slate-50 dark:bg-slate-900/40 border border-slate-200 dark:border-slate-800 p-4">
                  <h4 className="text-xs font-bold text-slate-900 dark:text-white">{isAr ? 'تقليل الأنيميشن' : 'Reduce animations'}</h4>
                  <p className="text-xs text-slate-600 dark:text-slate-300 mt-0.5 mb-3">{isAr ? 'حسب الجهاز بيقيس قوة التلفون والشبكة ويخفف التأثيرات التقيلة لوحده. اختيارك بيتنفذ فورًا وبيتحفظ.' : 'Auto measures device and network strength and lightens heavy effects. Your choice applies instantly and is saved.'}</p>
                  <div className="grid grid-cols-4 gap-2">
                    {(['auto','full','reduced','off'] as const).map((m) => (
                      <button key={m} type="button" aria-pressed={motionPref===m} onClick={() => { setMotionPref(m); setMotionPreference(m); }} className={`min-h-10 rounded-xl border text-xs font-black transition ${motionPref===m ? 'border-primary bg-primary/15 text-primary' : 'border-slate-300 dark:border-slate-600 text-slate-700 dark:text-slate-200'}`}>
                        {m==='auto'?(isAr?'حسب الجهاز':'Auto'):m==='full'?(isAr?'كامل':'Full'):m==='reduced'?(isAr?'مخفف':'Reduced'):(isAr?'إيقاف':'Off')}
                      </button>
                    ))}
                  </div>
                </div>
                <div className="flex items-center justify-between gap-4 p-4 rounded-2xl bg-slate-50 dark:bg-slate-900/40 border border-slate-200 dark:border-slate-800">
                  <div>
                    <h4 className="text-xs font-bold text-slate-900 dark:text-white">{isAr ? 'المؤثرات الصوتية التفاعلية' : 'Interactive UI Sound Effects'}</h4>
                    <p className="text-xs text-slate-600 dark:text-slate-400 mt-0.5">{isAr ? 'تشغيل المؤثرات والتعزيزات الصوتية الجذابة' : 'Enjoy interactive UI chime sounds'}</p>
                  </div>
                  <div className="shrink-0">
                    <LiquidGlassSwitch
                      checked={!soundMuted}
                      onChange={handleMuteToggle}
                      size="sm"
                    />
                  </div>
                </div>
              </div>
            </div>

            {/* Specialized Branding Features */}
            <div className="pt-6 border-t border-slate-200 dark:border-slate-800 space-y-4">
              <div>
 <h4 className="text-xs font-black text-[#007472] dark:text-[#2AC3BB] uppercase bg-[#007472]/10 dark:bg-[#007472]/25 border border-[#007472]/20 dark:border-[#2AC3BB]/30 px-3 py-1.5 rounded-xl inline-block">
                  {isAr ? 'خصائص الشعار والوسام المخصص' : 'Specialized Branding Options'}
                </h4>
                <p className="text-xs text-slate-600 dark:text-slate-400 mt-1">
                  {isAr ? 'شارة توثيق واسم ملون - متاحة للمشتركين فقط. الأشكال المتاحة تعتمد على باقتك.' : 'Verified badge and colored name - premium subscribers only. Available options depend on your plan.'}
                </p>
              </div>

              <div className="space-y-2">
                <div className="flex items-center justify-between gap-3">
                  <label className="text-xs font-black text-slate-700 dark:text-slate-300">{isAr ? 'علامة التوثيق:' : 'Verification mark:'}</label>
                  {!isPremium && <span className="text-xs font-black text-amber-600 dark:text-amber-300">{isAr ? 'للمشتركين فقط' : 'Paid plans only'}</span>}
                </div>
                <div className="grid grid-cols-5 gap-2 sm:gap-3">
                  {verificationBadges.filter((badge) => selectableBadgeIds.has(badge.id)).map((badge) => {
                    const locked = !selectableBadgeIds.has(badge.id);
                    const active = selectedVerificationBadgeId === badge.id;
                    return (
                      <button key={badge.id} type="button" onClick={() => {
                        if (locked) {
                          showToast('info', isAr ? 'هذه العلامة مقيدة بالاشتراك.' : 'This mark requires a paid subscription.');
                          return;
                        }
                        setSelectedVerificationBadgeId(badge.id);
                      }} className={`relative flex aspect-square items-center justify-center rounded-2xl border transition ${active ? 'border-sky-400 bg-sky-500/10 ring-2 ring-sky-400/30' : 'border-slate-200 bg-slate-50 dark:border-slate-800 dark:bg-slate-900/60'} ${locked ? 'cursor-not-allowed opacity-40 grayscale' : 'hover:scale-105 hover:border-sky-300'}`} aria-label={locked ? (isAr ? 'علامة مقفلة' : 'Locked verification mark') : (isAr ? 'اختيار علامة التوثيق' : 'Select verification mark')}>
                        <VerificationBadge badge={badge} size="lg" lang={lang} showLabel={false} />
                        {locked && <span className="absolute inset-0 flex items-center justify-center"><LockKeyhole className="h-5 w-5 animate-[verification-shake_0.7s_ease-in-out_infinite] text-rose-500 drop-shadow-lg" /></span>}
                      </button>
                    );
                  })}
                </div>
              </div>

              {!isPremium ? (
                <div className="rounded-xl border border-amber-500/30 bg-amber-500/10 px-4 py-3 text-xs text-amber-800 dark:text-amber-200 font-bold">
                  {isAr ? ' اشترك في إحدى الباقات المدفوعة عشان تقدر تفعّل شارة التوثيق واسم ملون.' : ' Subscribe to a paid plan to unlock a verified badge and colored name.'}
                </div>
              ) : (
                <>
                  <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                    <div className="space-y-1.5">
                      <label className="text-xs font-bold text-slate-700 dark:text-slate-300 block">{isAr ? 'شكل شارة التوثيق:' : 'Verified Badge Style:'}</label>
                      <select
                        value={badgeTier}
                        onChange={(e) => setBadgeTier(e.target.value as BadgeTier)}
                        className="w-full bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-700 focus:border-[#007472] dark:focus:border-[#2AC3BB] rounded-xl px-4 py-2 text-xs text-slate-900 dark:text-white outline-none"
                      >
                        {availableBadgeTiers(userPlanName).map(tier => (
                          <option key={tier} value={tier}>{isAr ? BADGE_LABELS[tier].labelAr : BADGE_LABELS[tier].labelEn}</option>
                        ))}
                      </select>
                      {badgeTier !== 'none' && (
                        <div className="flex items-center gap-2 pt-1">
                          <PremiumNameTag name={nameInput || userName} isPremium={true} badgeTier={badgeTier} nameColor={nameColor} badgeSize="md" />
                        </div>
                      )}
                    </div>

                    <div className="space-y-1.5">
                      <label className="text-xs font-bold text-slate-700 dark:text-slate-300 block">{isAr ? 'لون الاسم:' : 'Name Color:'}</label>
                      <div className="flex flex-wrap gap-2">
                        {availableNameColors(userPlanName).map(color => (
                          <button
                            key={color}
                            type="button"
                            onClick={() => setNameColor(color)}
                            className={`px-3 py-1.5 rounded-lg text-xs font-bold border transition ${nameColor === color ? 'border-[#007472] dark:border-[#2AC3BB] ring-1 ring-[#007472] dark:ring-[#2AC3BB]' : 'border-slate-200 dark:border-slate-700'} bg-white dark:bg-slate-950 text-slate-900 dark:text-white`}
                            style={NAME_COLOR_PRESETS[color].style}
                          >
                            {isAr ? NAME_COLOR_PRESETS[color].labelAr : NAME_COLOR_PRESETS[color].labelEn}
                          </button>
                        ))}
                      </div>
                    </div>
                  </div>

                  {badgeSaveError && (
                    <p className="text-xs text-red-500 font-bold">{badgeSaveError}</p>
                  )}

                  <div className="flex justify-end pt-2">
                    <button
                      onClick={handleSaveSpecializedBranding}
                      disabled={isSavingBadge}
                      className="px-5 py-2.5 bg-[#007472] hover:bg-[#005e5c] dark:bg-[#2AC3BB] dark:hover:bg-[#22aba3] text-white dark:text-slate-950 text-xs font-black rounded-xl cursor-pointer shadow transition-all disabled:opacity-50"
                    >
                      {isSavingBadge ? (isAr ? 'جاري الحفظ...' : 'Saving...') : (isAr ? 'حفظ خصائص الشعار' : 'Save Distinction Branding')}
                    </button>
                  </div>
                </>
              )}
            </div>

            {/* Google Drive connected accounts connection */}
            <div className="pt-6 border-t border-slate-200 dark:border-slate-800 space-y-4">
              <div>
                <h4 className="text-sm font-black text-slate-900 dark:text-white">{isAr ? 'الحسابات السحابية المرتبطة' : 'Linked Cloud Accounts'}</h4>
                <p className="text-xs text-slate-600 dark:text-slate-400 mt-1">
                  {isAr ? 'اربط حساب Google Drive لرفع مخرجات الاختبارات وملفات المراجعة مباشرة لسحابتك' : 'Authorize Google Drive integration to sync materials and student notes instantly'}
                </p>
              </div>

              <div className="p-4 bg-slate-50 dark:bg-slate-900/60 rounded-2xl border border-slate-200 dark:border-slate-800 flex flex-col sm:flex-row items-center justify-between gap-4">
                <div className="flex items-center gap-3">
                  <div className="w-10 h-10 rounded-xl bg-white flex items-center justify-center shrink-0 shadow">
                    <svg viewBox="0 0 1000 1000" className="w-6 h-6">
                      <path d="M333.333 0L500 288.675L166.667 866.025L0 577.35Z" fill="#0F9D58" />
                      <path d="M166.667 866.025L833.333 866.025L666.667 577.35L333.333 577.35Z" fill="#4285F4" />
                      <path d="M666.667 0L1000 577.35L833.333 866.025L500 288.675Z" fill="#FFBA00" />
                    </svg>
                  </div>
                  <div className="text-right sm:text-left" style={{ textAlign: isAr ? 'right' : 'left' }}>
                    <h5 className="font-bold text-slate-900 dark:text-white text-xs">Google Drive</h5>
                    <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
                      {gdriveAccount || (isAr ? 'لم يتم ربط حساب سحابي بعد' : 'Not authorized yet')}
                    </p>
                  </div>
                </div>

                {!gdriveAccount ? (
                  <button
                    onClick={handleConnectDrive}
                    disabled={isDriveLoading}
                    className="px-4 py-2 rounded-lg text-white font-bold text-xs bg-blue-600 hover:bg-blue-700 w-full sm:w-auto shadow"
                  >
                    {isDriveLoading ? (isAr ? 'جاري الاتصال...' : 'Connecting...') : (isAr ? 'ربط الحساب' : 'Link Google Account')}
                  </button>
                ) : (
                  <button
                    onClick={handleDisconnectDrive}
                    className="px-4 py-2 rounded-lg text-slate-300 bg-slate-900 border border-slate-800 font-bold text-xs hover:bg-slate-800 w-full sm:w-auto"
                  >
                    {isAr ? 'إلغاء الربط' : 'Unlink Account'}
                  </button>
                )}
              </div>
            </div>
          </div>
        )}

        {/* TAB 4: الإشعارات */}
        {activeTab === 4 && (
          <div className="space-y-6">
            <div>
              <h3 className="text-lg font-black text-slate-900 dark:text-white flex items-center gap-2">
                <span className="text-xl"></span>
                <span>{isAr ? 'تفضيلات الإشعارات' : 'Notification Preferences'}</span>
              </h3>
              <p className="text-xs text-slate-400 mt-1">
                {isAr ? 'اختر التنبيهات التي تود استقبالها ثم احفظ تفضيلاتك.' : 'Choose the alerts you want to receive, then save your preferences.'}
              </p>
            </div>
            <React.Suspense fallback={null}>
              <Notifications lang={lang} />
            </React.Suspense>
          </div>
        )}

        {/* TAB 5: النسخة الاحتياطية على حساب العضو */}
        {activeTab === 5 && (
          <div className="space-y-6">
            <React.Suspense fallback={null}>
              <DriveBackup lang={lang} userId={currentUserId || ''} userEmail={currentUserEmail || null} userName={userName} />
            </React.Suspense>
          </div>
        )}

      </div>
    </div>
  );
}

// ----------------------------------------------------
// LEADERBOARD SECTION
// ----------------------------------------------------
export function LeaderboardSection({ lang, quizzes }: { lang: 'ar' | 'en', quizzes: Quiz[] }) {
  const [boardUsers, setBoardUsers] = useState<GlobalLeaderboardUser[]>([]);
  const [loading, setLoading] = useState(true);
  const [activeCriteria, setActiveCriteria] = useState<'xp' | 'accuracy' | 'solved'>('xp');
  const isAr = lang === 'ar';

  useEffect(() => {
    async function loadLeaderboard() {
      setLoading(true);
      try {
        const users = await getGlobalLeaderboard(35);
        setBoardUsers(users);
      } catch (e) {
        console.error('Failed to load global leaderboard:', e);
        setBoardUsers([]);
      } finally {
        setLoading(false);
      }
    }
    loadLeaderboard();
  }, [quizzes]);

  // Sort based on active criteria
  const sortedUsers = React.useMemo(() => {
    const list = [...boardUsers];
    if (activeCriteria === 'xp') {
      list.sort((a, b) => b.xp - a.xp);
    } else if (activeCriteria === 'accuracy') {
      list.sort((a, b) => (b.accuracy ?? -1) - (a.accuracy ?? -1) || b.xp - a.xp);
    } else {
      list.sort((a, b) => (b.quizzesSolved ?? -1) - (a.quizzesSolved ?? -1) || b.xp - a.xp);
    }
    return list.map((u, i) => ({ ...u, rank: i + 1 }));
  }, [boardUsers, activeCriteria]);

  // Extract top 3 for the visual podium
  const podiumWinners = sortedUsers.slice(0, 3);
  const listItems = sortedUsers.slice(3);

  // Map indices for visually organizing podium as: [2nd, 1st, 3rd]
  const renderPodiumOrder = () => {
    const arranged: any[] = [];
    if (podiumWinners[1]) arranged.push(podiumWinners[1]); // 2nd Place on Left
    if (podiumWinners[0]) arranged.push(podiumWinners[0]); // 1st Place in Center
    if (podiumWinners[2]) arranged.push(podiumWinners[2]); // 3rd Place on Right
    return arranged;
  };

  const getRankStyle = (rank: number) => {
    if (rank === 1) return {
      bgColor: 'bg-gradient-to-b from-amber-400/20 via-yellow-400/10 to-amber-500/5',
      borderColor: 'border-amber-400 dark:border-amber-400/80',
      textColor: 'text-amber-500 dark:text-amber-400',
      badgeBg: 'bg-amber-400 text-amber-950',
    };
    if (rank === 2) return {
      bgColor: 'bg-gradient-to-b from-slate-200/40 via-slate-100/20 to-slate-200/5 dark:from-slate-700/20 dark:to-transparent',
      borderColor: 'border-slate-300 dark:border-slate-600',
      textColor: 'text-slate-500 dark:text-slate-300',
      badgeBg: 'bg-slate-300 text-slate-800 dark:bg-slate-600 dark:text-white',
    };
    return {
      bgColor: 'bg-gradient-to-b from-orange-400/20 via-orange-300/10 to-orange-500/5',
      borderColor: 'border-orange-400/60 dark:border-orange-500/50',
      textColor: 'text-orange-500 dark:text-orange-400',
      badgeBg: 'bg-orange-400 text-orange-950',
    };
  };

  const handleNavigateProfile = (user: GlobalLeaderboardUser) => {
    const target = user.customId ? `/profile/${user.customId}` : `/profile/${user.userId}`;
    window.location.hash = target;
  };

  return (
    // pt-6: same clip as the community heading - the first line sat flush against the panel's top edge.
    <div className="space-y-8 animate-fade-in px-4 sm:px-6 pt-6" style={{ textAlign: isAr ? 'right' : 'left' }}>
      {/* Header & Controls */}
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div data-guide="leaderboard-head">
          <h2 className="text-2xl sm:text-3xl font-black font-display text-slate-900 dark:text-white flex items-center gap-2.5">
            <span className="p-2 rounded-2xl bg-amber-500/10 text-amber-500">
              <Trophy className="h-6 w-6" />
            </span>
            <span>{isAr ? 'لوحة الشرف ومنصة التتويج' : 'Laureate Podium & Leaderboard'}</span>
          </h2>
          <p className="text-xs sm:text-sm text-slate-500 dark:text-slate-400 mt-1 font-medium">
            {isAr
              ? 'تتويج أبطال المنصة بالأعلى خبرة، أدق النتائج، وأعظم الإنجازات الأكاديمية.'
              : 'Honoring top scholars with highest XP, precision accuracy, and quiz milestones.'}
          </p>
        </div>

        {/* Filter Criteria Tabs */}
        <div className="flex items-center gap-1.5 rounded-2xl border border-slate-200/80 bg-white p-1.5 shadow-sm dark:border-slate-800 dark:bg-slate-900/80 shrink-0">
          <button
            type="button"
            onClick={() => setActiveCriteria('xp')}
            className={`rounded-xl px-3 py-1.5 text-xs font-black transition cursor-pointer ${
              activeCriteria === 'xp'
                ? 'bg-[#007472] text-white shadow-xs'
                : 'text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800'
            }`}
          >
            {isAr ? 'الأعلى نقاطاً' : 'Top XP'}
          </button>
          <button
            type="button"
            onClick={() => setActiveCriteria('accuracy')}
            className={`rounded-xl px-3 py-1.5 text-xs font-black transition cursor-pointer ${
              activeCriteria === 'accuracy'
                ? 'bg-[#007472] text-white shadow-xs'
                : 'text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800'
            }`}
          >
            {isAr ? 'الأكثر دقة' : 'Top Accuracy'}
          </button>
          <button
            type="button"
            onClick={() => setActiveCriteria('solved')}
            className={`rounded-xl px-3 py-1.5 text-xs font-black transition cursor-pointer ${
              activeCriteria === 'solved'
                ? 'bg-[#007472] text-white shadow-xs'
                : 'text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800'
            }`}
          >
            {isAr ? 'الأكثر حلاً' : 'Most Solved'}
          </button>
        </div>
      </div>

      {loading ? (
        <div className="flex items-center justify-center p-20">
          <div className="animate-spin rounded-full h-10 w-10 border-b-2 border-primary" />
        </div>
      ) : (
        <>
          {/* Top 3 Visual Podium Display */}
          {podiumWinners.length > 0 && (
            <div className="flex flex-col sm:flex-row items-end justify-center gap-4 sm:gap-6 pt-6 pb-2 select-none">
              {renderPodiumOrder().map((winner) => {
                const style = getRankStyle(winner.rank);
                return (
                  <div
                    key={winner.userId}
                    onClick={() => handleNavigateProfile(winner)}
                    title={isAr ? `زيارة ملف ${winner.name}` : `View ${winner.name}'s profile`}
                    className={`w-full sm:w-64 rounded-[32px] border-2 ${style.borderColor} ${style.bgColor} p-6 flex flex-col justify-end items-center relative space-y-3.5 shadow-xl shrink-0 uipro-clay-card cursor-pointer transition hover:scale-[1.02] active:scale-[0.98]`}
                    style={{ minHeight: winner.rank === 1 ? '280px' : winner.rank === 2 ? '250px' : '230px' }}
                  >
                    {/* Rank identifier crown/badge */}
                    <div className="absolute top-3 end-3 flex items-center gap-1">
                      {winner.rank === 1 && <Crown className="h-4 w-4 text-amber-400" aria-hidden="true" />}
                      <span className={`px-2.5 py-0.5 rounded-full text-xs font-black shadow-md ${style.badgeBg}`}>
                        #{winner.rank}
                      </span>
                    </div>

                    <div className="flex flex-col items-center text-center space-y-2 w-full">
                      {/* Avatar with level badge */}
                      <div className="relative">
                        <div className={`w-18 h-18 rounded-full bg-slate-900 border-2 ${winner.rank === 1 ? 'border-yellow-400 ring-4 ring-yellow-400/25' : winner.rank === 2 ? 'border-slate-300' : 'border-orange-400'} flex items-center justify-center text-white font-extrabold text-lg shadow-lg overflow-hidden`}>
                          {winner.photoUrl ? (
                            <img src={winner.photoUrl} alt={winner.name} loading="lazy" decoding="async" className="h-full w-full object-cover" />
                          ) : (
                            winner.name.slice(0, 1).toUpperCase()
                          )}
                        </div>
                        <span className="absolute -bottom-1 -end-1 px-2 py-0.2 rounded-full text-xs font-mono font-black bg-[#007472] text-white border border-white dark:border-slate-900 shadow-sm">
                          Lv.{winner.level}
                        </span>
                      </div>

                      <div className="space-y-1 w-full">
                        <h4 className="text-sm font-black text-slate-900 dark:text-white flex items-center justify-center gap-1.5 truncate">
                          {winner.name}
                          {winner.isPremium && <UserBadge tier={winner.badgeTier || 'premium'} showLabel={false} />}
                        </h4>
                        {winner.customId && (
                          <p className="text-xs font-mono text-[#2AC3BB] font-bold">@{winner.customId}</p>
                        )}
                      </div>

                      {/* Division Title Badge */}
                      <TitleAvatarBadge level={winner.level} size="xs" lang={lang} />
                    </div>

                    {/* Stats pill */}
                    <div className="w-full bg-white/85 dark:bg-slate-950/75 py-2.5 px-3 rounded-2xl flex items-center justify-around border border-slate-200/80 dark:border-slate-800 shadow-xs text-center">
                      <div>
                        <span className={`text-xs font-black font-mono block ${style.textColor}`}>
                          {winner.xp.toLocaleString('en-US')} XP
                        </span>
                        <span className="text-xs text-slate-400 font-bold block">{isAr ? 'نقاط خبرة' : 'XP Points'}</span>
                      </div>
                      <div className="h-6 w-px bg-slate-200 dark:bg-slate-800" />
                      <div>
                        <span className="text-xs font-black font-mono block text-[#2AC3BB]">
                          {winner.accuracy === null ? '—' : `${winner.accuracy}%`}
                        </span>
                        <span className="text-xs text-slate-400 font-bold block">{isAr ? 'الدقة' : 'Accuracy'}</span>
                      </div>
                    </div>
                  </div>
                );
              })}
            </div>
          )}

          {/* Leaderboard Table/List representing rankings 4+ */}
          <div className="uipro-clay-card rounded-[32px] overflow-hidden shadow-xl border border-slate-200/80 dark:border-slate-800 bg-white/70 dark:bg-slate-900/60 backdrop-blur-md">
            <div className="p-5 border-b border-slate-200/80 dark:border-slate-800 flex items-center justify-between text-right" dir={isAr ? 'rtl' : 'ltr'}>
              <h3 className="font-display font-black text-sm text-slate-800 dark:text-slate-200">
                {isAr ? 'قائمة الصدارة العامة (اضغط لزيارة البروفايل):' : 'Complete Global Scoreboard (Click to view profile):'}
              </h3>
              <span className="uipro-pill-badge bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 border border-emerald-500/20">
                <span className="w-2 h-2 rounded-full bg-emerald-500 animate-ping" />
                <span>{isAr ? 'تحديث حي' : 'Live Sync'}</span>
              </span>
            </div>

            <div className="divide-y divide-slate-100 dark:divide-slate-800/60">
              {listItems.map((item) => (
                <div
                  key={item.userId}
                  onClick={() => handleNavigateProfile(item)}
                  title={isAr ? `زيارة ملف ${item.name}` : `View ${item.name}'s profile`}
                  className="p-4 flex items-center justify-between gap-4 hover:bg-slate-50/80 dark:hover:bg-slate-800/40 transition-colors cursor-pointer"
                  dir={isAr ? 'rtl' : 'ltr'}
                >
                  <div className="flex items-center gap-3.5 min-w-0">
                    <span className="text-xs font-black w-7 text-center select-none text-slate-400 block font-mono">
                      #{item.rank}
                    </span>

                    {/* Avatar */}
                    <div className="relative">
                      <div className="w-11 h-11 rounded-2xl bg-gradient-to-br from-[#007472]/15 to-[#2AC3BB]/15 border border-[#2AC3BB]/20 flex items-center justify-center text-xs text-[#007472] dark:text-[#2AC3BB] font-extrabold shadow-xs overflow-hidden">
                        {item.photoUrl ? (
                          <img src={item.photoUrl} alt={item.name} loading="lazy" decoding="async" className="h-full w-full object-cover" />
                        ) : (
                          item.name.slice(0, 1).toUpperCase()
                        )}
                      </div>
                      <span className="absolute -bottom-1 -end-1 px-1.5 py-0.2 rounded-full text-xs font-mono font-black bg-[#007472] text-white border border-white dark:border-slate-900 shadow-xs">
                        Lv.{item.level}
                      </span>
                    </div>

                    <div className="space-y-0.5 text-right min-w-0" style={{ textAlign: isAr ? 'right' : 'left' }}>
                      <div className="flex items-center gap-1.5">
                        <h4 className="text-xs font-black text-slate-900 dark:text-white truncate">
                          {item.name}
                        </h4>
                        {item.isPremium && <UserBadge tier={item.badgeTier || 'premium'} showLabel={false} />}
                      </div>
                      <div className="flex items-center gap-2">
                        {item.customId && (
                          <span className="text-xs text-[#2AC3BB] font-mono font-bold">@{item.customId}</span>
                        )}
                        <TitleAvatarBadge level={item.level} size="xs" lang={lang} showLabel={false} />
                      </div>
                    </div>
                  </div>

                  {/* Right side stats */}
                  <div className="flex items-center gap-4 shrink-0 text-left" style={{ textAlign: isAr ? 'left' : 'right' }}>
                    <div className="text-right">
                      <span className="text-xs font-black text-[#007472] dark:text-[#2AC3BB] font-mono block">
                        {activeCriteria === 'solved'
                          ? (item.quizzesSolved === null ? '—' : `${item.quizzesSolved}`)
                          : activeCriteria === 'accuracy'
                            ? (item.accuracy === null ? '—' : `${item.accuracy}%`)
                            : `${item.xp.toLocaleString('en-US')} XP`}
                      </span>
                      <span className="text-xs text-slate-400 font-bold flex items-center gap-1 justify-end">
                        {activeCriteria === 'solved'
                          ? (isAr ? 'اختبار مكتمل' : 'Solved')
                          : isAr
                            ? (item.accuracy === null ? 'دقة غير متاحة' : `${item.accuracy}% دقة`)
                            : (item.accuracy === null ? 'No data' : `${item.accuracy}% Acc`)}
                      </span>
                    </div>
                  </div>
                </div>
              ))}

              {sortedUsers.length === 0 && (
                <div className="p-16 text-center text-xs text-slate-400 select-none space-y-2">
                  <div className="w-14 h-14 mx-auto mb-3 rounded-2xl bg-amber-500/10 border border-amber-500/20 flex items-center justify-center">
                    <Trophy className="w-7 h-7 text-amber-500 drop-shadow-[0_4px_12px_rgba(245,158,11,0.3)]" />
                  </div>
                  <span>{isAr ? 'لا توجد نتائج مسجلة في لوحة الشرف اليوم بعد.' : 'No entries on the podium today yet.'}</span>
                </div>
              )}
            </div>
          </div>
        </>
      )}
    </div>
  );
}
