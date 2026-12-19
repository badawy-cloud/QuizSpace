import React, { useState, useEffect, useRef } from 'react';
import confetti from 'canvas-confetti';
import gsap from 'gsap';
import { ArrowLeft, Clock, CheckCircle2, Gift, Star, Trophy } from 'lucide-react';
import { QuizSpacePointsToken, QuizSpaceCoinsToken, QuizSpaceChestToken } from '../brand/QuizSpaceTokens';
import { claimDailyRewardBox, type RewardRarity } from '../../lib/db';
import { QuizGiftBox } from './QuizGiftBox';

interface MysteryChestRoomProps {
  isDailyClaimed: boolean;
  onBackToLobby: () => void;
  onRewardClaimed: () => void;
  streakDays?: number;
  /** What today's claim already paid, from the server, when it is already spent. */
  claimedReward?: {
    points: number;
    coins: number;
    rarity?: RewardRarity | null;
    label?: string;
    itemName?: string | null;
    durationDays?: number | null;
  } | null;
}

/**
 * The drawn chest, kept as the gift box's still.
 *
 * It holds the stage while three.js downloads, and it stays if WebGL is refused or the chunk never
 * arrives, so the room always has a box in it rather than an empty hole. Same drawing the room used
 * as its fallback before the gift box replaced the model.
 */
const ChestStill: React.FC<{ className?: string }> = ({ className = '' }) => (
  <svg
    data-testid="gift-box-still"
    viewBox="0 0 160 140"
    aria-hidden
    className={`drop-shadow-[0_15px_25px_rgba(0,116,114,0.4)] ${className}`}
  >
    <defs>
      <linearGradient id="chestBodyGrad" x1="20" y1="50" x2="140" y2="130" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stopColor="#007472" />
        <stop offset="60%" stopColor="#032525" />
        <stop offset="100%" stopColor="#011313" />
      </linearGradient>
      <linearGradient id="chestGoldRim" x1="10" y1="20" x2="150" y2="130" gradientUnits="userSpaceOnUse">
        <stop offset="0%" stopColor="#FDE68A" />
        <stop offset="50%" stopColor="#F59E0B" />
        <stop offset="100%" stopColor="#92400E" />
      </linearGradient>
    </defs>

    {/* Chest lower base */}
    <rect x="25" y="65" width="110" height="60" rx="8" fill="url(#chestBodyGrad)" stroke="url(#chestGoldRim)" strokeWidth="3" />
    {/* Vertical gold straps */}
    <rect x="45" y="65" width="12" height="60" fill="url(#chestGoldRim)" />
    <rect x="103" y="65" width="12" height="60" fill="url(#chestGoldRim)" />

    {/* Domed lid */}
    <path d="M20 65 C20 40, 50 30, 80 30 C110 30, 140 40, 140 65 Z" fill="url(#chestGoldRim)" stroke="#FDE68A" strokeWidth="2.5" />
    <rect x="45" y="32" width="12" height="33" fill="#FDE68A" opacity="0.6" />
    <rect x="103" y="32" width="12" height="33" fill="#FDE68A" opacity="0.6" />
    {/* Center lock flap */}
    <rect x="72" y="55" width="16" height="18" rx="4" fill="#031717" stroke="#FDE68A" strokeWidth="2" />
    <circle cx="80" cy="62" r="3" fill="#2AC3BB" />

    {/* Bottom shadow */}
    <ellipse cx="80" cy="132" rx="60" ry="6" fill="#000000" opacity="0.4" />
  </svg>
);

const RARITY_STYLE: Record<string, { ring: string; chip: string; name: string }> = {
  ordinary: { ring: 'border-[#2AC3BB]', chip: 'bg-[#2AC3BB]/20 text-[#2AC3BB]', name: 'عادي' },
  gold: { ring: 'border-amber-400', chip: 'bg-amber-400/20 text-amber-300', name: 'ذهبي' },
  diamond: { ring: 'border-[#FCF6EE]', chip: 'bg-[#FCF6EE]/15 text-[#FCF6EE]', name: 'ماسي' },
};

