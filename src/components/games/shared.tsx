import React, { useEffect, useRef, useState } from 'react';
import confetti from 'canvas-confetti';
import gsap from 'gsap';
import { CosmoMascot } from '../mascot/CosmoMascot';

/**
 * Pieces every game shares, so the section moves with one hand: the
 * scramble-decode title, the odometer score, the start screen with its one
 * hero button, the ink stamp and the paper confetti. The motion ideas —
 * squash press, burst on a win — follow the family brief; the burst is the
 * like-button particle idea from the UI Moments gallery reimplemented with
 * the canvas-confetti already in the bundle, tinted to paper and brass.
 */

export function prefersReducedMotion(): boolean {
  return typeof window !== 'undefined'
    && typeof window.matchMedia === 'function'
    && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
}

/** Paper confetti: cream, brass, brick and ink-green squares, never neon. */
export function paperConfetti(particleCount = 90): void {
  try {
    confetti({
      particleCount,
      spread: 85,
      origin: { y: 0.62 },
      shapes: ['square'],
      scalar: 0.9,
      colors: ['#F7F0DF', '#C9A24B', '#A87F33', '#B3402A', '#123B2F'],
      disableForReducedMotion: true,
    });
  } catch {
    /* confetti is celebration, not state; the win still counts without it */
  }
}

const SCRAMBLE_SET = 'ابتثجحخدذرزسشصضطظعغفقكلمنهوي';

/**
 * A title that decodes: Arabic letters scramble, then lock in one by one
 * from the reading start. The split spans are decoration for sighted
 * readers; the full string rides in aria-label so a screen reader hears the
 * title once, whole. Reduced motion shows the final title immediately.
 */
export const ScrambleTitle: React.FC<{ text: string; className?: string }> = ({ text, className = '' }) => {
  const [shown, setShown] = useState(text);
  useEffect(() => {
    if (prefersReducedMotion()) {
      setShown(text);
      return;
    }
    const letters = Array.from(text);
    const started = performance.now();
    const duration = 650;
    const timer = window.setInterval(() => {
      const progress = Math.min(1, (performance.now() - started) / duration);
      const locked = Math.floor(progress * letters.length);
      setShown(
        letters
          .map((letter, index) => {
            if (index < locked || letter === ' ') return letter;
            return SCRAMBLE_SET[Math.floor(Math.random() * SCRAMBLE_SET.length)];
          })
          .join(''),
      );
      if (progress >= 1) {
        window.clearInterval(timer);
        setShown(text);
      }
    }, 42);
    return () => window.clearInterval(timer);
  }, [text]);
  return (
    <span className={className} aria-label={text} role="text">
      <span aria-hidden="true">{shown}</span>
    </span>
  );
};

/**
 * Rolling digits. Each digit is a 0-9 column rolled by transform; the
 * least-significant digit starts first, the rest follow 30ms apart, and a
 * falling number rolls its columns back down. Tabular numerals keep the
 * width still. Reduced motion lands on the final value at once (the CSS
 * collapses the transition, and the value itself is never animated here).
 */
export const Odometer: React.FC<{ value: number; className?: string }> = ({ value, className = '' }) => {
  const text = String(Math.max(0, Math.round(value)));
  const digits = Array.from(text);
  return (
    <span className={`qs-odometer ${className}`} aria-label={text}>
      {digits.map((digit, index) => {
        const fromRight = digits.length - 1 - index;
        return (
          <span key={`${digits.length}-${index}`} className="qs-odo-digit" aria-hidden="true">
            <span
              className="qs-odo-strip"
              style={{
                transform: `translateY(-${Number(digit)}em)`,
                transitionDelay: `${fromRight * 30}ms`,
              }}
            >
              {Array.from({ length: 10 }, (_, n) => (
                <span key={n}>{n}</span>
              ))}
            </span>
          </span>
        );
      })}
    </span>
  );
};

/** The ink stamp that lands on a win or a new record. */
export const Stamp: React.FC<{ text: string; brass?: boolean; className?: string }> = ({
  text,
  brass = false,
  className = '',
}) => (
  <span className={`qs-stamp ${brass ? 'qs-stamp-brass' : ''} ${className}`}>{text}</span>
);

