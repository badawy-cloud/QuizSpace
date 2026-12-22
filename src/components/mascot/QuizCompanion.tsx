/**
 * كوزمو في لاعب الاختبار.
 *
 * اللي بيحصل، بالترتيب:
 *  - `working`: طول ما المستخدم بيفكر في السؤال، كوزمو شغال على لابتوبه.
 *    الشغل مش clip واحد بيلف على الفاضي: بيكتب شوية (3.4–5.6 ثانية) وبعدين
 *    يوقف يفكر (1.1–2.7 ثانية) وبعدين يكمّل، والإيقاع بيتولّد لكل سؤال لوحده
 *    فمستحيل يتكرر زي ما هو. النقط اللي على المكتب بتضوي بترتيب بالساعة
 *    الحقيقية، فهي دليل إن الوقت ماشي فعلاً.
 *  - `stopped`: أول ما يختار إجابة، الحركة بتقف في نفس اللحظة (الفيديو
 *    بيتعمله pause، مش بيتغيّر بمؤقّت).
 *  - `analysing`: بيراجع الورقة — مسحة بتمسح على حرف اختياره.
 *  - `right` / `wrong` / `failed`: يفرح أو يزعل أو ينبّه.
 *
 * كل التوقيت من `performance.now()` بالمللي ثانية الحقيقية، مش من عدد
 * الفريمات: لو التاب اتجمّد أو المستخدم رجع بعد دقيقة، المرحلة بتتحسب من
 * الوقت اللي عدّ فعلاً. والحكم مابيظهرش قبل ما التحليل ياخد وقته (900ms)
 * حتى لو السيرفر رد أسرع من كده، عشان العين تلحق تشوف إنه حلّل.
 */
import React, { useEffect, useMemo, useRef } from 'react';
import { mascotImageUrl } from './CosmoMascot';
import './quizCompanion.css';

export type CompanionPhase =
  | 'working' // المستخدم بيفكر وكوزمو بيشتغل
  | 'stopped' // اختار: الحركة وقفت
  | 'analysing' // بيراجع اختياره
  | 'resting' // اتسجّل من غير حكم (اختبار اليوم) — كوزمو هادي
  | 'right'
  | 'wrong'
  | 'failed';

/** وقفة قصيرة بعد الاختيار: الحركة بتقف الأول، وبعدين التحليل يبدأ. */
export const COMPANION_STOP_MS = 240;
/** أقل مدة حقيقية بيبان فيها التحليل، حتى لو الحكم رجع أسرع من كده. */
export const COMPANION_ANALYSE_FLOOR_MS = 900;

const BASE = (import.meta.env.BASE_URL || '/').replace(/\/?$/, '/');
const WORKING_VIDEO = `${BASE}mascot/videos/working.mp4`;

const STILL_FOR_PHASE: Record<CompanionPhase, 'thinking' | 'celebrate' | 'wrong' | 'error' | 'idle'> = {
  working: 'thinking',
  stopped: 'thinking',
  analysing: 'thinking',
  resting: 'idle',
  right: 'celebrate',
  wrong: 'wrong',
  failed: 'error',
};

const LABEL_FOR_PHASE: Record<CompanionPhase, string> = {
  working: 'كوزمو بيحل معاك',
  stopped: 'كوزمو وقف يبص على اختيارك',
  analysing: 'كوزمو بيراجع اختيارك',
  resting: 'كوزمو مستني السؤال اللي بعده',
  right: 'كوزمو فرحان إن الإجابة صح',
  wrong: 'كوزمو زعلان إن الإجابة غلط',
  failed: 'كوزمو مش عارف يتأكد من الإجابة',
};

/** نتيجة السؤال من غير ما نغيّر معنى الحالات اللي اللاعب بيستخدمها. */
export type CompanionOutcome =
  | 'none'
  | 'pending'
  | 'correct'
  | 'wrong'
  | 'failed'
  | 'recorded'; // اتسجّل بس ومفيش تصحيح (اختبار اليوم)

const settledPhase = (outcome: CompanionOutcome): CompanionPhase | null => {
  if (outcome === 'correct') return 'right';
  if (outcome === 'wrong') return 'wrong';
  if (outcome === 'failed') return 'failed';
  return null;
};

