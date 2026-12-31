import React, { useState, useEffect, useRef } from 'react';
import { Compass, Search, SlidersHorizontal, X } from 'lucide-react';
import type { Quiz } from '../types';
import { supabase } from '../lib/supabaseClient';
import { getBookmarkedQuizIds, getFollowingList } from '../lib/db';
import { EMPTY_SIGNALS, type ForYouSignals, buildSubjectAffinity, rankForYou } from '../lib/forYouFeed';
import { quizSubject, UNCATEGORIZED } from '../lib/mockExam';
import { translations } from '../lib/i18n';
import { InteractiveQuizCard } from './InteractiveQuizCard';
import { getPublicQuizShareUrl } from '../lib/origin';

// ----------------------------------------------------
// EXPLORE SECTION
// ----------------------------------------------------
// ----------------------------------------------------
// EXPLORE FILTERS IN THE ADDRESS BAR
// ----------------------------------------------------
// The explore filters used to live only in component state, so a reload or a
// trip to another tab dropped them. They now ride in the address bar.
//
// Two rules keep this from fighting the router. src/hooks/useSearchParams.ts
// wraps history.replaceState so every write notifies the dashboard shell and
// re-renders it, and a re-render remounts this tab and refetches its data. So:
// never write on mount, only when a person changes a filter; debounce; and
// skip the write entirely when the query string is already what we would write.
export type ExploreSort = 'newest' | 'topRated' | 'mostSolved' | 'alpha' | 'forYou';

/**
 * Arabic does not sort by code point. The default comparison puts أ and إ and آ
 * after ي instead of beside ا, splits ة from ه and ي from ى, so a list sorted with
 * it looks scrambled to anyone who reads Arabic. Intl.Collator('ar') is the one
 * that knows the alphabet; it is built once because constructing it is the
 * expensive part.
 */
const ARABIC_COLLATOR = new Intl.Collator('ar', { sensitivity: 'base', numeric: true });

/** The orders the page offers, in the order they are shown. */
const EXPLORE_SORTS: Array<{ id: ExploreSort; ar: string; en: string }> = [
  { id: 'newest', ar: 'الأحدث', en: 'Newest' },
  { id: 'topRated', ar: 'الأعلى تقييمًا', en: 'Top rated' },
  { id: 'mostSolved', ar: 'الأكثر حلًا', en: 'Most solved' },
  { id: 'alpha', ar: 'أبجدي', en: 'A–Z' },
  { id: 'forYou', ar: 'لك', en: 'For you' },
];

export interface ExploreFilters {
  q: string;
  tag: string | null;
  subject: string | null;
  sort: ExploreSort;
}

const EMPTY_EXPLORE_FILTERS: ExploreFilters = { q: '', tag: null, subject: null, sort: 'newest' };

function exploreUrlBag(): { params: URLSearchParams; target: 'hash' | 'search'; path: string } | null {
  if (typeof window === 'undefined') return null;
  const url = new URL(window.location.href);
  const hash = url.hash;
  const hashQueryAt = hash.indexOf('?');
  if (hashQueryAt >= 0) {
    return { params: new URLSearchParams(hash.slice(hashQueryAt + 1)), target: 'hash', path: hash.slice(0, hashQueryAt) };
  }
  if (hash) {
    return { params: new URLSearchParams(), target: 'hash', path: hash };
  }
  return { params: new URLSearchParams(url.search), target: 'search', path: url.pathname };
}

function readExploreFilters(): ExploreFilters {
  const bag = exploreUrlBag();
  if (!bag) return EMPTY_EXPLORE_FILTERS;
  // `feed` is the old two-way flag; old links keep working and land on a sort.
  const sort = bag.params.get('sort');
  const feed = bag.params.get('feed');
  const known: ExploreSort[] = ['newest', 'topRated', 'mostSolved', 'alpha', 'forYou'];
  const resolved: ExploreSort = known.includes(sort as ExploreSort)
    ? (sort as ExploreSort)
    : feed === 'forYou'
      ? 'forYou'
      : 'newest';
  return {
    q: bag.params.get('q') || '',
    tag: bag.params.get('tag'),
    subject: bag.params.get('subject'),
    sort: resolved,
  };
}