export interface StartStat {
  label: string;
  value: React.ReactNode;
}

interface GameStartScreenProps {
  logo: React.ReactNode;
  title: string;
  /** One short line: how to play. */
  howTo: string;
  /** Only numbers the game honestly tracks; omit the row when unknown. */
  stats?: StartStat[];
  onStart: () => void;
  startLabel?: string;
  /** A secondary door, e.g. the stage list. Never a second hero. */
  extra?: React.ReactNode;
  testId?: string;
}

/**
 * The start screen every game opens on: logo, decoding title, one how-to
 * line, the tracked numbers when there are any, and ONE big «ابدأ اللعب».
 * It covers the board (which stays mounted underneath, aria-hidden by the
 * caller) so timers and progress reads can settle behind it, and the hero
 * button is reachable without scrolling at phone width.
 */
export const GameStartScreen: React.FC<GameStartScreenProps> = ({
  logo,
  title,
  howTo,
  stats,
  onStart,
  startLabel = 'ابدأ اللعب',
  extra,
  testId,
}) => {
  const buttonRef = useRef<HTMLButtonElement>(null);
  const logoRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    buttonRef.current?.focus({ preventScroll: true });
  }, []);
  // A living logo: every few seconds the mark does one small letterpress
  // squash and springs back with a back.out overshoot. GSAP core only —
  // splitting the Arabic title per letter would break its joins, so the
  // title keeps the scramble decode and the logo carries the playfulness.
  useEffect(() => {
    if (!logoRef.current || prefersReducedMotion()) return;
    const tween = gsap.to(logoRef.current, {
      scaleX: 1.06,
      scaleY: 0.92,
      duration: 0.16,
      ease: 'power2.in',
      yoyo: true,
      repeat: -1,
      repeatDelay: 2.6,
      transformOrigin: '50% 90%',
    });
    return () => {
      tween.kill();
    };
  }, []);
  return (
    <div className="qs-start-overlay" data-testid={testId}>
      <div className="flex w-full max-w-sm flex-col items-center text-center">
        <div ref={logoRef} className="qs-rise relative" style={{ '--qs-i': 0 } as React.CSSProperties}>
          {logo}
          {/* The circular mascot rides every game's start screen, the same
              avatar shape he wears everywhere else. */}
          <span className="absolute -bottom-2 -end-7" data-testid="qs-start-mascot" aria-hidden="true">
            <CosmoMascot state="welcome" size={52} circular />
          </span>
        </div>
        <h2
          className="qs-rise mt-3 text-[30px] font-black leading-tight"
          style={{ '--qs-i': 1 } as React.CSSProperties}
        >
          <ScrambleTitle text={title} />
        </h2>
        <p
          className="qs-rise mt-2 max-w-[300px] text-[14px] font-semibold leading-relaxed"
          style={{ '--qs-i': 2, color: 'var(--qs-ink-soft)' } as React.CSSProperties}
        >
          {howTo}
        </p>
        {stats && stats.length > 0 && (
          <div
            className="qs-rise mt-4 flex flex-wrap items-stretch justify-center gap-2"
            style={{ '--qs-i': 3 } as React.CSSProperties}
          >
            {stats.map((stat) => (
              <div key={stat.label} className="qs-stat min-w-[92px] px-3 py-2">
                <div className="qs-stat-label text-[11px] font-bold">{stat.label}</div>
                <div className="text-[16px] font-black tabular-nums">{stat.value}</div>
              </div>
            ))}
          </div>
        )}
        <button
          ref={buttonRef}
          type="button"
          onClick={onStart}
          data-testid="qs-start-button"
          className="qs-btn-primary qs-rise mt-6 w-full max-w-[280px]"
          style={{ '--qs-i': 4 } as React.CSSProperties}
        >
          {startLabel}
        </button>
        {extra && (
          <div className="qs-rise mt-3" style={{ '--qs-i': 5 } as React.CSSProperties}>
            {extra}
          </div>
        )}
      </div>
    </div>
  );
};
