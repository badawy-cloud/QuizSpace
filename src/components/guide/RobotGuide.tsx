import React, { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ArrowLeft, ArrowRight, X } from 'lucide-react';
import { guideSelector, type GuideMode, type GuideStep, type GuideUpdate } from '../../lib/appGuide';
import { RobotModel, type RobotPose } from './RobotModel';
import { RobotGlyph } from './RobotGlyph';
import { setGuideOverlayOpen } from './guideBus';
import { waitForAnyElement } from './waitForTarget';

interface RobotGuideProps {
  mode: GuideMode;
  cards: Card[];
  lang: 'ar' | 'en';
  onShown: () => void;
}

// A single step whose element is not on the page yet gets this long before the step is skipped.
const STEP_CEILING_MS = 6000;
const MARGIN = 12;
const GAP = 14;
const PAD = 6;

type Card = GuideStep | GuideUpdate;

interface Box {
  top: number;
  left: number;
  width: number;
  height: number;
}

function toBox(el: HTMLElement): Box {
  const r = el.getBoundingClientRect();
  return { top: r.top, left: r.left, width: r.width, height: r.height };
}

/** Where the card goes: beside the lit element, on the side with room, never over it when any side has room. */
export function placeCard(target: Box, card: { width: number; height: number }, view: { width: number; height: number }, bottomReserve: number): { top: number; left: number } {
  const wide = view.width >= 640;
  const lit = { top: target.top - PAD, left: target.left - PAD, right: target.left + target.width + PAD, bottom: target.top + target.height + PAD };
  const clampX = (x: number) => Math.min(Math.max(MARGIN, x), view.width - card.width - MARGIN);
  const clampY = (y: number) => Math.min(Math.max(MARGIN + 64, y), view.height - bottomReserve - card.height);
  const centreX = clampX(target.left + target.width / 2 - card.width / 2);
  const roomBelow = view.height - bottomReserve - lit.bottom - GAP;
  const roomAbove = lit.top - GAP - (MARGIN + 64);
  const roomRight = view.width - lit.right - GAP - MARGIN;
  const roomLeft = lit.left - GAP - MARGIN;

  if (wide) {
    // Beside first: the robot stands next to the piece it is talking about.
    if (roomRight >= card.width || roomLeft >= card.width) {
      const useRight = roomRight >= roomLeft;
      return {
        top: clampY(target.top + target.height / 2 - card.height / 2),
        left: useRight ? lit.right + GAP : lit.left - GAP - card.width,
      };
    }
  }
  if (roomBelow >= card.height && roomBelow >= roomAbove) return { top: lit.bottom + GAP, left: centreX };
  if (roomAbove >= card.height) return { top: lit.top - GAP - card.height, left: centreX };
  if (roomBelow >= card.height) return { top: lit.bottom + GAP, left: centreX };
  // Nothing clears it (a tall element on a short screen): sit on the larger side and overlap only what we must.
  return roomBelow >= roomAbove ? { top: clampY(lit.bottom + GAP), left: centreX } : { top: clampY(lit.top - GAP - card.height), left: centreX };
}

