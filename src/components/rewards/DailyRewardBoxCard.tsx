import React, { useCallback, useEffect, useRef, useState } from 'react';
import confetti from 'canvas-confetti';
import gsap from 'gsap';
import { Clock, Gift, Sparkles } from 'lucide-react';
import {
  claimDailyRewardBox,
  getDailyRewardBoxOdds,
  getDailyRewardBoxStatus,
  syncRewardEntitlements,
  type DailyRewardBoxOdds,
  type RewardRarity,
} from '../../lib/db';
import { QuizGiftBox } from './QuizGiftBox';
import { QuizSpaceCoinsToken, QuizSpacePointsToken } from '../brand/QuizSpaceTokens';

interface DailyRewardBoxCardProps {
  userId?: string | null;
  lang?: 'ar' | 'en';
  /** Fired after a successful open so the page can refresh the balance it shows. */
  onBalanceChange?: () => void;
}

interface WonPrize {
  rarity: RewardRarity;
  label: string;
  points: number;
  coins: number;
  durationDays?: number | null;
}

const RARITY: Record<RewardRarity, { name: string; chip: string; ring: string; glow: string }> = {
  ordinary: {
    name: 'عادي',
    chip: 'bg-[#2AC3BB]/15 text-[#007472] dark:text-[#2AC3BB] border-[#2AC3BB]/40',
    ring: 'border-[#2AC3BB]/50',
    glow: 'bg-[#2AC3BB]/25',
  },
  gold: {
    name: 'ذهبي',
    chip: 'bg-amber-500/15 text-amber-700 dark:text-amber-300 border-amber-500/40',
    ring: 'border-amber-400/60',
    glow: 'bg-amber-400/30',
  },
  diamond: {
    name: 'ماسي',
    chip: 'bg-[#EE8361]/15 text-[#B4553A] dark:text-[#EE8361] border-[#EE8361]/45',
    ring: 'border-[#EE8361]/60',
    glow: 'bg-[#EE8361]/35',
  },
};

const reducedMotion = () => {
  if (typeof window === 'undefined' || !window.matchMedia) return false;
  return window.matchMedia('(prefers-reduced-motion: reduce)').matches;
};

/**
 * One reveal per rarity, escalating. Ordinary is a quiet glow that fades, gold is
 * a burst from the box, diamond is a burst from both sides plus a flash, so the
 * rarest thing in the game is the one that stops someone scrolling. Reduced motion
 * gets the prize and none of the movement.
 */
const playReveal = (rarity: RewardRarity, origin: { x: number; y: number }) => {
  if (reducedMotion()) return;

  if (rarity === 'ordinary') {
    confetti({
      particleCount: 12,
      spread: 45,
      startVelocity: 18,
      gravity: 0.5,
      scalar: 0.7,
      ticks: 90,
      origin,
      colors: ['#2AC3BB', '#007472', '#FBDFC7'],
      disableForReducedMotion: true,
    });
    return;
  }

  if (rarity === 'gold') {
    confetti({
      particleCount: 90,
      spread: 75,
      startVelocity: 42,
      origin,
      colors: ['#F59E0B', '#FBDFC7', '#2AC3BB', '#FCF6EE'],
      disableForReducedMotion: true,
    });
    return;
  }

  // Diamond: both barrels, then a slower shower that lingers.
  confetti({
    particleCount: 120,
    angle: 60,
    spread: 70,
    origin: { x: 0, y: origin.y },
    colors: ['#FCF6EE', '#EE8361', '#FBDFC7', '#2AC3BB'],
    disableForReducedMotion: true,
  });
  confetti({
    particleCount: 120,
    angle: 120,
    spread: 70,
    origin: { x: 1, y: origin.y },
    colors: ['#FCF6EE', '#EE8361', '#FBDFC7', '#2AC3BB'],
    disableForReducedMotion: true,
  });
  window.setTimeout(() => {
    confetti({
      particleCount: 60,
      spread: 100,
      startVelocity: 25,
      gravity: 0.4,
      ticks: 260,
      origin,
      colors: ['#FCF6EE', '#FBDFC7'],
      disableForReducedMotion: true,
    });
  }, 320);
};

const formatCountdown = (target: number) => {
  const diff = Math.max(0, target - Date.now());
  const hours = Math.floor(diff / 3_600_000);
  const minutes = Math.floor((diff % 3_600_000) / 60_000);
  const seconds = Math.floor((diff % 60_000) / 1000);
  return [hours, minutes, seconds].map((value) => String(value).padStart(2, '0')).join(':');
};

/**
 * The daily box on the home page. It pays one random prize a day across three
 * rarities, shows the odds the database uses, and after the open it holds a
 * countdown instead of the button. Tapping a spent box turns it three times and
 * settles back: that is the refusal, and it never asks the server.
 */
