import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  BookOpen,
  CheckCircle2,
  Clock,
  Crown,
  Flame,
  RotateCcw,
  Gem,
  Star,
  Trophy,
  X,
  Zap,
} from 'lucide-react';
import { cosmicMatchPairScore, generateMemoryCards, MemoryCard } from '../../lib/miniGamesEngine';
import { claimGamePlay, playRefusalNote, startGameSession } from '../../lib/miniGamesServer';
import { speedStars, speedSummary, speedTier as speedTierFor, type SpeedTier } from '../../lib/speedScore';
import { playNotificationSound } from '../../lib/sound';
import { CosmicMatchLogo } from './GameLogos';
import { GameStartScreen, Odometer, Stamp, paperConfetti } from './shared';
import './games.css';

export interface CosmicMatchGameProps {
  onClose?: () => void;
  onComplete?: (rewards: { coins: number; xp: number }) => void;
  userId?: string;
  initialSeed?: number;
  className?: string;
}

export const CosmicMatchGame: React.FC<CosmicMatchGameProps> = ({
  onClose,
  onComplete,
  userId = 'guest-player',
  initialSeed,
  className = '',
}) => {
  // Game session cards
  const [cards, setCards] = useState<MemoryCard[]>(() => generateMemoryCards(initialSeed));
  const [flippedIndices, setFlippedIndices] = useState<number[]>([]);
  const [matchedPairIds, setMatchedPairIds] = useState<Set<string>>(new Set());
  const [isLocked, setIsLocked] = useState(false);

  // Score & Performance
  const [movesCount, setMovesCount] = useState(0);
  const [combo, setCombo] = useState(1);
  const [maxCombo, setMaxCombo] = useState(1);
  const [score, setScore] = useState(0);

  // 45-second Timer countdown
  const [timeLeft, setTimeLeft] = useState(45);
  const [isGameOver, setIsGameOver] = useState(false);
  const [isVictory, setIsVictory] = useState(false);
  // The start screen covers the board until «ابدأ اللعب»; the 45 seconds
  // belong to the run, so the timer waits for that press.
  const [started, setStarted] = useState(false);
  const timerRef = useRef<any>(null);
  const flipBackRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => {
    if (flipBackRef.current) clearTimeout(flipBackRef.current);
  }, []);

  // Wins this visit, counted only to key the star award below. A level game
  // under the unlimited policy: no allowance read, no attempts tile, no lockout.
  const winsRef = useRef(0);

  // Rewards state: what the database paid for the run, nothing computed here.
  const [earnedRewards, setEarnedRewards] = useState<{ coins: number; xp: number } | null>(null);
  const [rewardNote, setRewardNote] = useState<string | null>(null);
  const [speedTier, setSpeedTier] = useState<SpeedTier>('slow');

  // Sound effect helper
  const playSound = useCallback((type: 'success' | 'chime' | 'tap') => {
    try {
      playNotificationSound(type);
    } catch {}
  }, []);

  // Timer countdown hook
  useEffect(() => {
    if (!started || isVictory || isGameOver) {
      if (timerRef.current) clearInterval(timerRef.current);
      return;
    }

    timerRef.current = setInterval(() => {
      setTimeLeft((prev) => {
        if (prev <= 1) {
          clearInterval(timerRef.current);
          setIsGameOver(true);
          return 0;
        }
        return prev - 1;
      });
    }, 1000);

    return () => {
      if (timerRef.current) clearInterval(timerRef.current);
    };
  }, [started, isVictory, isGameOver]);

  // Restart game
  const handleRestart = useCallback(() => {
    if (flipBackRef.current) clearTimeout(flipBackRef.current);
    setCards(generateMemoryCards());
    setFlippedIndices([]);
    setMatchedPairIds(new Set());
    setIsLocked(false);
    setMovesCount(0);
    setCombo(1);
    setMaxCombo(1);
    setScore(0);
    setTimeLeft(45);
    setIsGameOver(false);
    setIsVictory(false);
    setStarted(true);
    void startGameSession('cosmic_match');
    setEarnedRewards(null);
    setRewardNote(null);
  }, [userId]);

  // Handle card click
  const handleCardClick = (index: number) => {
    if (!started || isLocked || isGameOver || isVictory) return;
    if (flippedIndices.includes(index)) return;
    if (matchedPairIds.has(cards[index].pairId)) return;

    playSound('tap');

    const nextFlipped = [...flippedIndices, index];
    setFlippedIndices(nextFlipped);

    // If 2 cards are flipped, evaluate match
    if (nextFlipped.length === 2) {
      setIsLocked(true);
      setMovesCount((prev) => prev + 1);

      const [firstIdx, secondIdx] = nextFlipped;
      const firstCard = cards[firstIdx];
      const secondCard = cards[secondIdx];

      if (firstCard.pairId === secondCard.pairId) {
        // MATCH!
        playSound('chime');
        const nextMatched = new Set(matchedPairIds);
        nextMatched.add(firstCard.pairId);
        setMatchedPairIds(nextMatched);

        const currentCombo = combo;
        const newScore = score + cosmicMatchPairScore(currentCombo, timeLeft);
        setScore(newScore);

        const nextCombo = combo + 1;
        setCombo(nextCombo);
        if (nextCombo > maxCombo) {
          setMaxCombo(nextCombo);
        }

        setFlippedIndices([]);
        setIsLocked(false);

        // Check Victory (All 6 pairs matched)
        if (nextMatched.size === 6) {
          handleVictory(newScore);
        }
      } else {
        // NO MATCH -> reset combo & flip back after delay
        setCombo(1);
        if (flipBackRef.current) clearTimeout(flipBackRef.current);
        flipBackRef.current = setTimeout(() => {
          setFlippedIndices([]);
          setIsLocked(false);
        }, 800);
      }
    }
  };

  // Handle Victory Celebration
  const handleVictory = (finalScore: number) => {
    setIsVictory(true);
    playSound('success');

    paperConfetti(90);

    // The speed only decides the score; the database turns the score into coins
    // and XP and pays them, so the numbers below are the ones it returned.
    const tier = speedTierFor(45 - timeLeft, 45);
    setSpeedTier(tier);
    setEarnedRewards(null);
    setRewardNote(null);

    winsRef.current += 1;
    const sessionWin = winsRef.current;
    void claimGamePlay('cosmic_match', finalScore).then((outcome) => {
      if (outcome.ok) {
        setEarnedRewards({ coins: outcome.coinsAwarded, xp: outcome.xpAwarded });
        setRewardNote(null);
      } else {
        setEarnedRewards({ coins: 0, xp: 0 });
        setRewardNote(playRefusalNote(outcome.reason));
      }

      // Stars for the shared bank, awarded on every win. The award is keyed
      // per (game, day, level), so the level slot carries the play count:
      // the unlimited allowance reports it as playsToday (remaining/max sit
      // at -1), older servers only implied it as max minus remaining, and
      // this visit's win count floors it either way.
      const countedPlays = outcome.allowance
        ? outcome.allowance.playsToday
          ?? outcome.allowance.maxDailyPlays - outcome.allowance.remainingPlays
        : 0;
      const playsToday = Math.max(1, countedPlays, sessionWin);
      void import('../../lib/db')
        .then((m) => m.awardGameStars('cosmic_match', playsToday, speedStars(tier)))
        .catch(() => {});
    });

    if (onComplete) {
      onComplete({ coins: 0, xp: 0 });
    }
  };

  // Render card educational icon
  const renderCardIcon = (iconName: string) => {
    switch (iconName) {
      case 'Star':
        return <Star className="w-9 h-9" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />;
      case 'Trophy':
        return <Trophy className="w-9 h-9" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />;
      case 'Gem':
        return <Gem className="w-9 h-9" style={{ color: 'var(--qs-success)' }} />;
      case 'BookOpen':
        return <BookOpen className="w-9 h-9" style={{ color: 'var(--qs-ink)' }} />;
      case 'Crown':
        return <Crown className="w-9 h-9" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />;
      case 'Flame':
        return <Flame className="w-9 h-9" style={{ color: 'var(--qs-brick)' }} fill="currentColor" />;
      default:
        return <Gem className="w-9 h-9" style={{ color: 'var(--qs-success)' }} />;
    }
  };

  return (
    <div
      dir="rtl"
      className={`qs-games qs-paper w-full max-w-2xl mx-auto rounded-3xl p-5 md:p-7 relative overflow-hidden select-none ${className}`}
      style={{ border: '1px solid var(--qs-line-strong)', boxShadow: '4px 4px 0 var(--qs-shadow-hard)' }}
    >
      {/* Header bar */}
      <div className="relative flex items-center justify-between mb-5 pb-4" style={{ borderBottom: '1px solid var(--qs-line)' }}>
        <div className="flex items-center gap-3">
          <CosmicMatchLogo size={46} />
          <div>
            <h2 className="text-xl md:text-2xl font-black leading-tight">
              الذاكرة الفضائية
            </h2>
            <p className="text-xs font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              طابق أزواج الميداليات الستة قبل نفاد 45 ثانية
            </p>
          </div>
        </div>
        {onClose && (
          <button
            type="button"
            onClick={onClose}
            className="qs-btn-ghost"
            aria-label="إغلاق"
            title="إغلاق"
          >
            <X className="w-5 h-5" />
          </button>
        )}
      </div>

      {/* Stats and status bar */}
      {/* Two rows of two on a phone: four tiles across at 390px crushed each label into a
          letter-per-line column, so the count only goes to four across once there is room. */}
      <div className="relative grid grid-cols-2 gap-2 sm:grid-cols-4 md:gap-3 mb-5">
        {/* Timer */}
        <div
          className="qs-stat flex items-center gap-2 p-2.5"
          style={timeLeft <= 10 && started ? { borderColor: 'var(--qs-brick)', color: 'var(--qs-brick)' } : undefined}
        >
          <Clock className="w-4 h-4 shrink-0" style={{ color: 'var(--qs-brass)' }} />
          <div className="min-w-0">
            <div className="qs-stat-label whitespace-nowrap text-xs font-bold">الوقت المتبقي</div>
            {/* JetBrains Mono carries no Arabic, so a unit inside it falls back to the system
                monospace and breaks the joins; the digits keep the mono face, the unit does not. */}
            <div className="whitespace-nowrap text-sm md:text-base font-bold">
              <span className="font-mono tabular-nums">{timeLeft}</span> ثانية
            </div>
          </div>
        </div>

        {/* Matches */}
        <div className="qs-stat flex items-center gap-2 p-2.5">
          <CheckCircle2 className="w-4 h-4 shrink-0" style={{ color: 'var(--qs-success)' }} />
          <div className="min-w-0">
            <div className="qs-stat-label whitespace-nowrap text-xs font-bold">الأزواج المكتملة</div>
            <div className="whitespace-nowrap text-sm md:text-base font-bold font-mono">
              <span dir="ltr">{matchedPairIds.size} / 6</span>
            </div>
          </div>
        </div>

        {/* Combo */}
        <div className="qs-stat flex items-center gap-2 p-2.5">
          <Zap className="w-4 h-4 shrink-0" style={{ color: 'var(--qs-brick)' }} />
          <div className="min-w-0">
            <div className="qs-stat-label whitespace-nowrap text-xs font-bold">مضاعف الكومبو</div>
            <div className="whitespace-nowrap text-sm md:text-base font-bold font-mono" style={{ color: 'var(--qs-brick)' }}>
              x{combo}{combo > 1 && <Flame className="ms-1 inline h-3.5 w-3.5" style={{ color: 'var(--qs-brick)' }} aria-hidden="true" />}
            </div>
          </div>
        </div>

        {/* Score */}
        <div className="qs-stat flex items-center gap-2 p-2.5">
          <Star className="w-4 h-4 shrink-0" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />
          <div className="min-w-0">
            <div className="qs-stat-label whitespace-nowrap text-xs font-bold">النقاط</div>
            <div className="whitespace-nowrap text-sm md:text-base font-bold">
              <Odometer value={score} />
            </div>
          </div>
        </div>
      </div>

      {/* 4x3 Card Flip Grid */}
      <div
        className="relative grid grid-cols-4 gap-2.5 md:gap-3.5 mb-5 rounded-2xl p-2.5"
        data-testid="cm-board"
        style={{ perspective: '1200px', background: 'var(--qs-paper-deep)', border: '1px solid var(--qs-line)' }}
      >
        {cards.map((card, index) => {
          const isFlipped = flippedIndices.includes(index) || matchedPairIds.has(card.pairId);
          const isMatched = matchedPairIds.has(card.pairId);

          return (
            <div
              key={card.id}
              onClick={() => handleCardClick(index)}
              className="h-24 sm:h-28 md:h-32 relative cursor-pointer select-none transition-transform duration-200 active:scale-95"
            >
              <div
                className="w-full h-full relative transition-transform duration-500"
                style={{
                  transformStyle: 'preserve-3d',
                  transform: isFlipped ? 'rotateY(180deg)' : 'rotateY(0deg)',
                }}
              >
                {/* Card back: a brass-rimmed stamped medallion */}
                <div
                  className="qs-medallion absolute inset-0 flex h-full w-full flex-col items-center justify-center p-2"
                  style={{ backfaceVisibility: 'hidden' }}
                >
                  <CosmicMatchLogo size={44} />
                  <span className="mt-1 text-xs font-bold">كويز سبيس</span>
                </div>

                {/* Card front: paper face, success rim once matched */}
                <div
                  className={`qs-medallion-front absolute inset-0 flex h-full w-full flex-col items-center justify-center p-2 ${isMatched ? 'qs-medallion-matched qs-pop' : ''}`}
                  style={{ backfaceVisibility: 'hidden', transform: 'rotateY(180deg)' }}
                >
                  <div>{renderCardIcon(card.icon)}</div>
                  <span className="mt-1.5 text-center text-xs font-bold leading-tight">
                    {card.label}
                  </span>
                  {isMatched && (
                    <div
                      className="absolute top-1 end-1 flex h-4 w-4 items-center justify-center rounded-full"
                      style={{ background: 'var(--qs-success)', color: 'var(--qs-paper-raised)' }}
                    >
                      <CheckCircle2 className="h-3 w-3" />
                    </div>
                  )}
                </div>
              </div>
            </div>
          );
        })}
      </div>

      {/* Footer controls */}
      <div className="flex items-center justify-between pt-2 text-xs font-bold" style={{ borderTop: '1px solid var(--qs-line)', color: 'var(--qs-ink-soft)' }}>
        <span>عدد الحركات: <strong className="font-mono tabular-nums">{movesCount}</strong></span>
        <span>أعلى كومبو: <strong className="font-mono tabular-nums" style={{ color: 'var(--qs-brick)' }}>x{maxCombo}</strong></span>
        <button
          type="button"
          onClick={handleRestart}
          className="qs-btn-ghost"
        >
          <RotateCcw className="w-3.5 h-3.5" />
          <span>إعادة تشغيل</span>
        </button>
      </div>

      {/* Start screen: the board waits underneath, the clock waits for the press */}
      {!started && (
        <GameStartScreen
          logo={<CosmicMatchLogo size={84} />}
          title="الذاكرة الفضائية"
          howTo="اقلب الميداليات وطابق الأزواج الستة قبل ما 45 ثانية تخلص. الكومبو بيضاعف نقاطك، والعب براحتك في أي وقت."
          onStart={() => { setStarted(true); void startGameSession('cosmic_match'); }}
          testId="cm-start"
        />
      )}

      {/* Victory: stamp, odometer summary, one primary action */}
      {isVictory && (
        <div className="qs-end-overlay">
          <div className="qs-end-panel w-full max-w-sm p-6 text-center">
            <Stamp text="نصر باهر" brass />
            <h3 className="mt-4 text-2xl font-black">طابقت كل الميداليات</h3>
            <p className="mt-1 text-sm font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              خلصت في {45 - timeLeft} ثانية · نتيجتك <Odometer value={score} />
            </p>
            <div className="mt-3 flex flex-wrap items-center justify-center gap-2 text-[11px] font-black">
              <span className="qs-pill" data-testid="cm-speed">
                {speedSummary(speedTier)}
              </span>
            </div>
            <div className="mt-4 grid grid-cols-2 gap-2">
              <div className="qs-stat px-3 py-2">
                <div className="qs-stat-label text-[11px] font-bold">العملات المكتسبة</div>
                <div className="text-xl font-black">
                  {earnedRewards ? <>+<Odometer value={earnedRewards.coins} /> عملة</> : '…'}
                </div>
              </div>
              <div className="qs-stat px-3 py-2">
                <div className="qs-stat-label text-[11px] font-bold">نقاط الخبرة</div>
                <div className="text-xl font-black">
                  {earnedRewards ? <>+<Odometer value={earnedRewards.xp} /> XP</> : '…'}
                </div>
              </div>
            </div>
            {rewardNote && (
              <p className="mt-3 text-[12px] font-bold" style={{ color: 'var(--qs-ink-soft)' }}>{rewardNote}</p>
            )}
            <div className="mt-5 flex gap-2">
              <button type="button" onClick={handleRestart} className="qs-btn-primary flex-1">
                العب مرة أخرى
              </button>
              {onClose && (
                <button type="button" onClick={onClose} className="qs-btn-ghost">
                  إنهاء
                </button>
              )}
            </div>
          </div>
        </div>
      )}

      {/* Time up */}
      {isGameOver && !isVictory && (
        <div className="qs-end-overlay">
          <div className="qs-end-panel w-full max-w-sm p-6 text-center">
            <Stamp text="انتهى الوقت" />
            <h3 className="mt-4 text-2xl font-black">الوقت خلص</h3>
            <p className="mt-1 text-sm font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              طابقت {matchedPairIds.size} من 6 أزواج. جرب تاني بسرعة أكبر.
            </p>
            <div className="mt-5 flex gap-2">
              <button type="button" onClick={handleRestart} className="qs-btn-primary flex-1">
                إعادة المحاولة
              </button>
              {onClose && (
                <button type="button" onClick={onClose} className="qs-btn-ghost">
                  إغلاق
                </button>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