export const RobotGuide: React.FC<RobotGuideProps> = ({ mode, cards, lang, onShown }) => {
  const isAr = lang === 'ar';
  const [closed, setClosed] = useState(false);
  const [index, setIndex] = useState(0);
  const [box, setBox] = useState<Box | null>(null);
  const [cardSize, setCardSize] = useState({ width: 360, height: 200 });
  const [view, setView] = useState(() => ({ width: window.innerWidth, height: window.innerHeight }));
  const cardRef = useRef<HTMLDivElement | null>(null);
  const cardSizeRef = useRef({ width: 360, height: 200 });
  const recorded = useRef(false);

  useEffect(() => {
    setGuideOverlayOpen(!closed);
    return () => setGuideOverlayOpen(false);
  }, [closed]);

  const close = useCallback(() => setClosed(true), []);

  useEffect(() => {
    if (closed) return;
    const onResize = () => setView({ width: window.innerWidth, height: window.innerHeight });
    onResize();
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, [closed]);

  useEffect(() => {
    if (closed) return;
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') close(); };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [closed, close]);

  const card = cards[Math.min(index, Math.max(0, cards.length - 1))];
  const [el, setEl] = useState<HTMLElement | null>(null);
  const [missing, setMissing] = useState(false);

  // Find the element this step is about. A tab can still be mounting, so watch for it instead of
  // giving up after a fixed number of looks; a step whose element never arrives is skipped.
  useEffect(() => {
    if (closed || !card) { setEl(null); setMissing(false); return; }
    const target = (card as GuideStep).target;
    if (!target) { setEl(null); setMissing(false); return; }
    let cancelled = false;
    setEl(null);
    setMissing(false);
    const wait = waitForAnyElement([guideSelector(target)], {
      timeoutMs: STEP_CEILING_MS,
      onFound: (found) => { if (!cancelled) setEl(found); },
      onTimeout: () => { if (!cancelled) setMissing(true); },
    });
    return () => { cancelled = true; wait.cancel(); };
  }, [closed, card]);

  // Next lands on the next step's element: a step whose element is not on this page is skipped.
  useEffect(() => {
    if (!missing) return;
    if (index < cards.length - 1) setIndex((i) => i + 1);
    else close();
  }, [missing, index, cards.length, close]);

  // Bring the lit element into view, then follow it while the page settles, scrolls or resizes.
  useEffect(() => {
    if (closed || !el) { setBox(null); return; }
    // Only scroll when the lit element is not already fully visible with room for the card.
    {
      const r = el.getBoundingClientRect();
      const reserve = window.innerWidth < 640 ? 84 : MARGIN;
      const safeTop = MARGIN + 64;
      const safeBottom = window.innerHeight - reserve;
      const visible = r.top >= safeTop && r.bottom <= safeBottom;
      const need = cardSizeRef.current.height + GAP + PAD;
      const roomy = window.innerWidth >= 640 || safeBottom - r.bottom >= need || r.top - safeTop >= need;
      if (!(visible && roomy)) {
        const smooth = !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
        if (window.innerWidth < 640) {
          // Put the element near the top so the card has room below it.
          window.scrollBy({ top: r.top - (safeTop + PAD), behavior: smooth ? 'smooth' : 'auto' });
        } else {
          el.scrollIntoView({ block: 'center', behavior: smooth ? 'smooth' : 'auto' });
        }
      }
    }
    let raf = 0;
    let stop = 0;
    let tick = 0;
    const measure = () => {
      const next = toBox(el);
      setBox((prev) =>
        prev && Math.abs(prev.top - next.top) < 0.5 && Math.abs(prev.left - next.left) < 0.5 && Math.abs(prev.width - next.width) < 0.5 && Math.abs(prev.height - next.height) < 0.5
          ? prev
          : next,
      );
      const width = window.innerWidth;
      const height = window.innerHeight;
      setView((prev) => (prev.width === width && prev.height === height ? prev : { width, height }));
    };
    const loop = () => { measure(); raf = requestAnimationFrame(loop); };
    loop();
    // The scroll animation settles within a moment. After that the element can still shift while the
    // page finishes loading (a web font swapping in moves everything under it), so keep following it
    // at a low rate instead of freezing on the first measurement.
    stop = window.setTimeout(() => { cancelAnimationFrame(raf); raf = 0; }, 900);
    tick = window.setInterval(measure, 400);
    const onMove = () => { if (!raf) measure(); };
    window.addEventListener('scroll', onMove, true);
    window.addEventListener('resize', onMove);
    return () => {
      cancelAnimationFrame(raf);
      window.clearTimeout(stop);
      window.clearInterval(tick);
      window.removeEventListener('scroll', onMove, true);
      window.removeEventListener('resize', onMove);
    };
  }, [closed, el, index]);

  useLayoutEffect(() => {
    if (!cardRef.current) return;
    const r = cardRef.current.getBoundingClientRect();
    cardSizeRef.current = { width: r.width, height: r.height };
    if (Math.abs(r.height - cardSize.height) > 1 || Math.abs(r.width - cardSize.width) > 1) setCardSize({ width: r.width, height: r.height });
  });

  useEffect(() => {
    if (closed || !cardRef.current || recorded.current) return;
    recorded.current = true;
    onShown();
  });

  if (closed || !card) return null;

  const last = index >= cards.length - 1;
  const heading = mode.kind === 'update' ? (isAr ? 'جديد في الصفحة دي' : 'New on this page') : null;
  const pose: RobotPose = mode.kind === 'update' ? (index === 0 ? 'dance' : 'yes') : index === 0 ? 'wave' : last ? 'thumbs' : 'yes';
  const Next = isAr ? ArrowLeft : ArrowRight;
  const spotlit = Boolean(el && box);
  const narrow = view.width < 640;
  // A step that explains a part of the page is never shown until that part is found and measured:
  // an unanchored card over a dimmed screen is the thing that made the guide look like it pointed at nothing.
  if ((card as GuideStep).target && !spotlit) return null;

  let style: React.CSSProperties;
  if (spotlit && box) {
    const pos = placeCard(box, { width: Math.min(cardSize.width, view.width - MARGIN * 2), height: cardSize.height }, view, narrow ? 84 : MARGIN);
    style = { top: pos.top, left: narrow ? MARGIN : pos.left, width: narrow ? view.width - MARGIN * 2 : undefined };
  } else {
    // A step about the page as a whole: a plain card, bottom right on a computer, a bottom sheet on a phone.
    style = narrow
      ? { left: MARGIN, right: MARGIN, bottom: 'calc(env(safe-area-inset-bottom) + 12px)' }
      : { right: 24, bottom: 24 };
  }

  const radius = el ? parseFloat(getComputedStyle(el).borderTopLeftRadius) || 0 : 0;

  return (
    <>
      {spotlit && box ? (
        <div
          aria-hidden="true"
          data-guide-spot=""
          className="pointer-events-none fixed z-[69] transition-[top,left,width,height] duration-300 ease-out"
          style={{
            top: box.top - PAD,
            left: box.left - PAD,
            width: box.width + PAD * 2,
            height: box.height + PAD * 2,
            borderRadius: radius + PAD,
            boxShadow: '0 0 0 2px #2AC3BB, 0 0 28px 4px rgba(42,195,187,0.35), 0 0 0 9999px rgba(3,23,23,0.8)',
          }}
        />
      ) : (
        <div aria-hidden="true" className="pointer-events-none fixed inset-0 z-[69] bg-[#031717]/80" />
      )}
      <div
        ref={cardRef}
        role="dialog"
        aria-live="polite"
        aria-label={isAr ? 'مرشد التطبيق' : 'App guide'}
        dir={isAr ? 'rtl' : 'ltr'}
        style={style}
        className={`fixed z-[70] flex items-end gap-3 rounded-3xl border border-[#2AC3BB]/40 bg-gradient-to-br from-[#072424]/95 to-[#031717]/95 p-3 shadow-2xl backdrop-blur-xl ${narrow ? '' : 'w-[26rem]'} ${spotlit ? 'transition-[top,left] duration-300 ease-out' : ''}`}
      >
        <RobotModel
          pose={pose}
          className="h-40 w-28 shrink-0 sm:h-44 sm:w-32"
          fallback={
            <div className="flex h-full w-full items-center justify-center rounded-2xl bg-[#2AC3BB]/10 ring-1 ring-inset ring-[#2AC3BB]/20">
              <RobotGlyph className="h-20 w-auto sm:h-24" />
            </div>
          }
        />
        <div className="min-w-0 flex-1 space-y-2 pb-1">
          <div className="flex items-start justify-between gap-2">
            <div className="space-y-0.5">
              {heading && <div className="text-[11px] font-black text-[#EE8361]">{heading}</div>}
              <h3 className="text-sm font-black leading-snug text-[#FCF6EE]">{isAr ? card.title.ar : card.title.en}</h3>
            </div>
            <button
              type="button"
              onClick={close}
              aria-label={isAr ? 'إغلاق' : 'Close'}
              className="rounded-full p-1 text-slate-400 transition hover:bg-white/10 hover:text-white"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
          <p className="text-[13px] font-semibold leading-relaxed text-slate-200">{isAr ? card.body.ar : card.body.en}</p>
          <div className="flex items-center justify-between gap-2 pt-1">
            <div className="flex items-center gap-1" aria-hidden="true">
              {cards.length > 1 && cards.map((_, i) => (
                <span key={i} className={`h-1.5 rounded-full transition-all ${i === index ? 'w-4 bg-[#2AC3BB]' : 'w-1.5 bg-white/25'}`} />
              ))}
            </div>
            <div className="flex items-center gap-1.5">
              {index > 0 && (
                <button
                  type="button"
                  onClick={() => setIndex((i) => Math.max(0, i - 1))}
                  className="rounded-xl px-2.5 py-2 text-xs font-bold text-slate-300 transition hover:bg-white/10 hover:text-white"
                >
                  {isAr ? 'السابق' : 'Back'}
                </button>
              )}
              <button
                type="button"
                onClick={() => (last ? close() : setIndex((i) => i + 1))}
                className="inline-flex items-center gap-1.5 rounded-xl bg-orange-600 px-3.5 py-2 text-xs font-black text-white shadow-lg transition hover:bg-orange-500 active:scale-95"
              >
                <span>{last ? (isAr ? 'فهمت' : 'Got it') : isAr ? 'التالي' : 'Next'}</span>
                {!last && <Next className="h-4 w-4" />}
              </button>
            </div>
          </div>
        </div>
      </div>
    </>
  );
};

export default RobotGuide;
