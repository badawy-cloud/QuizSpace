// كوزمو — ماسكوت المنصة: ولد كرتوني ثلاثي الأبعاد ناعم (شعر بني،
// تيشيرت مرجاني، بنطلون كريمي)، صورة شفافة لكل حالة في
// public/mascot/<state>.webp والحركة CSS فوقها — نفس صور الأبلكيشن.
//
// الشكل الافتراضي دائري زي الأفاتار في كل مكان (الاختبار، الألعاب،
// الرئيسية)؛ circular={false} بترجع الجسم الكامل.
// الاستخدام: <CosmoMascot state="celebrate" size={96} />
// حالات الاحتفال والغلط بترجع لوحدها لـ idle بعد شوية (autoReturn)،
// وكل الحركة بتقف مع prefers-reduced-motion.
import React, { useEffect, useState } from 'react';
import { usePrefersReducedMotion } from '../../hooks/usePrefersReducedMotion';
import './mascot.css';

export type MascotState =
  | 'idle' // هادي، بيتنفس
  | 'welcome' // بيلوّح
  | 'thinking' // بيفكّر (تحميل/ذكاء اصطناعي)
  | 'waiting' // مستني (ساعة)
  | 'celebrate' // إجابة صح: بيسقّف وكونفيتي، وبيرجع idle لوحده
  | 'wrong' // إجابة غلط: علامة × وهزّة، وبيرجع idle لوحده
  | 'sad' // زعلان ودمعة على خده
  | 'win' // كسب: ناطط بالكاس
  | 'lose' // خسر: مكتئب تحت المطر
  | 'streak' // سلسلة صح: شعلة فوق راسه
  | 'success' // إنجاز/مرحلة مهمة: إبهام لفوق وعلامة صح
  | 'error' // خطأ: مثلث تنبيه وإيديه على خدوده
  | 'empty' // فاضي: واقف في صندوق فاضي وبيهز كتافه
  | 'sleep'; // نايم: عينيه مقفولة وZzz طالعة (انتظار طويل/أوفلاين)

export const MASCOT_STATES: MascotState[] = [
  'idle', 'welcome', 'thinking', 'waiting', 'celebrate', 'wrong', 'sad',
  'win', 'lose', 'streak', 'success', 'error', 'empty', 'sleep',
];

const LABELS: Record<MascotState, string> = {
  idle: 'كوزمو هادي',
  welcome: 'كوزمو بيرحّب بيك',
  thinking: 'كوزمو بيفكّر',
  waiting: 'كوزمو مستني',
  celebrate: 'كوزمو بيسقّف لك، إجابة صحيحة',
  wrong: 'كوزمو بيقول الإجابة غلط',
  sad: 'كوزمو زعلان',
  win: 'كوزمو بيحتفل بالفوز',
  lose: 'كوزمو زعلان على الخسارة',
  streak: 'كوزمو مولّع، سلسلة إجابات صحيحة',
  success: 'كوزمو بيحتفل بإنجاز',
  error: 'كوزمو بينبّه إن فيه خطأ',
  empty: 'كوزمو بيقول مفيش حاجة هنا',
  sleep: 'كوزمو نايم ومستني',
};

const base = (import.meta.env.BASE_URL || '/').replace(/\/?$/, '/');
export const mascotImageUrl = (state: MascotState) => `${base}mascot/${state}.webp`;

// فيديو الحالة المتحرك (نفس شخصية الأفاتار): بيشتغل مرة واحدة وبعدين
// يرجع لصورة idle — من غير loop يقفز. الزعل/الغلط لسه على الصورة لحد
// ما فيديو الزعل يجهز.
const MASCOT_VIDEOS: Partial<Record<MascotState, string>> = {
  idle: 'idle.mp4',
  welcome: 'waking.mp4',
  thinking: 'working.mp4',
  waiting: 'working.mp4',
  celebrate: 'celebrate-clap.mp4',
  win: 'level-up.mp4',
  streak: 'level-up.mp4',
  success: 'level-up.mp4',
};

export const mascotVideoUrl = (state: MascotState) =>
  MASCOT_VIDEOS[state] ? `${base}mascot/videos/${MASCOT_VIDEOS[state]}` : null;

export interface CosmoMascotProps {
  state?: MascotState;
  /** قطر الدايرة بالنقاط؛ وفي الشكل الكامل العرض والارتفاع بنسبة 800/640. */
  size?: number;
  /** دايرة أفاتار (الافتراضي في كل الأسطح) ولا الجسم الكامل. */
  circular?: boolean;
  /** لو true (الافتراضي) حالات celebrate/wrong بترجع idle بعد 2.6 ثانية. */
  autoReturn?: boolean;
  onReturnedToIdle?: () => void;
  className?: string;
  /** false = الصورة الثابتة بس (من غير فيديو): لصفوف الرسايل الكتير،
      عشان كل صف ما يشغّلش فيديو لوحده. حركة التنفس CSS بتفضل شغالة. */
  animated?: boolean;
}

export function CosmoMascot({
  state = 'idle',
  size = 128,
  circular = true,
  autoReturn = true,
  onReturnedToIdle,
  className,
  animated = true,
}: CosmoMascotProps) {
  const [returned, setReturned] = useState(false);
  const [videoDone, setVideoDone] = useState(false);
  // حيّ: لو المستخدم بدّل إعداد تقليل الحركة والمحادثة مفتوحة، الحركة تقف فورًا.
  const reduceMotion = usePrefersReducedMotion() || !animated;

  useEffect(() => {
    setReturned(false);
    setVideoDone(false);
    if (!autoReturn || (state !== 'celebrate' && state !== 'wrong')) return;
    // حالة ليها فيديو: الرجوع لما الفيديو يخلص، مش بمؤقّت.
    if (mascotVideoUrl(state) && !reduceMotion) return;
    const timer = window.setTimeout(() => {
      setReturned(true);
      onReturnedToIdle?.();
    }, 2600);
    return () => window.clearTimeout(timer);
    // onReturnedToIdle مش في الاعتماديات عمدًا: تغيير الكول باك مش لازم
    // يعيد تشغيل المؤقّت ويأخّر الرجوع.
  }, [state, autoReturn, reduceMotion]);

  const shown: MascotState = returned ? 'idle' : state;

  return (
    <span
      className={`qs-mascot qs-mascot--${shown}${circular ? ' qs-mascot--circle' : ''}${className ? ` ${className}` : ''}`}
      style={{ width: size, height: circular ? size : (size * 800) / 640 }}
      data-mascot-state={shown}
    >
      {mascotVideoUrl(shown) && !reduceMotion && !videoDone ? (
        <video
          key={`video-${shown}`}
          className="qs-mascot-img qs-mascot-video"
          src={mascotVideoUrl(shown) ?? undefined}
          poster={mascotImageUrl(shown)}
          width={size}
          height={circular ? size : (size * 800) / 640}
          autoPlay
          muted
          playsInline
          preload="auto"
          aria-label={LABELS[shown]}
          onEnded={() => {
            setVideoDone(true);
            if (autoReturn && (state === 'celebrate' || state === 'wrong')) {
              setReturned(true);
              onReturnedToIdle?.();
            }
          }}
          onError={() => setVideoDone(true)}
        />
      ) : (
        <img
          key={shown}
          className="qs-mascot-img"
          src={mascotImageUrl(shown)}
          alt={LABELS[shown]}
          width={size}
          height={circular ? size : (size * 800) / 640}
          draggable={false}
        />
      )}
    </span>
  );
}

export default CosmoMascot;