export interface AnswerCompanionOptions {
  /** السؤال الحالي؛ تغييره بيرجّع كوزمو للشغل من الأول. */
  questionKey: string | number;
  /** وقت الاختيار بالساعة الحقيقية (`performance.now()`)، أو null لو لسه مفيش اختيار. */
  pickedAt: number | null;
  outcome: CompanionOutcome;
}

/**
 * ماكينة المراحل. كل حاجة بتتحسب من فرق الوقت الحقيقي عن لحظة الاختيار،
 * والمؤقّتات بتتضبط على المتبقي بالمللي ثانية — فمفيش مرحلة بتتخطى أو
 * تتكرر لما الفريمات تتأخر.
 */
export function useAnswerCompanion({
  questionKey,
  pickedAt,
  outcome,
}: AnswerCompanionOptions): CompanionPhase {
  const [phase, setPhase] = React.useState<CompanionPhase>(() => settledPhase(outcome) ?? 'working');

  useEffect(() => {
    if (pickedAt === null) {
      // سؤال محفوظ من قبل كده: مفيش اختيار جديد، فبنعرض الحكم على طول.
      setPhase(settledPhase(outcome) ?? 'working');
      return;
    }

    const now = performance.now();
    const settle = settledPhase(outcome);
    const analysingAt = pickedAt + COMPANION_STOP_MS;
    // اللي بيتسجّل من غير تصحيح مابيعديش على التحليل: بيقف وبس.
    const restAt = analysingAt;
    const readyAt = analysingAt + COMPANION_ANALYSE_FLOOR_MS;
    if (outcome === 'recorded') {
      if (now < restAt) {
        setPhase('stopped');
        const timer = window.setTimeout(() => setPhase('resting'), restAt - now);
        return () => window.clearTimeout(timer);
      }
      setPhase('resting');
      return;
    }
    // لو الحكم جه بعد ما التحليل خد وقته، بيتعرض على طول؛ لو جه بدري،
    // بيستنى لحد ما الـ900ms تخلص.
    const reactAt = settle ? Math.max(now, readyAt) : Number.POSITIVE_INFINITY;
    const timers: number[] = [];

    if (now < analysingAt) {
      setPhase('stopped');
      timers.push(window.setTimeout(() => setPhase('analysing'), analysingAt - now));
    } else {
      setPhase(settle && now >= readyAt ? settle : 'analysing');
    }

    if (settle && reactAt > now) {
      timers.push(window.setTimeout(() => setPhase(settle), reactAt - now));
    }

    return () => timers.forEach((id) => window.clearTimeout(id));
  }, [questionKey, pickedAt, outcome]);

  return phase;
}

/** إيقاع الشغل: فترات كتابة وفترات وقفة تفكير، متولّدة لكل سؤال لوحده. */
function workSegments(seed: number): Array<{ from: number; to: number }> {
  let state = (Math.abs(seed) || 1) % 2147483647;
  const next = () => {
    state = (state * 16807) % 2147483647;
    return state / 2147483647;
  };
  const segments: Array<{ from: number; to: number }> = [];
  let at = 0;
  while (at < 180000) {
    const typing = 3400 + next() * 2200;
    segments.push({ from: at, to: at + typing });
    at += typing + 1100 + next() * 1600;
  }
  return segments;
}

function seedFrom(key: string | number): number {
  const text = String(key);
  let hash = 7;
  for (let i = 0; i < text.length; i++) hash = (hash * 31 + text.charCodeAt(i)) % 2147483647;
  return hash;
}

export interface QuizCompanionProps {
  phase: CompanionPhase;
  /** مفتاح السؤال: بيولّد إيقاع شغل مختلف لكل سؤال. */
  questionKey?: string | number;
  /** حرف الاختيار اللي المستخدم اختاره، بيظهر على ورقة التحليل. */
  pickLabel?: string | null;
  /** سلسلة إجابات صح: رشّة أكبر شوية. */
  streak?: boolean;
  /** عرض البطاقة بالنقاط. */
  size?: number;
  className?: string;
}

