import React from 'react';
import {
  Atom,
  BookOpen,
  ChevronLeft,
  ChevronRight,
  Code2,
  Compass,
  Cpu,
  HelpCircle,
  History,
  Users,
} from 'lucide-react';
import type { Quiz } from '../../types';
import { quizQuestionCount } from '../../lib/quizQuestionCount';
import {
  RAIL_RESUME_DELAY_MS,
  RAIL_SPEED_PX_PER_SECOND,
  railAdvance,
  railCanScroll,
  railDirectionSign,
  railScrollState,
  railStep,
} from '../../lib/quizRail';

/** How many of the newest quizzes ride the row. The rest are a swipe away on the explore page. */
const RAIL_LIMIT = 10;

/** One colour family per subject, so a row of cards reads as a shelf of covers rather than a list. */
const CARD_LOOKS = [
  { background: 'linear-gradient(150deg,#0b6b6a 0%,#1ea79c 100%)' },
  { background: 'linear-gradient(150deg,#0f5f8a 0%,#2AC3BB 100%)' },
  { background: 'linear-gradient(150deg,#b8492a 0%,#EE8361 100%)' },
  { background: 'linear-gradient(150deg,#0e3f4a 0%,#1b7f8c 100%)' },
];

/** The page's own subject chips, reused so a card's icon matches the category it filters into. */
function subjectOf(quiz: Quiz) {
  const title = (quiz.title || '').toLowerCase();
  const description = (quiz.description || '').toLowerCase();
  if (/ذكاء|تقني|\bai\b/.test(title) || description.includes('ذكاء')) return { icon: Cpu, label: 'AI' };
  if (/فيزياء|علوم|طبي|science/.test(title) || description.includes('علوم')) return { icon: Atom, label: 'Science' };
  if (/برمج|code|python|web|react/.test(title)) return { icon: Code2, label: 'Coding' };
  if (/تاريخ|حضار|ثقاف|history/.test(title)) return { icon: History, label: 'History' };
  return { icon: BookOpen, label: 'General' };
}

function usePrefersReducedMotion(): boolean {
  const [reduced, setReduced] = React.useState(
    () => typeof window !== 'undefined' && Boolean(window.matchMedia?.('(prefers-reduced-motion: reduce)').matches),
  );
  React.useEffect(() => {
    const query = window.matchMedia?.('(prefers-reduced-motion: reduce)');
    if (!query) return undefined;
    const onChange = () => setReduced(query.matches);
    query.addEventListener?.('change', onChange);
    return () => query.removeEventListener?.('change', onChange);
  }, []);
  return reduced;
}

export interface LatestQuizzesRailProps {
  quizzes: Quiz[];
  isAr: boolean;
  /**
   * What a card tap does. It opens the quiz itself; handing in a different handler is the one-line
   * switch that sends every card to the explore page instead.
   */
  onOpenQuiz: (quizId: string) => void;
  /** The button under the row: the way to the full explore page. */
  onExplore: () => void;
}

/**
 * The newest quizzes in one row that drifts on its own: three across a phone, four from the desktop
 * width up. A finger swipes it, a pointer gets arrows, and the drift pauses for both.
 */
