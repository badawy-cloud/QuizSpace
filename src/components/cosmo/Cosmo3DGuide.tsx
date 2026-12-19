import React, { useRef, useState } from 'react';
import { X, ArrowLeft } from 'lucide-react';
import gsap from 'gsap';
import { RobotModel } from '../guide/RobotModel';
import { useGuideOverlayOpen } from '../guide/guideBus';

type GuideRoom = 'spin' | 'secret' | 'memory' | 'leaderboard';

interface Cosmo3DGuideProps {
  onNavigateToTarget: (targetRoom: GuideRoom) => void;
  targetRoom?: GuideRoom;
  /**
   * The home page's daily box has not been opened yet. The robot then says where
   * the box is; it never opens the old gift-box room, which is gone from the hub.
   */
  boxWaiting?: boolean;
}

export const Cosmo3DGuide: React.FC<Cosmo3DGuideProps> = ({
  onNavigateToTarget,
  targetRoom = 'secret',
  boxWaiting = false,
}) => {
  const guideOpen = useGuideOverlayOpen();
  const [isVisible, setIsVisible] = useState(true);
  const [isCelebrating, setIsCelebrating] = useState(false);
  const containerRef = useRef<HTMLDivElement>(null);

  const actionText = 'العب كلمة السر';

  const handleActionClick = () => {
    setIsCelebrating(true);
    // GSAP celebration bounce
    if (containerRef.current) {
      gsap.to(containerRef.current, {
        scale: 1.05,
        duration: 0.3,
        yoyo: true,
        repeat: 1,
        onComplete: () => {
          onNavigateToTarget(targetRoom);
        },
      });
    } else {
      onNavigateToTarget(targetRoom);
    }
  };

  const handleDismiss = () => {
    if (containerRef.current) {
      gsap.to(containerRef.current, {
        scale: 0.8,
        opacity: 0,
        duration: 0.4,
        ease: 'power2.in',
        onComplete: () => setIsVisible(false),
      });
    } else {
      setIsVisible(false);
    }
  };

  // The tab guide is the same robot: while it is talking, this card steps aside so there is one guide on screen.
  if (!isVisible || guideOpen) return null;

  return (
    <div
      ref={containerRef}
      className="qs-dark-surface relative z-20 flex flex-col gap-2.5 rounded-3xl border border-[#2AC3BB]/40 bg-gradient-to-r from-[#031717]/95 via-[#072424]/95 to-[#007472]/80 p-3.5 sm:flex-row sm:items-center sm:gap-4 sm:p-5 shadow-2xl backdrop-blur-xl transition-all"
    >
      {/* On a phone the robot and what it says sit side by side, and the actions get their own
          row underneath; from sm up the wrapper dissolves and the card is the usual
          robot | speech | actions row. */}
      <div className="flex w-full items-center gap-3 sm:contents">
        {/* 3D Canvas Container */}
        <div className="relative h-20 w-20 shrink-0 overflow-visible cursor-grab active:cursor-grabbing sm:h-36 sm:w-36">
          <RobotModel
            pose={isCelebrating ? 'dance' : 'wave'}
            className="h-full w-full"
            fallback={<span className="text-5xl" aria-hidden="true">🤖</span>}
          />
          <div className="absolute -bottom-1 inset-x-0 mx-auto w-14 h-2 rounded-full bg-black/40 blur-xs" />
        </div>

        {/* Guide Speech */}
        <div className="min-w-0 flex-1 text-start space-y-1.5 sm:space-y-2">
        <div className="flex items-center justify-between gap-2">
          <div className="inline-flex items-center gap-1.5 rounded-full bg-[#031717]/55 px-2.5 py-0.5 text-xs font-black text-[#2AC3BB]">
            <span className="h-2 w-2 rounded-full bg-[#2AC3BB] animate-ping" />
            <span>مرشد الألعاب</span>
          </div>
          <button
            onClick={handleDismiss}
            className="rounded-full p-1 text-slate-400 hover:text-white hover:bg-white/10 transition"
            title="إخفاء مؤقت"
            aria-label="Dismiss guide"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <p className="text-sm font-bold leading-snug text-[#FCF6EE]">
          {boxWaiting
            ? 'صندوق هدايا النهاردة مستنيك في الصفحة الرئيسية. تعال نلعب كلمة السر الأول ونجمع نجوم؟'
            : 'كل مستوى بتخلصه في كلمة السر بيجيب نجوم، والنجوم بتتحوّل لعملات في المتجر.'}
        </p>
        </div>
      </div>

      {/* Actions */}
      <div className="flex w-full items-center justify-start gap-2 sm:w-auto sm:pt-0">
          <button
            onClick={handleActionClick}
            className="inline-flex items-center gap-2 rounded-xl bg-[#2AC3BB] px-4 py-2 text-xs font-black text-[#031717] shadow-lg shadow-[#2AC3BB]/25 transition hover:brightness-110 active:scale-95 cursor-pointer"
          >
            <span>{actionText}</span>
            <ArrowLeft className="h-4 w-4" />
          </button>
          <button
            onClick={handleDismiss}
            className="rounded-xl px-3 py-2 text-xs font-bold text-slate-300 hover:text-white hover:bg-white/10 transition cursor-pointer"
          >
            لاحقاً
          </button>
        </div>
    </div>
  );
};