export function QuizCompanion({
  phase,
  questionKey = 0,
  pickLabel = null,
  streak = false,
  size = 116,
  className,
}: QuizCompanionProps) {
  const rootRef = useRef<HTMLDivElement>(null);
  const videoRef = useRef<HTMLVideoElement>(null);
  const dotsRef = useRef<HTMLDivElement>(null);
  const phaseStartRef = useRef(0);

  const segments = useMemo(() => workSegments(seedFrom(questionKey)), [questionKey]);
  const reducedMotion =
    typeof window !== 'undefined' &&
    typeof window.matchMedia === 'function' &&
    window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  useEffect(() => {
    phaseStartRef.current = performance.now();
  }, [phase]);

  // كل الحركة المتعلّقة بالوقت بتتقرأ من الساعة هنا: مفيش أي عدّاد فريمات.
  useEffect(() => {
    if (reducedMotion) return;
    let frame = 0;
    const tick = () => {
      const elapsed = performance.now() - phaseStartRef.current;
      const root = rootRef.current;

      if (phase === 'working' && videoRef.current) {
        const video = videoRef.current;
        const typing = segments.some((s) => elapsed >= s.from && elapsed < s.to);
        if (typing && video.paused) void video.play().catch(() => {});
        if (!typing && !video.paused) video.pause();
        const dots = dotsRef.current?.children;
        if (dots) {
          const active = Math.floor(elapsed / 420) % 3;
          for (let i = 0; i < dots.length; i++) {
            (dots[i] as HTMLElement).style.opacity = i === active ? '1' : '0.22';
          }
        }
      }

      if (phase === 'analysing' && root) {
        // مسحتين كاملين في 1.7 ثانية، وبعدها المسحة بتستقر في النص.
        const pass = 1700;
        const progress = elapsed < pass * 2 ? (elapsed % pass) / pass : 0.5;
        root.style.setProperty('--qc-scan-y', `${progress * 74}%`);
      }

      frame = window.requestAnimationFrame(tick);
    };
    frame = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(frame);
  }, [phase, segments, reducedMotion]);

  // الوقوف لازم يكون فوري: مش بنستنى أي مؤقّت، وبننده pause على طول
  // (لو كان واقف أصلاً النداء مالهوش أثر).
  useEffect(() => {
    if (phase === 'stopped') videoRef.current?.pause();
  }, [phase]);

  const still = STILL_FOR_PHASE[phase];
  const showVideo = (phase === 'working' || phase === 'stopped') && !reducedMotion;
  const showDots = phase === 'working';
  const showScan = phase === 'analysing' && !reducedMotion;
  const showChip = phase === 'analysing' && Boolean(pickLabel);
  // الصور نفسها فيها علامة الغلط (×) والتنبيه (!)، فبنحط علامتنا للصح
  // بس عشان مايبقاش فيه علامتين على نفس الحالة.
  const mark = phase === 'right' ? '✓' : null;

  return (
    <div
      ref={rootRef}
      className={`qc qc--${phase}${className ? ` ${className}` : ''}`}
      style={{ '--qc-size-prop': `${size}px` } as React.CSSProperties}
      data-companion-phase={phase}
      role="img"
      aria-label={LABEL_FOR_PHASE[phase]}
    >
      <div className="qc__stage">
      <div className="qc__desk" />

      <div className="qc__figure">
        {showVideo ? (
          <video
            ref={videoRef}
            key="work-video"
            src={WORKING_VIDEO}
            muted
            playsInline
            preload="auto"
            autoPlay
            disablePictureInPicture
          />
        ) : (
          <img key={still} src={mascotImageUrl(still)} alt="" draggable={false} />
        )}
      </div>

      {showDots && (
        <div className="qc__dots" ref={dotsRef}>
          <i />
          <i />
          <i />
        </div>
      )}

      {showScan && <div className="qc__scan" />}
      {showChip && <div className="qc__chip">{pickLabel}</div>}

      {phase === 'right' && (
        <div className="qc__burst" aria-hidden="true">
          {(streak ? [0, 36, 72, 108, 144, 180, 216, 252, 288, 324] : [0, 60, 120, 180, 240, 300]).map((angle) => (
            <span key={angle} style={{ '--qc-a': `${angle}deg` } as React.CSSProperties} />
          ))}
        </div>
      )}

      {mark && <div className="qc__mark">{mark}</div>}
      </div>
    </div>
  );
}

export default QuizCompanion;