export const DailyRewardBoxCard: React.FC<DailyRewardBoxCardProps> = ({ userId, lang = 'ar', onBalanceChange }) => {
  const isAr = lang === 'ar';
  const [odds, setOdds] = useState<DailyRewardBoxOdds | null>(null);
  const [claimedToday, setClaimedToday] = useState(false);
  const [isOpening, setIsOpening] = useState(false);
  const [isRefusing, setIsRefusing] = useState(false);
  const [won, setWon] = useState<WonPrize | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [nextAt, setNextAt] = useState<number | null>(null);
  const [countdown, setCountdown] = useState('');
  const boxRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!userId) return;
    let cancelled = false;

    // Clear anything that ran out first, so the state read below is the truth after
    // a week or a rental ended, without a reload.
    syncRewardEntitlements();

    getDailyRewardBoxOdds()
      .then((value) => { if (!cancelled) setOdds(value); })
      .catch((error) => console.warn('Box odds unavailable:', error));

    getDailyRewardBoxStatus()
      .then((status) => {
        if (cancelled) return;
        setClaimedToday(status.claimedToday);
        if (status.nextAvailableAt) setNextAt(new Date(status.nextAvailableAt).getTime());
        if (status.claimedToday && status.prize) {
          setWon({
            rarity: status.rarity || 'ordinary',
            label: status.prize.itemName
              ? `${status.prize.itemName}${status.prize.durationDays ? ` (${status.prize.durationDays} ${isAr ? 'يوم' : 'days'})` : ''}`
              : status.prize.points
                ? `${isAr ? 'نقاط' : 'Points'}: ${status.prize.points}`
                : `${isAr ? 'عملات' : 'Coins'}: ${status.prize.coins}`,
            points: status.prize.points || 0,
            coins: status.prize.coins || 0,
            durationDays: status.prize.durationDays ?? null,
          });
        }
      })
      .catch((error) => console.warn('Box status unavailable:', error));

    return () => { cancelled = true; };
  }, [userId, isAr]);

  useEffect(() => {
    if (nextAt === null) return;
    const tick = () => setCountdown(formatCountdown(nextAt));
    tick();
    const timer = window.setInterval(tick, 1000);
    return () => window.clearInterval(timer);
  }, [nextAt]);

  const originOf = useCallback(() => {
    const rect = boxRef.current?.getBoundingClientRect();
    if (!rect || typeof window === 'undefined') return { x: 0.5, y: 0.5 };
    return {
      x: (rect.left + rect.width / 2) / window.innerWidth,
      y: (rect.top + rect.height / 2) / window.innerHeight,
    };
  }, []);

  const refuse = useCallback(() => {
    const node = boxRef.current;
    if (isRefusing || !node) return;
    setIsRefusing(true);
    setNotice(null);
    const settle = () => {
      if (typeof gsap.set === 'function') gsap.set(node, { rotate: 0 });
      setIsRefusing(false);
      setNotice(isAr ? 'استلمت جائزة النهارده. الصندوق يفتح تاني بعد العداد.' : 'Today is spent. The box opens again after the countdown.');
    };
    if (reducedMotion()) { settle(); return; }
    gsap.to(node, { rotate: 1080, duration: 1.05, ease: 'power2.inOut', onComplete: settle });
  }, [isAr, isRefusing]);

  const open = useCallback(async () => {
    if (isOpening) return;
    if (claimedToday) { refuse(); return; }

    setIsOpening(true);
    setNotice(null);
    try {
      const claim = await claimDailyRewardBox();
      if (!claim.claimed) {
        setClaimedToday(true);
        if (claim.nextAvailableAt) setNextAt(new Date(claim.nextAvailableAt).getTime());
        refuse();
        return;
      }
      const rarity = claim.rarity || 'ordinary';
      setClaimedToday(true);
      if (claim.nextAvailableAt) setNextAt(new Date(claim.nextAvailableAt).getTime());
      setWon({
        rarity,
        label: claim.prize?.label || (isAr ? 'جائزة اليوم' : "Today's prize"),
        points: claim.prize?.points || 0,
        coins: claim.prize?.coins || 0,
        durationDays: claim.prize?.durationDays ?? null,
      });
      playReveal(rarity, originOf());
      onBalanceChange?.();
    } catch (error) {
      console.warn('Daily box claim failed:', error);
      setNotice(isAr ? 'تعذّر الوصول للخادم، ومسجلش حاجة. جرّب تاني.' : 'Could not reach the server. Nothing was recorded, try again.');
    } finally {
      setIsOpening(false);
    }
  }, [claimedToday, isAr, isOpening, onBalanceChange, originOf, refuse]);

  if (!userId) return null;

  const rarityStyle = RARITY[won?.rarity || 'ordinary'];

  return (
    <section
      dir={isAr ? 'rtl' : 'ltr'}
      data-testid="daily-reward-box"
      className="relative mx-auto mb-10 w-full max-w-5xl overflow-hidden rounded-3xl border border-[#2AC3BB]/25 bg-[#031717] px-4 py-6 text-center sm:px-6"
    >
      <div className="pointer-events-none absolute inset-0 opacity-70">
        <span className={`absolute -top-24 start-1/4 h-56 w-56 rounded-full blur-3xl ${rarityStyle.glow}`} />
        <span className="absolute -bottom-24 end-1/4 h-48 w-48 rounded-full bg-[#007472]/40 blur-3xl" />
      </div>

      <div className="relative">
        <div className="inline-flex items-center gap-2 rounded-full border border-[#2AC3BB]/30 bg-[#072424]/70 px-3 py-1 text-[11px] font-black text-[#2AC3BB]">
          <Sparkles className="h-3.5 w-3.5" />
          <span>{isAr ? 'صندوق الجوائز اليومي' : 'Daily reward box'}</span>
        </div>

        <h2 className="mt-3 text-xl font-black text-[#FCF6EE] sm:text-2xl">
          {claimedToday
            ? isAr ? 'جاهز بكرة بجائزة جديدة' : 'Back tomorrow for a new prize'
            : isAr ? 'افتح صندوق النهارده' : "Open today's box"}
        </h2>

        <div ref={boxRef} className="relative mx-auto my-4 aspect-square w-40 sm:w-48" onClick={claimedToday ? refuse : open}>
          <QuizGiftBox
            open={Boolean(won)}
            startOpen={false}
            label={isAr ? 'افتح صندوق الجوائز اليومي' : 'Open the daily reward box'}
            still={
              <div className="grid h-full w-full place-items-center rounded-2xl border border-[#2AC3BB]/30 bg-gradient-to-br from-[#007472] to-[#031717]">
                <Gift className="h-10 w-10 text-[#2AC3BB]" />
              </div>
            }
            onReveal={() => playReveal(won?.rarity || 'ordinary', originOf())}
          >
            {won && (
              <div
                data-testid="home-box-prize"
                className={`flex flex-col items-center gap-2 rounded-2xl border-2 bg-[#031717]/95 p-3 shadow-2xl ${rarityStyle.ring}`}
              >
                <span data-testid="home-box-rarity" className={`rounded-full border px-2.5 py-0.5 text-[10px] font-black ${rarityStyle.chip}`}>
                  {RARITY[won.rarity].name}
                </span>
                <span data-testid="home-box-label" className="text-xs font-black text-[#FCF6EE]">
                  {won.label}
                </span>
                <div className="flex items-center gap-2">
                  {won.points > 0 && (
                    <span className="inline-flex items-center gap-1 rounded-lg bg-[#2AC3BB]/20 px-2 py-0.5 text-[11px] font-black text-[#2AC3BB]">
                      <QuizSpacePointsToken className="h-3.5 w-3.5" />+{won.points}
                    </span>
                  )}
                  {won.coins > 0 && (
                    <span className="inline-flex items-center gap-1 rounded-lg bg-amber-500/20 px-2 py-0.5 text-[11px] font-black text-amber-300">
                      <QuizSpaceCoinsToken className="h-3.5 w-3.5" />+{won.coins}
                    </span>
                  )}
                </div>
              </div>
            )}
          </QuizGiftBox>
        </div>

        {notice && (
          <p data-testid="home-box-notice" className="mx-auto mb-2 max-w-sm rounded-xl border border-[#EE8361]/40 bg-[#EE8361]/15 px-3 py-2 text-[11px] font-bold text-[#FBDFC7]">
            {notice}
          </p>
        )}

        {claimedToday ? (
          <button
            type="button"
            onClick={refuse}
            data-testid="home-box-countdown"
            className="mx-auto flex items-center justify-center gap-2 rounded-xl border border-[#2AC3BB]/25 bg-[#072424]/80 px-4 py-2 text-xs font-bold text-slate-300 transition hover:border-[#EE8361]/50 cursor-pointer"
          >
            <Clock className="h-4 w-4 text-[#EE8361]" />
            <span>{isAr ? 'يفتح تاني خلال' : 'Opens again in'}</span>
            <span className="font-mono text-sm font-black tracking-wider text-[#FCF6EE]">{countdown || '00:00:00'}</span>
          </button>
        ) : (
          <button
            type="button"
            onClick={open}
            disabled={isOpening}
            className="mx-auto inline-flex items-center gap-2 rounded-xl bg-gradient-to-r from-[#2AC3BB] to-[#EE8361] px-6 py-2.5 text-sm font-black text-[#031717] shadow-lg shadow-[#2AC3BB]/25 transition hover:brightness-110 active:scale-95 disabled:opacity-60 cursor-pointer"
          >
            <Gift className="h-4 w-4" />
            <span>{isOpening ? (isAr ? 'جاري الفتح...' : 'Opening...') : isAr ? 'افتح الصندوق' : 'Open the box'}</span>
          </button>
        )}

        {odds && odds.rarities.length > 0 && (
          <div data-testid="home-box-odds" className="mt-4 flex flex-wrap items-center justify-center gap-2">
            {odds.rarities.map((row) => (
              <span
                key={row.rarity}
                data-testid={`box-odds-${row.rarity}`}
                className={`rounded-full border px-2.5 py-0.5 text-[10px] font-black ${RARITY[row.rarity]?.chip || RARITY.ordinary.chip}`}
              >
                {RARITY[row.rarity]?.name || row.rarity} {row.percent}%
              </span>
            ))}
          </div>
        )}
      </div>
    </section>
  );
};
