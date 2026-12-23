import gsap from 'gsap';
import React, { useCallback, useEffect, useRef, useState } from 'react';
import {
  Award,
  Gift,
  RotateCw,
  Shield,
  Star,
  Trophy,
  X,
  Zap,
} from 'lucide-react';
import { SPIN_WHEEL_SEGMENTS, SpinPrize } from '../../lib/miniGamesEngine';
import { claimLuckyWheel, luckyWheelStatus } from '../../lib/db';
import { playNotificationSound } from '../../lib/sound';
import { SpinWheelLogo } from './GameLogos';
import { GameStartScreen, Odometer, Stamp, paperConfetti } from './shared';
import './games.css';

export interface DailySpinWheelProps {
  onClose?: () => void;
  onClaimPrize?: (prize: SpinPrize) => void;
  /** The server's real balances after a spin. Nothing is added on the client. */
  onBalance?: (balance: { coins: number; points: number; level: number }) => void;
  userId?: string;
  className?: string;
}

// 8 alternating paper slices: ink green, brass, brick, cream. The label ink
// is chosen per slice so it clears 4.5:1 on its own fill in both themes —
// the slices are printed paper, they do not re-ink with the room.
const SLICE_COLORS = [
  { bg: '#123B2F', text: '#F7F0DF', subtext: '#C9A24B' },
  { bg: '#C9A24B', text: '#123B2F', subtext: '#123B2F' },
  { bg: '#B3402A', text: '#FCF7EA', subtext: '#FCF7EA' },
  { bg: '#F7F0DF', text: '#123B2F', subtext: '#A87F33' },
  { bg: '#123B2F', text: '#F7F0DF', subtext: '#C9A24B' },
  { bg: '#C9A24B', text: '#123B2F', subtext: '#123B2F' },
  { bg: '#B3402A', text: '#FCF7EA', subtext: '#FCF7EA' },
  { bg: '#F7F0DF', text: '#123B2F', subtext: '#A87F33' },
];

function easeOutQuart(x: number): number {
  return 1 - Math.pow(1 - x, 4);
}