export default function LatestQuizzesRail({ quizzes, isAr, onOpenQuiz, onExplore }: LatestQuizzesRailProps) {
  const trackRef = React.useRef<HTMLDivElement>(null);
  const [edges, setEdges] = React.useState({ start: false, end: false });
  const reducedMotion = usePrefersReducedMotion();

  // Motion state lives in refs: the drift runs every frame and must never re-render the page.
  const heldRef = React.useRef(false);
  const resumeAtRef = React.useRef(0);
  const visibleRef = React.useRef(true);
  // The browser rounds scrollLeft to whole pixels, so the drift keeps its own fractional position
  // and writes the rounded value; without this, small per-frame steps would round away to nothing.
  const driftRef = React.useRef(0);
  const metricsRef = React.useRef({ step: 0, setWidth: 0, viewport: 0, rtl: false });

  const newest = React.useMemo(() => {
    const stamp = (quiz: Quiz) => {
      const value = quiz.createdAt ? new Date(quiz.createdAt).getTime() : 0;
      return Number.isFinite(value) ? value : 0;
    };
    // One card per quiz id: a catalog that repeats a row must not repeat the card.
    const unique = Array.from(new Map(quizzes.map((quiz) => [quiz.id, quiz])).values());
    return unique.sort((a, b) => stamp(b) - stamp(a)).slice(0, RAIL_LIMIT);
  }, [quizzes]);

  // Two copies of the same cards: the drift passes one set's width and lands on identical pixels.
  // Only when one set is wider than the row can show (four across at desktop width): with
  // four or fewer newest quizzes the clones sat beside the originals as visible duplicates
  // and the drift never ran, because the set already fits the viewport.
  const items = React.useMemo(
    () => (newest.length > 4 ? [...newest, ...newest] : newest),
    [newest],
  );

  const measure = React.useCallback(() => {
    const track = trackRef.current;
    if (!track) return;
    const card = track.querySelector<HTMLElement>('[data-rail-card]');
    const gap = Number.parseFloat(getComputedStyle(track).columnGap || '0') || 0;
    const step = railStep(card?.offsetWidth ?? 0, gap);
    metricsRef.current = {
      step,
      setWidth: step * newest.length,
      viewport: track.clientWidth,
      rtl: getComputedStyle(track).direction === 'rtl',
    };
  }, [newest.length]);

  const readEdges = React.useCallback(() => {
    const track = trackRef.current;
    if (!track) return;
    const state = railScrollState(track.scrollLeft, track.scrollWidth, track.clientWidth);
    const next = { start: railCanScroll(state, 'start'), end: railCanScroll(state, 'end') };
    // Identical edges must not schedule a render: the drift would turn that into a render per frame.
    setEdges((previous) => (previous.start === next.start && previous.end === next.end ? previous : next));
  }, []);

  React.useEffect(() => {
    const track = trackRef.current;
    if (!track) return undefined;
    measure();
    readEdges();

    let queued = false;
    const onScroll = () => {
      if (queued) return;
      queued = true;
      window.requestAnimationFrame(() => {
        queued = false;
        readEdges();
      });
    };
    const onResize = () => {
      measure();
      readEdges();
    };

    track.addEventListener('scroll', onScroll, { passive: true });
    window.addEventListener('resize', onResize);
    const observer = typeof IntersectionObserver === 'undefined' ? null : new IntersectionObserver(
      ([entry]) => { visibleRef.current = entry.isIntersecting; },
      { rootMargin: '120px' },
    );
    observer?.observe(track);

    return () => {
      track.removeEventListener('scroll', onScroll);
      window.removeEventListener('resize', onResize);
      observer?.disconnect();
    };
  }, [measure, readEdges]);

  // The drift itself: the track's own scroll offset moves one frame at a time, so nothing is
  // resized or re-laid-out and the page keeps its layout. It stops for reduced motion, for a
  // finger or a pointer on the row, and while the row is off screen.
  React.useEffect(() => {
    if (reducedMotion || newest.length < 2) return undefined;
    let frame = 0;
    let last = 0;
    const tick = (now: number) => {
      frame = window.requestAnimationFrame(tick);
      if (!last) {
        last = now;
        return;
      }
      const elapsed = Math.min(now - last, 64);
      last = now;
      const track = trackRef.current;
      if (!track || heldRef.current || document.hidden || !visibleRef.current) return;
      if (now < resumeAtRef.current) return;
      const { setWidth, viewport, rtl } = metricsRef.current;
      if (!setWidth || setWidth <= viewport + 8) return;
      const delta = ((rtl ? -1 : 1) * RAIL_SPEED_PX_PER_SECOND * elapsed) / 1000;
      const actual = track.scrollLeft;
      // Someone else moved the track (a swipe, an arrow): carry on from where they left it.
      if (Math.abs(actual - driftRef.current) > 2) driftRef.current = actual;
      driftRef.current = railAdvance(driftRef.current, delta, setWidth);
      if (Math.round(driftRef.current) !== Math.round(actual)) track.scrollLeft = driftRef.current;
    };
    frame = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(frame);
  }, [reducedMotion, newest.length]);

  const pauseAfterInteraction = (delay = RAIL_RESUME_DELAY_MS) => {
    resumeAtRef.current = (typeof performance !== 'undefined' ? performance.now() : Date.now()) + delay;
  };

  const shift = (direction: 1 | -1) => {
    const track = trackRef.current;
    if (!track) return;
    const card = track.querySelector<HTMLElement>('[data-rail-card]');
    const gap = Number.parseFloat(getComputedStyle(track).columnGap || '0') || 0;
    const step = railStep(card?.offsetWidth ?? track.clientWidth / 3, gap);
    const rtl = getComputedStyle(track).direction === 'rtl';
    pauseAfterInteraction(RAIL_RESUME_DELAY_MS + 400);
    track.scrollBy({ left: railDirectionSign(rtl, direction) * step, behavior: reducedMotion ? 'auto' : 'smooth' });
  };

  if (newest.length === 0) return null;

  const PreviousIcon = isAr ? ChevronRight : ChevronLeft;
  const NextIcon = isAr ? ChevronLeft : ChevronRight;

  return (
    <section className="mx-auto mb-10 max-w-5xl px-4 sm:px-6 lg:px-8" aria-labelledby="home-latest-quizzes">
      <div className="mb-4 flex items-end justify-between gap-3">
        <div className="min-w-0 text-end">
          <span className="inline-flex items-center gap-1.5 rounded-full bg-[#EE8361]/12 px-2.5 py-1 text-[11px] font-black text-[#b8492a] dark:bg-[#EE8361]/15 dark:text-[#EE8361]">
            <Compass className="h-3 w-3" />
            {isAr ? 'جديد على المنصة' : 'Just published'}
          </span>
          <h2 id="home-latest-quizzes" className="mt-2 text-xl font-black tracking-tight text-slate-950 dark:text-[#FCF6EE] sm:text-2xl">
            {isAr ? 'أحدث الاختبارات' : 'Newest quizzes'}
          </h2>
        </div>

        {/* A pointer needs an arrow; a finger swipes. The arrows stay out of the phone layout. */}
        <div className="hidden shrink-0 items-center gap-2 sm:flex">
          <button
            type="button"
            onClick={() => shift(-1)}
            disabled={!edges.start}
            aria-label={isAr ? 'الاختبارات السابقة' : 'Previous quizzes'}
            className="flex h-10 w-10 items-center justify-center rounded-full border border-slate-200 bg-white/80 text-slate-700 shadow-sm transition hover:-translate-y-0.5 hover:border-[#2AC3BB] disabled:cursor-not-allowed disabled:opacity-40 disabled:hover:translate-y-0 dark:border-white/10 dark:bg-slate-900/70 dark:text-slate-200"
          >
            <PreviousIcon className="h-5 w-5" />
          </button>
          <button
            type="button"
            onClick={() => shift(1)}
            disabled={!edges.end}
            aria-label={isAr ? 'الاختبارات التالية' : 'Next quizzes'}
            className="flex h-10 w-10 items-center justify-center rounded-full border border-slate-200 bg-white/80 text-slate-700 shadow-sm transition hover:-translate-y-0.5 hover:border-[#2AC3BB] disabled:cursor-not-allowed disabled:opacity-40 disabled:hover:translate-y-0 dark:border-white/10 dark:bg-slate-900/70 dark:text-slate-200"
          >
            <NextIcon className="h-5 w-5" />
          </button>
        </div>
      </div>

      <div
        ref={trackRef}
        role="group"
        aria-label={isAr ? 'أحدث الاختبارات' : 'Newest quizzes'}
        onPointerEnter={(event) => { if (event.pointerType === 'mouse') heldRef.current = true; }}
        onPointerLeave={() => { heldRef.current = false; pauseAfterInteraction(); }}
        onPointerDown={() => { heldRef.current = true; }}
        onPointerUp={() => { heldRef.current = false; pauseAfterInteraction(); }}
        onPointerCancel={() => { heldRef.current = false; pauseAfterInteraction(); }}
        onTouchStart={() => { heldRef.current = true; }}
        onTouchEnd={() => { heldRef.current = false; pauseAfterInteraction(); }}
        onWheel={() => pauseAfterInteraction(900)}
        onFocus={() => { heldRef.current = true; }}
        onBlur={() => { heldRef.current = false; pauseAfterInteraction(); }}
        data-rail-track
        className="flex gap-3 overflow-x-auto overscroll-x-contain pb-2 [scrollbar-width:none] [&::-webkit-scrollbar]:hidden md:gap-4 [--rail-fade:8px] md:[--rail-fade:12px] [mask-image:linear-gradient(to_right,transparent_0,black_var(--rail-fade),black_calc(100%_-_var(--rail-fade)),transparent_100%)] [-webkit-mask-image:linear-gradient(to_right,transparent_0,black_var(--rail-fade),black_calc(100%_-_var(--rail-fade)),transparent_100%)]"
      >
        {items.map((quiz, index) => {
          const subject = subjectOf(quiz);
          const SubjectIcon = subject.icon;
          const questions = quizQuestionCount(quiz);
          const plays = quiz.totalPlays || 0;
          const look = CARD_LOOKS[(index % newest.length) % CARD_LOOKS.length];
          const isClone = index >= newest.length;
          return (
            <button
              key={`${quiz.id}-${index}`}
              type="button"
              data-rail-card
              onClick={() => onOpenQuiz(quiz.id)}
              aria-hidden={isClone || undefined}
              tabIndex={isClone ? -1 : undefined}
              aria-label={`${quiz.title}${questions ? (isAr ? ` — ${questions} سؤالاً` : ` — ${questions} questions`) : ''}`}
              className="group relative flex aspect-[4/5] w-[calc((100%-1.5rem)/3)] shrink-0 flex-col items-start overflow-hidden rounded-[22px] p-2.5 text-start shadow-[0_10px_26px_rgba(15,23,42,0.14)] ring-1 ring-white/15 transition duration-300 hover:-translate-y-1 hover:shadow-[0_16px_34px_rgba(15,23,42,0.22)] focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#2AC3BB] sm:rounded-[26px] sm:p-3 md:aspect-[4/3] md:w-[calc((100%-3rem)/4)]"
              style={{ background: look.background }}
            >
              <span aria-hidden="true" className="pointer-events-none absolute -end-6 -top-8 h-20 w-20 rounded-full bg-white/15 blur-xl" />
              <span className="relative flex h-8 w-8 items-center justify-center rounded-xl bg-white/20 text-white ring-1 ring-white/25 sm:h-9 sm:w-9">
                <SubjectIcon className="h-4 w-4 sm:h-[18px] sm:w-[18px]" strokeWidth={2.3} />
              </span>

              <span className="relative mt-auto block w-full">
                <span dir="auto" className="line-clamp-2 text-[12px] font-black leading-[1.35] text-white sm:text-[13px] md:text-sm">{quiz.title}</span>
                <span className="mt-1.5 flex items-center gap-2 text-[10px] font-black text-white/85 sm:text-[11px]">
                  {questions > 0 && (
                    <span className="inline-flex items-center gap-0.5">
                      <HelpCircle className="h-2.5 w-2.5" />
                      {questions}
                    </span>
                  )}
                  {plays > 0 && (
                    <span className="inline-flex items-center gap-0.5">
                      <Users className="h-2.5 w-2.5" />
                      {plays.toLocaleString('en-US')}
                    </span>
                  )}
                </span>
              </span>
            </button>
          );
        })}
      </div>

      <div className="mt-6 flex justify-center">
        <button
          type="button"
          onClick={onExplore}
          className="group inline-flex w-full max-w-sm items-center justify-center gap-2 rounded-full bg-[#EE8361] px-7 py-3.5 text-sm font-black text-[#14100c] shadow-lg shadow-[#EE8361]/25 transition duration-200 hover:-translate-y-0.5 hover:brightness-110 active:scale-[0.98] sm:w-auto sm:px-9"
        >
          <Compass className="h-[18px] w-[18px]" strokeWidth={2.4} />
          <span>{isAr ? 'استكشاف الاختبارات الجديدة' : 'Explore new quizzes'}</span>
          <NextIcon className="h-4 w-4 transition-transform duration-200 group-hover:-translate-x-0.5" />
        </button>
      </div>
    </section>
  );
}