function writeExploreFilters(filters: ExploreFilters): void {
  const bag = exploreUrlBag();
  if (!bag) return;
  const next = new URLSearchParams(bag.params);
  const put = (key: string, value: string | null) => {
    if (value) next.set(key, value);
    else next.delete(key);
  };
  put('q', filters.q.trim());
  put('tag', filters.tag);
  put('subject', filters.subject);
  put('sort', filters.sort === 'newest' ? null : filters.sort);
  put('feed', null);
  const search = next.toString();
  if (search === bag.params.toString()) return;
  const base = window.location.pathname + window.location.search;
  if (bag.target === 'hash') {
    window.history.replaceState(window.history.state, '', `${base}${bag.path}${search ? `?${search}` : ''}`);
    return;
  }
  window.history.replaceState(window.history.state, '', `${bag.path}${search ? `?${search}` : ''}${window.location.hash}`);
}

export function ExploreSection({ quizzes, onStartQuiz, lang, onViewProfile, isPremium, planName, isLoading, isAdmin, onEditQuiz, onDeleteClick }: { quizzes: Quiz[], onStartQuiz: (id: string) => void, lang: 'ar' | 'en', onViewProfile?: (creatorId: string) => void, isPremium?: boolean, planName?: string, isLoading?: boolean, isAdmin?: boolean, onEditQuiz?: (quiz: Quiz) => void, onDeleteClick?: (quizId: string) => void }) {
  const [initialFilters] = useState<ExploreFilters>(readExploreFilters);
  const [search, setSearch] = useState(initialFilters.q);
  const [selectedTag, setSelectedTag] = useState<string | null>(initialFilters.tag);
  const [showAllFilters, setShowAllFilters] = useState(false);
  const isAr = lang === 'ar';
  const [sortMode, setSortMode] = useState<ExploreSort>(initialFilters.sort);
  const [selectedSubject, setSelectedSubject] = useState<string | null>(initialFilters.subject);

  // Keep the address bar in step with the filters. The first render is skipped on
  // purpose: writing on mount would notify the router and remount this tab, which
  // refetches and empties the grid. Later writes are debounced so typing does not
  // fire one router update per keystroke.
  const urlSyncArmed = useRef(false);
  useEffect(() => {
    if (!urlSyncArmed.current) {
      urlSyncArmed.current = true;
      return;
    }
    const timer = window.setTimeout(() => {
      writeExploreFilters({ q: search, tag: selectedTag, subject: selectedSubject, sort: sortMode });
    }, 400);
    return () => window.clearTimeout(timer);
  }, [search, selectedTag, selectedSubject, sortMode]);
  const [signals, setSignals] = useState<ForYouSignals>(EMPTY_SIGNALS);
  const [signedIn, setSignedIn] = useState(false);
  const [currentUserId, setCurrentUserId] = useState<string | null>(null);

  // Read-only personalization signals (own completions, bookmarks, follows). Failures fall back to a neutral feed.
  useEffect(() => {
    let cancelled = false;
    (async () => {
      try {
        const { data } = await supabase.auth.getSession();
        const uid = data.session?.user?.id;
        if (!uid || cancelled) return;
        setSignedIn(true);
        setCurrentUserId(uid);
        const [completionsRes, bookmarkIds, following] = await Promise.all([
          supabase.from('completions').select('quiz_id').eq('taker_id', uid).limit(300),
          getBookmarkedQuizIds(uid).catch(() => [] as string[]),
          getFollowingList(uid).catch(() => []),
        ]);
        if (cancelled) return;
        const completed = new Set<string>((completionsRes.data || []).map((r: any) => String(r.quiz_id)));
        const bookmarked = new Set<string>(bookmarkIds);
        setSignals({
          followedCreatorIds: new Set(following.map(f => f.id)),
          completedQuizIds: completed,
          bookmarkedQuizIds: bookmarked,
          subjectAffinity: buildSubjectAffinity(quizzes, [...completed, ...bookmarked]),
        });
      } catch {
        /* neutral feed */
      }
    })();
    return () => { cancelled = true; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [quizzes.length]);

  const subjectChips = Array.from(new Set(quizzes
    .filter(q => !q.distributionRouting || q.distributionRouting === 'public')
    .map(quizSubject)
    .filter(s => s !== UNCATEGORIZED)));

  // Tags come from the quizzes themselves (the classifier writes them), most used first,
  // so the chips can never offer a tag no quiz carries.
  const tags = Array.from(
    quizzes
      .filter(q => !q.distributionRouting || q.distributionRouting === 'public')
      .flatMap(q => (q.tags || []))
      .reduce((counts, tag) => counts.set(tag, (counts.get(tag) || 0) + 1), new Map<string, number>()),
  )
    .sort((left, right) => right[1] - left[1] || left[0].localeCompare(right[0], 'ar'))
    .slice(0, 10)
    .map(([tag]) => tag);

  const filtered = quizzes.filter(q => {
    const isPublic = !q.distributionRouting || q.distributionRouting === 'public';
    if (!isPublic) return false;
    const matchesSearch = q.title.toLowerCase().includes(search.toLowerCase()) ||
                          (q.description || '').toLowerCase().includes(search.toLowerCase());
    const matchesTag = !selectedTag || (q.tags || []).includes(selectedTag);
    const matchesSubject = !selectedSubject || quizSubject(q) === selectedSubject;
    return matchesSearch && matchesTag && matchesSubject;
  });
  /**
   * The order the list is shown in. The catalog arrives newest first from the
   * server, and that is the default here too, said out loud by the control: a
   * feed whose order nobody can name reads as random. Rating and plays are on the
   * same rows, so the two ranked orders need no second query, and ties fall back
   * to newest so a list never reshuffles between renders.
   */
  const newestFirst = (left: Quiz, right: Quiz) =>
    new Date(right.createdAt).getTime() - new Date(left.createdAt).getTime();
  const orderedQuizzes = (() => {
    if (sortMode === 'forYou') return rankForYou(filtered, signals).map(r => r.quiz);
    const list = [...filtered];
    if (sortMode === 'alpha') {
      return list.sort((left, right) => ARABIC_COLLATOR.compare(left.title, right.title) || newestFirst(left, right));
    }
    if (sortMode === 'topRated') {
      return list.sort(
        (left, right) =>
          (right.avgRating || 0) - (left.avgRating || 0) ||
          (right.ratingsCount || 0) - (left.ratingsCount || 0) ||
          newestFirst(left, right),
      );
    }
    if (sortMode === 'mostSolved') {
      return list.sort(
        (left, right) => (right.totalPlays || 0) - (left.totalPlays || 0) || newestFirst(left, right),
      );
    }
    return list.sort(newestFirst);
  })();
  const hasActiveFilters = Boolean(search.trim() || selectedTag || selectedSubject);

  // Each card animates in from a scroll trigger that records its position when it mounts.
  // Changing the filters moves every card below it, so a card that was below the fold can end
  // up on screen still holding its starting state, invisible, until the person scrolls.
  // Recalculate the trigger positions whenever the visible list changes.
  const visibleQuizIds = orderedQuizzes.map(q => q.id).join(',');
  useEffect(() => {
    if (!visibleQuizIds) return;
    // ScrollTrigger is a 19 KB plugin and this refresh is the only thing Explore needs from it, so
    // it is fetched when it is actually time to refresh rather than with the first paint.
    const timer = window.setTimeout(() => {
      void import('gsap/ScrollTrigger')
        .then(({ ScrollTrigger }) => ScrollTrigger.refresh())
        .catch(() => undefined);
    }, 150);
    return () => window.clearTimeout(timer);
  }, [visibleQuizIds]);

  return (
    <div className="space-y-8 animate-fade-in px-4 sm:px-6" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between sm:gap-6">
        <div>
          <h2 className="text-2xl sm:text-3xl font-black font-display text-slate-900 dark:text-white flex items-center gap-2.5">
            <span className="p-2 rounded-2xl bg-primary/10 text-primary dark:text-primary-light flex items-center justify-center">
              <Compass className="w-5 h-5 text-primary" />
            </span>
            <span>{isAr ? 'استكشف الاختبارات' : 'Explore quizzes'}</span>
          </h2>
          <p dir={isAr ? 'rtl' : 'ltr'} className="text-start text-xs sm:text-sm text-slate-500 dark:text-slate-400 mt-1.5 font-medium">
            {isAr ? 'تصفح وقارن واكتشف اختبارات عامة منتقاة بعناية لزيادة خبرتك المعرفية وتحدي أصدقائك.' : 'Browse, play & share public challenges curated by educators worldwide.'}
          </p>
        </div>

        <div data-guide="explore-search" className="relative w-full shrink-0 sm:w-72">
          <input
            type="text"
            dir={isAr ? 'rtl' : 'ltr'}
            placeholder={isAr ? 'ابحث باسم الاختبار أو مجاله...' : 'Search quizzes by title or topic...'}
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            className="w-full bg-white dark:bg-slate-900 border border-slate-200/90 dark:border-slate-800 rounded-2xl py-3 px-4 pr-11 text-start text-xs text-slate-900 dark:text-white focus:outline-none focus:border-primary focus:ring-2 focus:ring-primary/20 shadow-sm transition-all"
          />
          <Search className="w-4.5 h-4.5 text-slate-400 absolute top-3.5 right-3.5 pointer-events-none" />
          {search && (
            <button type="button" onClick={() => setSearch('')} className="absolute top-3 left-3 p-1 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 transition-colors">
              <X className="w-3.5 h-3.5" />
            </button>
          )}
        </div>
      </div>

      {/* Sort + subject chips */}
      <div className="space-y-3" data-guide="explore-feed" data-testid="explore-feed-controls">
        <div className="flex flex-wrap items-center gap-2">
          <span className="text-[11px] font-black text-slate-500 dark:text-slate-400">
            {isAr ? 'الترتيب' : 'Sort'}
          </span>
          <div
            className="flex flex-wrap gap-1.5"
            role="group"
            aria-label={isAr ? 'ترتيب الاختبارات' : 'Sort quizzes'}
            data-testid="explore-sort"
          >
            {EXPLORE_SORTS.map(option => {
              const active = sortMode === option.id;
              return (
                <button
                  key={option.id}
                  type="button"
                  onClick={() => setSortMode(option.id)}
                  data-testid={`explore-sort-${option.id}`}
                  aria-pressed={active}
                  className={`uipro-pill-badge min-h-8 cursor-pointer py-1.5 px-3.5 text-xs font-black ${
                    active
                      ? 'bg-primary text-white shadow-md shadow-primary/25'
                      : 'border border-slate-200/80 bg-white text-slate-600 dark:border-slate-800 dark:bg-slate-900/80 dark:text-slate-400'
                  }`}
                >
                  {isAr ? option.ar : option.en}
                </button>
              );
            })}
          </div>
        </div>
        <p className="text-[11px] font-bold text-slate-500 dark:text-slate-400" data-testid="explore-sort-active">
          {isAr
            ? `الترتيب الحالي: ${(EXPLORE_SORTS.find(option => option.id === sortMode) || EXPLORE_SORTS[0]).ar}`
            : `Sorted by ${(EXPLORE_SORTS.find(option => option.id === sortMode) || EXPLORE_SORTS[0]).en}`}
        </p>
        {sortMode === 'forYou' && !signedIn && (
          <p className="text-[11px] text-slate-400">{isAr ? 'سجّل الدخول ليتعلم الترتيب من اهتماماتك ومن تتابعهم.' : 'Sign in so the feed can learn from your interests and who you follow.'}</p>
        )}
        {subjectChips.length > 0 && (
          <div dir={isAr ? 'rtl' : 'ltr'} className="flex min-w-0 flex-wrap items-center gap-2" role="group" aria-label={isAr ? 'المواد' : 'Subjects'}>
            <button type="button" onClick={() => setSelectedSubject(null)}
              className={`uipro-pill-badge min-h-8 max-w-full whitespace-normal text-start py-1.5 px-3.5 text-xs font-black cursor-pointer ${!selectedSubject ? 'bg-primary text-white' : 'bg-white dark:bg-slate-900/80 border border-slate-200/80 dark:border-slate-800 text-slate-600 dark:text-slate-400'}`}>
              {isAr ? 'كل المواد' : 'All subjects'}
            </button>
            {subjectChips.slice(0, 3).map(sub => (
              <button key={sub} type="button" onClick={() => setSelectedSubject(selectedSubject === sub ? null : sub)}
                className={`uipro-pill-badge min-h-8 max-w-full whitespace-normal text-start py-1.5 px-3.5 text-xs font-black cursor-pointer ${selectedSubject === sub ? 'bg-primary text-white' : 'bg-white dark:bg-slate-900/80 border border-slate-200/80 dark:border-slate-800 text-slate-600 dark:text-slate-400'}`}>
                {sub}
              </button>
            ))}
            <button type="button" onClick={() => setShowAllFilters(v => !v)} aria-expanded={showAllFilters}
              className="uipro-pill-badge min-h-8 flex items-center gap-1 py-1.5 px-3 text-xs font-black cursor-pointer border border-dashed border-slate-300 text-slate-500 dark:border-slate-700 dark:text-slate-400">
              <SlidersHorizontal className="h-3.5 w-3.5" />
              {showAllFilters ? (isAr ? 'وسوم أقل' : 'Fewer tags') : (isAr ? 'مزيد من الوسوم' : 'More tags')}
            </button>
          </div>
        )}
      </div>

      {/* Tags and the remaining subjects only open when the customer asks for them: fifteen chips
          before the first quiz pushed the results off the first screen. */}
      {showAllFilters && (
        <div className="space-y-3">
          {subjectChips.length > 3 && (
            <div className="flex flex-wrap gap-2" role="group" aria-label={isAr ? 'بقية المواد' : 'More subjects'}>
              {subjectChips.slice(3).map(sub => (
                <button key={`more-${sub}`} type="button" onClick={() => setSelectedSubject(selectedSubject === sub ? null : sub)}
                  className={`uipro-pill-badge min-h-8 max-w-full whitespace-normal text-start py-1.5 px-3.5 text-xs font-black cursor-pointer ${selectedSubject === sub ? 'bg-primary text-white' : 'bg-white dark:bg-slate-900/80 border border-slate-200/80 dark:border-slate-800 text-slate-600 dark:text-slate-400'}`}>
                  {sub}
                </button>
              ))}
            </div>
          )}
          <div className="flex flex-wrap items-center gap-2">
            <button
              onClick={() => setSelectedTag(null)}
              className={`uipro-pill-badge min-h-8 py-2 px-4 text-xs font-black transition-all cursor-pointer ${
                !selectedTag
                  ? 'bg-primary text-white shadow-md shadow-primary/25 scale-103'
                  : 'bg-white dark:bg-slate-900/80 border border-slate-200/80 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:border-primary/40 hover:text-primary'
              }`}
            >
              {isAr ? 'جميع الاختبارات' : 'All Quizzes'}
            </button>
            {tags.map(tag => (
              <button
                key={tag}
                onClick={() => setSelectedTag(selectedTag === tag ? null : tag)}
                className={`uipro-pill-badge min-h-8 py-2 px-4 text-xs font-black transition-all cursor-pointer ${
                  selectedTag === tag
                    ? 'bg-primary text-white shadow-md shadow-primary/25 scale-103'
                    : 'bg-white dark:bg-slate-900/80 border border-slate-200/80 dark:border-slate-800 text-slate-600 dark:text-slate-400 hover:border-primary/40 hover:text-primary'
                }`}
              >
                #{tag}
              </button>
            ))}
          </div>
        </div>
      )}

      {/* Quizzes Grid */}
      <div
        className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6 items-stretch justify-items-stretch content-start"
        data-testid="explore-grid"
        data-guide-content-ready={orderedQuizzes.length > 0 || !isLoading ? 'explore' : undefined}
        data-sort={sortMode}
      >
        {orderedQuizzes.map((quiz, idx) => (
          <InteractiveQuizCard
            key={quiz.id}
            quiz={quiz}
            idx={idx}
            isAr={isAr}
            t={translations[lang]}
            currentUserId={currentUserId}
            isAdmin={isAdmin}
            onEditQuiz={onEditQuiz}
            onDeleteClick={onDeleteClick}
            onStartQuiz={onStartQuiz}
            onShareQuiz={(id, title, desc) => {
              if (navigator.share) {
                navigator.share({ title, text: desc, url: getPublicQuizShareUrl(id, title, false, lang) });
              }
            }}
            onViewProfile={onViewProfile}
          />
        ))}
        {isLoading && quizzes.length === 0 && Array.from({ length: 6 }).map((_, index) => (
          <div
            key={`explore-skeleton-${index}`}
            aria-hidden="true"
            className="glass-card animate-pulse rounded-3xl border border-slate-200/60 bg-white/60 p-5 dark:border-slate-800 dark:bg-slate-900/40"
          >
            <div className="mb-3 h-4 w-2/3 rounded-full bg-slate-200/80 dark:bg-slate-700/60" />
            <div className="mb-2 h-3 w-full rounded-full bg-slate-200/60 dark:bg-slate-700/40" />
            <div className="h-3 w-1/2 rounded-full bg-slate-200/60 dark:bg-slate-700/40" />
          </div>
        ))}
        {!isLoading && filtered.length === 0 && (
          <div className="col-span-full py-16 bg-white/60 dark:bg-slate-900/40 border border-dashed border-slate-200 dark:border-slate-800 rounded-3xl text-center space-y-3 max-w-md mx-auto w-full p-8">
            <Search className="w-10 h-10 mx-auto text-slate-400" />
            <h4 className="font-display font-black text-sm text-slate-800 dark:text-slate-200">
              {hasActiveFilters
                ? (isAr ? 'لم نجد أي اختبار يطابق هذا البحث' : 'No matching quizzes found')
                : (isAr ? 'لا توجد اختبارات عامة بعد' : 'No public quizzes yet')}
            </h4>
            <p className="text-xs text-slate-400">
              {hasActiveFilters
                ? (isAr ? 'لا يوجد اختبار يطابق الفلاتر المختارة. جرّب كلمة بحث أخرى، أو امسح كل الفلاتر وابدأ من جديد.' : 'The filters you picked do not match anything together. Try a different search term, or clear all filters and start again.')
                : (isAr ? 'أول اختبار يُنشر هينزل هنا فورًا.' : 'The first published quiz will appear here.')}
            </p>
            {hasActiveFilters && (
              <button type="button" onClick={() => { setSearch(''); setSelectedTag(null); setSelectedSubject(null); }} className="uipro-btn-tactile text-xs font-black text-primary hover:underline">
                {isAr ? 'امسح كل الفلاتر' : 'Clear all filters'}
              </button>
            )}
          </div>
        )}
      </div>
    </div>
  );
}