export const MysteryChestRoom: React.FC<MysteryChestRoomProps> = ({
  isDailyClaimed: initialClaimed,
  onBackToLobby,
  onRewardClaimed,
  streakDays = 1,
  claimedReward = null,
}) => {
  const [isOpen, setIsOpen] = useState(initialClaimed);
  const [isOpening, setIsOpening] = useState(false);
  const [claimError, setClaimError] = useState<string | null>(null);
  // Only what claim_daily_gift returned. The chest used to print a reward it
  // worked out itself, which is not what the balance received.
  const [wonReward, setWonReward] = useState<{
    points: number;
    coins: number;
    rarity: RewardRarity | null;
    label: string;
    itemName?: string | null;
    durationDays?: number | null;
  } | null>(
    initialClaimed && claimedReward
      ? {
          points: claimedReward.points,
          coins: claimedReward.coins,
          rarity: claimedReward.rarity ?? null,
          label: claimedReward.label || 'مكافأة الحضور اليومي المستمر',
          itemName: claimedReward.itemName ?? null,
          durationDays: claimedReward.durationDays ?? null,
        }
      : null
  );
  // The day can be spent without this box ever opening: another device opened it, or the
  // server refuses. The countdown has to show for that too, so it is its own state.
  const [isSpentToday, setIsSpentToday] = useState(initialClaimed);
  // A locked box still answers a tap: it turns three times and settles back. That is the
  // refusal, and it costs no server call, because we already know the answer.
  const [isRefusing, setIsRefusing] = useState(false);
  const [refusalNotice, setRefusalNotice] = useState<string | null>(null);
  const [timeRemaining, setTimeRemaining] = useState<string>('');

  const chestRef = useRef<HTMLDivElement>(null);
  const lightRayRef = useRef<HTMLDivElement>(null);

  // Real-time Countdown until midnight (next daily chest unlock)
  useEffect(() => {
    const updateCountdown = () => {
      const now = new Date();
      const tomorrow = new Date();
      tomorrow.setHours(24, 0, 0, 0);
      const diff = tomorrow.getTime() - now.getTime();

      const hours = Math.floor(diff / (1000 * 60 * 60));
      const minutes = Math.floor((diff % (1000 * 60 * 60)) / (1000 * 60));
      const seconds = Math.floor((diff % (1000 * 60)) / 1000);

      setTimeRemaining(
        `${hours.toString().padStart(2, '0')}:${minutes
          .toString()
          .padStart(2, '0')}:${seconds.toString().padStart(2, '0')}`
      );
    };

    updateCountdown();
    const timer = setInterval(updateCountdown, 1000);
    return () => clearInterval(timer);
  }, []);

  // Fired once, when the box has finished opening and today's reward is on screen.
  const burstConfetti = () => {
    confetti({
      particleCount: 80,
      spread: 90,
      origin: { y: 0.55 },
      colors: ['#2AC3BB', '#007472', '#EE8361', '#F59E0B', '#FCF6EE'],
    });
  };

  /** Three turns and back to where it started. The locked box's refusal. */
  const playLockedSpin = () => {
    const node = chestRef.current;
    const settle = () => {
      if (node && typeof gsap.set === 'function') gsap.set(node, { rotate: 0 });
      setIsRefusing(false);
      setRefusalNotice('استلمت هدية اليوم. الصندوق يفتح تاني بعد ما العداد يخلص.');
    };

    if (isRefusing) return;
    setIsRefusing(true);
    setRefusalNotice(null);

    if (!node) {
      settle();
      return;
    }

    gsap.to(node, {
      rotate: 1080,
      duration: 1.05,
      ease: 'power2.inOut',
      onComplete: settle,
    });
  };

  const handleOpenChest = async () => {
    if (isOpen || isOpening) return;
    setIsOpening(true);
    setClaimError(null);

    // The claim is the chest. It is asked for first, and the chest only opens on
    // what it answers: the day's points and coins as the database paid them.
    const claim = claimDailyRewardBox().catch((err) => {
      console.warn('Daily gift claim failed:', err);
      return null;
    });

    // 1. Chest shake anticipation
    if (chestRef.current) {
      gsap.to(chestRef.current, {
        x: '+=6',
        yoyo: true,
        repeat: 7,
        duration: 0.08,
        onComplete: async () => {
          const result = await claim;
          if (!result) {
            setIsOpening(false);
            setClaimError('تعذّر الوصول إلى الخادم الآن، ولم يُسجّل شيء. حاول مرة أخرى.');
            return;
          }

          if (!result.claimed) {
            // Today is spent. The box refuses the way it was asked to refuse.
            setIsOpening(false);
            setIsSpentToday(true);
            playLockedSpin();
            return;
          }

          // 2. Open chest & trigger light rays
          setIsOpen(true);
          setIsSpentToday(true);
          setRefusalNotice(null);
          setWonReward({
            points: result.prize?.points || 0,
            coins: result.prize?.coins || 0,
            rarity: result.rarity || null,
            label: result.prize?.label || 'مكافأة اليوم',
            itemName: result.prize?.itemName ?? null,
            durationDays: result.prize?.durationDays ?? null,
          });
          onRewardClaimed();

          // 3. The box opens on the answer, and the burst fires from its own reveal callback, so
          //    the confetti lands with the gift rather than a second and a half before it.
          setIsOpening(false);
        },
      });
    }
  };

  return (
    <div className="qs-dark-surface relative mx-auto w-full max-w-4xl px-4 py-8 flex flex-col items-center justify-center min-h-[600px] text-center select-none">
      {/* Top Navigation Bar */}
      <div className="w-full flex items-center justify-between mb-8">
        <button
          onClick={onBackToLobby}
          className="inline-flex items-center gap-2 rounded-2xl border border-[#2AC3BB]/30 bg-[#072424]/80 px-4 py-2.5 text-xs font-black text-[#FCF6EE] hover:bg-[#007472] transition shadow-md cursor-pointer"
        >
          <ArrowLeft className="h-4 w-4" />
          <span>العودة لردهة الألعاب</span>
        </button>

        <div className="inline-flex items-center gap-2 rounded-2xl border border-amber-500/30 bg-amber-500/10 px-3.5 py-1.5 text-xs font-black text-amber-300">
          <Clock className="h-4 w-4 text-amber-400" />
          <span>سلسلة الحضور: {streakDays} أيام</span>
        </div>
      </div>

      {/* Header Title */}
      <div className="space-y-2 mb-6">
        <div className="inline-flex items-center gap-2 rounded-full bg-[#007472]/30 px-3 py-1 text-xs font-black text-[#2AC3BB]">
          <Gift className="h-4 w-4" />
          <span>صندوق الغموض والمفاجآت اليومي</span>
        </div>
        <h2 className="text-2xl sm:text-4xl font-black text-[#FCF6EE]">
          {isOpen ? 'تم فتح الصندوق بنجاح!' : 'افتح صندوق اليوم واكتشف جائزتك!'}
        </h2>
        <p className="text-xs sm:text-sm font-semibold text-slate-300 max-w-md mx-auto">
          {isOpen
            ? 'مبروك! الجائزة اتضافت لرصيدك. الصندوق الجديد يفتح بكرة.'
            : 'صندوق كل يوم بجائزة عشوائية: عادي، ذهبي، أو ماسي.'}
        </p>
      </div>

      {/* Interactive Gift Box Stage.
          The box is a share of the room, not a fixed size: 45% of the room's content width, with a
          floor for phones (where 45% of 358px would be smaller than the box used to be) and a
          ceiling so it stops growing on a very wide screen. It was a flat 224px before, which is
          26% of this room at desktop width. */}
      <div className="relative my-6 flex flex-col items-center justify-center w-full">
        {/* Glow halo in background */}
        <div
          ref={lightRayRef}
          className={`absolute inset-0 m-auto h-[82%] w-[82%] rounded-full blur-2xl transition-all duration-700 ${
            isOpen ? 'bg-[#2AC3BB]/40 scale-150' : 'bg-[#007472]/30 scale-100'
          }`}
        />

        {/* The box itself. What the claim paid springs out of it, printed exactly as the database
            returned it, and the drawn chest holds the stage until the scene can run. */}
        <div
          ref={chestRef}
          onClick={isOpen || isSpentToday ? playLockedSpin : handleOpenChest}
          className={`relative z-20 aspect-square w-[clamp(15rem,45%,28rem)] transition-transform duration-300 ${
            !isOpen ? 'cursor-pointer hover:scale-105 active:scale-95' : ''
          }`}
        >
          <QuizGiftBox
            open={isOpen}
            startOpen={initialClaimed && Boolean(wonReward)}
            label="افتح صندوق الهدية اليومي"
            still={<ChestStill className="h-full w-full" />}
            onReveal={burstConfetti}
          >
            {wonReward && (
              <div
                data-testid="box-prize"
                className={`flex flex-col items-center gap-2 rounded-3xl border-2 bg-[#031717]/95 p-4 shadow-2xl backdrop-blur-xl ${
                  (RARITY_STYLE[wonReward.rarity || 'ordinary'] || RARITY_STYLE.ordinary).ring
                }`}
              >
                <span
                  data-testid="box-rarity"
                  className={`rounded-full px-2.5 py-0.5 text-[10px] font-black ${
                    (RARITY_STYLE[wonReward.rarity || 'ordinary'] || RARITY_STYLE.ordinary).chip
                  }`}
                >
                  {(RARITY_STYLE[wonReward.rarity || 'ordinary'] || RARITY_STYLE.ordinary).name}
                </span>
                <span data-testid="box-prize-label" className="text-sm font-black text-[#FCF6EE]">
                  {wonReward.label}
                </span>
                <div className="flex items-center gap-2">
                  {wonReward.points > 0 && (
                    <div className="flex items-center gap-1.5 rounded-xl bg-[#2AC3BB]/20 px-3 py-1 text-xs font-black text-[#2AC3BB]">
                      <QuizSpacePointsToken className="h-4 w-4" />
                      <span>+{wonReward.points.toLocaleString('en-US')} نقطة</span>
                    </div>
                  )}
                  {wonReward.coins > 0 && (
                    <div className="flex items-center gap-1.5 rounded-xl bg-amber-500/20 px-3 py-1 text-xs font-black text-amber-300">
                      <QuizSpaceCoinsToken className="h-4 w-4" />
                      <span>+{wonReward.coins.toLocaleString('en-US')} عملة</span>
                    </div>
                  )}
                </div>
              </div>
            )}
          </QuizGiftBox>
        </div>
      </div>

      {/* Actions and Countdown Area */}
      <div className="mt-4 flex flex-col items-center gap-3">
        {claimError && (
          <div className="rounded-2xl border border-[#EE8361]/50 bg-[#EE8361]/15 px-4 py-2.5 text-center text-xs font-bold text-[#FBDFC7]">
            {claimError}
          </div>
        )}
        {refusalNotice && (
          <div
            data-testid="box-refusal"
            className="rounded-2xl border border-[#EE8361]/50 bg-[#EE8361]/15 px-4 py-2.5 text-center text-xs font-bold text-[#FBDFC7]"
          >
            {refusalNotice}
          </div>
        )}
        {!isOpen && !isSpentToday ? (
          <button
            onClick={handleOpenChest}
            disabled={isOpening}
            className="inline-flex items-center gap-2.5 rounded-2xl bg-gradient-to-r from-[#2AC3BB] to-[#EE8361] px-8 py-3.5 text-base font-black text-[#031717] shadow-xl shadow-[#2AC3BB]/30 transition hover:scale-105 active:scale-95 disabled:opacity-50 cursor-pointer"
          >
            <Gift className="h-5 w-5" />
            <span>{isOpening ? 'جاري الفتح...' : 'افتح الصندوق الآن!'}</span>
          </button>
        ) : (
          <button
            type="button"
            onClick={playLockedSpin}
            data-testid="box-countdown"
            className="flex flex-col items-center gap-2 rounded-2xl border border-white/10 bg-[#072424]/80 px-6 py-4 backdrop-blur-md transition hover:border-[#EE8361]/50 active:scale-95 cursor-pointer"
          >
            <div className="flex items-center gap-2 text-xs font-bold text-[#2AC3BB]">
              <CheckCircle2 className="h-4 w-4" />
              <span>{isOpen ? 'تم فتح الصندوق واستلام جائزة اليوم' : 'صندوق اليوم مستلم بالفعل'}</span>
            </div>
            <div className="flex items-center gap-2 text-xs text-slate-300">
              <Clock className="h-4 w-4 text-[#EE8361]" />
              <span>الصندوق الجديد يفتح خلال:</span>
              <span className="font-mono text-sm font-black text-[#FCF6EE] tracking-wider">
                {timeRemaining}
              </span>
            </div>
          </button>
        )}
      </div>
    </div>
  );
};