export const DailySpinWheel: React.FC<DailySpinWheelProps> = ({
  onClose,
  onClaimPrize,
  onBalance,
  userId = 'guest-player',
  className = '',
}) => {
  const [wheelRotation, setWheelRotation] = useState(0);
  const [isSpinning, setIsSpinning] = useState(false);
  const [wonPrize, setWonPrize] = useState<SpinPrize | null>(null);
  const [showPrizeModal, setShowPrizeModal] = useState(false);

  // One spin a day, and the server is the one that says whether it is spent.
  const [claimedToday, setClaimedToday] = useState(false);
  const [statusLoaded, setStatusLoaded] = useState(false);
  const [spinError, setSpinError] = useState<string | null>(null);
  // The start screen covers the wheel until «ابدأ اللعب»; the dip is the
  // anticipation wind-up before the launch.
  const [started, setStarted] = useState(false);
  const [dipping, setDipping] = useState(false);
  const [balance, setBalance] = useState<{ coins: number; points: number; level: number } | null>(null);
  const onBalanceRef = useRef(onBalance);
  useEffect(() => {
    onBalanceRef.current = onBalance;
  }, [onBalance]);

  // Ask the server whether today's spin is still there, and load the real balances.
  useEffect(() => {
    let alive = true;
    luckyWheelStatus()
      .then((status) => {
        if (!alive) return;
        setStatusLoaded(true);
        if (!status) return;
        setClaimedToday(status.claimedToday);
        const next = { coins: status.coins, points: status.points, level: status.level };
        setBalance(next);
        onBalanceRef.current?.(next);
      })
      .catch(() => {
        if (alive) setStatusLoaded(true);
      });
    return () => {
      alive = false;
    };
  }, []);

  const rootRef = useRef<HTMLDivElement | null>(null);

  // Entrance: the card settles in once, flat and quick.
  useEffect(() => {
    if (!rootRef.current) return;
    const tw = gsap.from(rootRef.current, { y: 10, opacity: 0, duration: 0.4, ease: 'power2.out', clearProps: 'transform,opacity' });
    return () => { tw.kill(); };
  }, []);

  const animFrameRef = useRef<number | null>(null);
  const spinningRef = useRef(false);
  const lastSoundTickRef = useRef<number>(0);

  // Cleanup anim frame
  useEffect(() => {
    return () => {
      if (animFrameRef.current) cancelAnimationFrame(animFrameRef.current);
    };
  }, []);

  // Spin: the server rolls the prize and pays it, then the wheel lands on the
  // index it returned. A refusal is shown as a refusal, never as a prize.
  const handleSpin = useCallback(async () => {
    if (spinningRef.current || isSpinning || claimedToday) return;
    spinningRef.current = true;

    setIsSpinning(true);
    setSpinError(null);
    setDipping(true);
    await new Promise((resolve) => window.setTimeout(resolve, 190));
    setDipping(false);
    setWonPrize(null);
    setShowPrizeModal(false);

    const claim = await claimLuckyWheel();
    if (!claim.ok) {
      spinningRef.current = false;
      setIsSpinning(false);
      if (claim.reason === 'already_claimed') {
        setClaimedToday(true);
        setSpinError('استلمت جائزة اليوم بالفعل. موعدنا غدا بمحاولة جديدة!');
      } else if (claim.reason === 'unauthenticated') {
        setSpinError('سجل الدخول أولا لتلعب عجلة الحظ اليومية.');
      } else {
        setSpinError('تعذر الوصول إلى الخادم الآن، ولم يُسجل شيء. حاول مرة أخرى.');
      }
      return;
    }

    const segmentAngle = 360 / SPIN_WHEEL_SEGMENTS.length;
    const startAngle = wheelRotation % 360;
    const targetAngle = 360 * 5 + claim.segmentIndex * segmentAngle + segmentAngle / 2;
    const duration = 4800; // 4.8 seconds deceleration
    const startTime = performance.now();
    lastSoundTickRef.current = Math.floor(startAngle / segmentAngle);

    const animateWheel = (now: number) => {
      const elapsed = now - startTime;
      const progress = Math.min(1, elapsed / duration);
      const easedProgress = easeOutQuart(progress);
      const currentAngle = startAngle + (targetAngle - startAngle) * easedProgress;

      // Play soft tick sound when passing slice boundaries
      const currentSliceBoundary = Math.floor(currentAngle / segmentAngle);
      if (currentSliceBoundary !== lastSoundTickRef.current) {
        try {
          playNotificationSound('tap');
        } catch {}
        lastSoundTickRef.current = currentSliceBoundary;
      }

      setWheelRotation(currentAngle);

      if (progress < 1) {
        animFrameRef.current = requestAnimationFrame(animateWheel);
      } else {
        // The wheel stops exactly on the wedge the server paid.
        spinningRef.current = false;
        setIsSpinning(false);
        setClaimedToday(true);
        setWonPrize({
          id: `prize_${claim.segmentIndex + 1}`,
          label: claim.prizeLabel,
          type: claim.prizeType as SpinPrize['type'],
          amount: claim.prizeAmount,
          description: 'مكافأة مضافة إلى حسابك',
        });
        setShowPrizeModal(true);

        const next = { coins: claim.coins, points: claim.points, level: claim.level };
        setBalance(next);
        onBalanceRef.current?.(next);

        try {
          playNotificationSound('success');
        } catch {}

        paperConfetti(100);
      }
    };

    animFrameRef.current = requestAnimationFrame(animateWheel);
  }, [isSpinning, claimedToday, wheelRotation]);

  // Claim Prize handler
  const handleClaimPrize = () => {
    setShowPrizeModal(false);
    if (wonPrize && onClaimPrize) {
      onClaimPrize(wonPrize);
    }
  };

  // Render SVG Slice paths
  // Center is (180, 180), Radius = 158
  const cx = 180;
  const cy = 180;
  const radius = 158;

  const renderSlices = () => {
    return SPIN_WHEEL_SEGMENTS.map((prize, k) => {
      // Each slice is 45 degrees
      // Center of slice k is at -(k * 45 + 22.5) degrees relative to top (12 o'clock)
      // When wheel rotates by targetAngle (1800 + k * 45 + 22.5), slice k lands at 12 o'clock
      const startDeg = -(k + 1) * 45;
      const endDeg = -k * 45;
      const midDeg = -(k * 45 + 22.5);

      const rad1 = (startDeg * Math.PI) / 180;
      const rad2 = (endDeg * Math.PI) / 180;

      const x1 = cx + radius * Math.sin(rad1);
      const y1 = cy - radius * Math.cos(rad1);
      const x2 = cx + radius * Math.sin(rad2);
      const y2 = cy - radius * Math.cos(rad2);

      const pathData = `M ${cx},${cy} L ${x1},${y1} A ${radius},${radius} 0 0,1 ${x2},${y2} Z`;
      const color = SLICE_COLORS[k % SLICE_COLORS.length];

      return (
        <g key={k}>
          <path
            d={pathData}
            fill={color.bg}
            stroke="#123B2F"
            strokeWidth="2.5"
            className="transition-colors"
          />

          {/* Slice text and icon aligned along slice centerline */}
          <g transform={`rotate(${midDeg} ${cx} ${cy})`}>
            {/* Label near outer edge */}
            <text
              x={cx}
              y={cy - radius + 38}
              textAnchor="middle"
              fill={color.text}
              fontSize="12.5"
              fontWeight="bold"
              fontFamily="Cairo, sans-serif"
              style={{ textShadow: '0 1px 2px rgba(0,0,0,0.3)' }}
            >
              {prize.label}
            </text>

            {/* Small icon indicator */}
            <circle
              cx={cx}
              cy={cy - radius + 14}
              r="4.5"
              fill={color.subtext}
              opacity="0.9"
            />
          </g>
        </g>
      );
    });
  };

  // Render 16 decorative gold/teal rim studs
  const renderRimStuds = () => {
    const studs = [];
    const count = 16;
    for (let i = 0; i < count; i++) {
      const angle = (i * 360) / count;
      const rad = (angle * Math.PI) / 180;
      const sx = cx + (radius + 8) * Math.sin(rad);
      const sy = cy - (radius + 8) * Math.cos(rad);
      studs.push(
        <circle
          key={i}
          cx={sx}
          cy={sy}
          r="3"
          fill={i % 2 === 0 ? '#C9A24B' : '#F7F0DF'}
          stroke="#123B2F"
          strokeWidth="1"
        />
      );
    }
    return studs;
  };

  return (
    <div
      ref={rootRef}
      dir="rtl"
      className={`qs-games qs-paper w-full max-w-lg mx-auto rounded-3xl p-5 md:p-7 relative overflow-hidden select-none ${className}`}
      style={{ border: '1px solid var(--qs-line-strong)', boxShadow: '4px 4px 0 var(--qs-shadow-hard)' }}
    >
      {/* Header bar */}
      <div className="relative mb-4 flex items-center justify-between gap-3 pb-3" style={{ borderBottom: '1px solid var(--qs-line)' }}>
        <div className="flex items-center gap-3">
          <SpinWheelLogo size={46} />
          <div>
            <h2 className="text-xl font-black leading-tight">عجلة الحظ</h2>
            <p className="text-xs font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              دور العجلة يوميا واحصل على مكافآت وجوائز مفاجئة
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

      {/* Daily spin status badge, from the server */}
      <div className="qs-stat mb-4 flex items-center justify-between px-3.5 py-2 text-xs font-bold">
        <div className="flex items-center gap-2">
          <Award className="w-4 h-4" style={{ color: 'var(--qs-brass)' }} />
          <span>المحاولات المتبقية لليوم:</span>
        </div>
        <span className="qs-pill">
          {!claimedToday ? 'متاحة الآن (1)' : 'تم التدوير اليوم (0)'}
        </span>
      </div>

      {/* Interactive Wheel Container */}
      <div className="relative flex flex-col items-center justify-center my-3">
        {/* Top Fixed Indicator Needle */}
        <div className="absolute -top-3 z-20 flex flex-col items-center pointer-events-none filter drop-shadow-[0_4px_8px_rgba(0,0,0,0.6)]">
          <div className="flex h-9 w-7 items-center justify-center rounded-t-md" style={{ background: 'var(--qs-brass)', border: '1px solid var(--qs-ink)' }}>
            <div className="w-2 h-2 rounded-full bg-white shadow-sm" />
          </div>
          <div className="h-0 w-0 border-l-[9px] border-r-[9px] border-t-[14px] border-l-transparent border-r-transparent" style={{ borderTopColor: 'var(--qs-brass)' }} />
        </div>

        {/* SVG Wheel with Outer Luxury Ring */}
        <div className={`qs-dip relative flex h-72 w-72 items-center justify-center sm:h-80 sm:w-80 ${dipping ? 'qs-dipping' : ''}`}>
          {/* Wheel Outer Bezel */}
          <div className="pointer-events-none absolute inset-0 rounded-full" style={{ border: '4px solid var(--qs-brass)', boxShadow: '3px 3px 0 var(--qs-shadow-hard)' }} />

          <svg
            viewBox="0 0 360 360"
            className="w-full h-full transform transition-transform"
            style={{
              transform: `rotate(${wheelRotation}deg)`,
              transformOrigin: 'center center',
            }}
          >
            {/* Outer Rim Ring */}
            <circle
              cx={cx}
              cy={cy}
              r={radius + 10}
              fill="#123B2F"
              stroke="#A87F33"
              strokeWidth="4"
            />

            {/* Slices */}
            {renderSlices()}

            {/* Rim decorative studs */}
            {renderRimStuds()}
          </svg>

          {/* Center Spin Button with pulsating Coral glow */}
          <div className="absolute z-10 flex items-center justify-center">
            <button
              type="button"
              onClick={handleSpin}
              disabled={isSpinning || claimedToday || !statusLoaded}
              className="w-20 h-20 rounded-full flex flex-col items-center justify-center font-bold text-xs text-[#123B2F] transition-transform active:scale-95 disabled:cursor-not-allowed"
              style={{
                background: 'var(--qs-brass-bright)',
                border: '3px solid var(--qs-paper-raised)',
                boxShadow: '0 3px 0 var(--qs-shadow-hard)',
                opacity: claimedToday && !isSpinning ? 0.65 : 1,
              }}
            >
              <RotateCw className={`mb-0.5 h-4 w-4 ${isSpinning ? 'animate-spin' : ''}`} />
              <span className="text-sm font-black">
                {isSpinning ? 'يدور...' : claimedToday ? 'تم اليوم' : 'تدوير'}
              </span>
            </button>
          </div>
        </div>
      </div>

      {spinError && (
        <div className="mt-3 rounded-2xl px-3 py-2.5 text-center text-xs font-bold" style={{ border: '1px solid var(--qs-brick)', color: 'var(--qs-brick)', background: 'var(--qs-paper-raised)' }}>
          {spinError}
        </div>
      )}

      {/* Hint / Subtext */}
      <div className="mt-3 px-3 py-2.5 text-center text-xs font-semibold" style={{ borderTop: '1px solid var(--qs-line)', color: 'var(--qs-ink-soft)' }}>
        {!claimedToday ? (
          <span>
            اضغط على زر التدوير في المنتصف لتجربة حظك اليوم!
          </span>
        ) : (
          <span>
            لقد استخدمت محاولة التدوير اليومية. موعدنا غدا مع محاولة جديدة!
          </span>
        )}
      </div>

      {/* Start screen */}
      {!started && (
        <GameStartScreen
          logo={<SpinWheelLogo size={84} />}
          title="عجلة الحظ"
          howTo="محاولة واحدة كل يوم. دور العجلة وشوف جائزتك من العملات والخبرة."
          stats={[
            {
              label: 'محاولة اليوم',
              value: !statusLoaded ? 'جارٍ التحقق…' : claimedToday ? 'تم التدوير اليوم' : 'متاحة الآن',
            },
          ]}
          onStart={() => setStarted(true)}
          testId="wheel-start"
        />
      )}

      {/* Prize: stamp first, then the prize and the real balance */}
      {showPrizeModal && wonPrize && (
        <div className="qs-end-overlay">
          <div className="qs-end-panel w-full max-w-sm p-6 text-center">
            <Stamp text="جائزة اليوم" brass />
            <div className="mx-auto mt-4 flex h-16 w-16 items-center justify-center">
              {wonPrize.type === 'streak_freeze' ? (
                <Shield className="h-10 w-10" style={{ color: 'var(--qs-success)' }} />
              ) : wonPrize.type === 'multiplier' ? (
                <Zap className="h-10 w-10" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />
              ) : wonPrize.type === 'mystery' ? (
                <Gift className="h-10 w-10" style={{ color: 'var(--qs-brass)' }} />
              ) : wonPrize.type === 'xp' ? (
                <Star className="h-10 w-10" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />
              ) : (
                <Trophy className="h-10 w-10" style={{ color: 'var(--qs-brass)' }} fill="currentColor" />
              )}
            </div>
            <h3 className="mt-2 text-2xl font-black">مبروك الجائزة</h3>
            <p className="mt-1 text-sm font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              وقفت العجلة على جائزتك اليومية
            </p>
            <div className="qs-stat mt-4 px-4 py-3">
              <div className="text-2xl font-black">{wonPrize.label}</div>
              <div className="mt-0.5 text-xs font-bold" style={{ color: 'var(--qs-ink-soft)' }}>
                {wonPrize.description || 'مكافأة مضافة إلى حسابك'}
              </div>
              {balance && (
                <div className="mt-2 text-xs font-bold tabular-nums">
                  رصيدك الآن: <Odometer value={balance.coins} /> عملة · <Odometer value={balance.points} /> نقطة
                </div>
              )}
            </div>
            <button type="button" onClick={handleClaimPrize} className="qs-btn-primary mt-5 w-full">
              استلام الجائزة
            </button>
          </div>
        </div>
      )}
    </div>
  );
};
