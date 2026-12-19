import React, { useCallback, useEffect, useRef, useState } from 'react';
import { getDailyRewardBoxStatus } from '../../lib/db';
import { shouldScheduleDailyRewardBoxStatusRefresh } from '../../lib/dailyRewardBoxStatusRefresh';
import { QuizGiftBox, type QuizGiftBoxHandle } from './QuizGiftBox';
import type { DailyBoxAnchor } from './DailyBoxReveal';

/**
 * The daily box, floating over the app instead of sitting in the home feed.
 *
 * One small button in the bottom corner while a member is signed in: the box itself, breathing
 * while today's is unopened, dimmed with the countdown when it is not. Tapping it asks the app to
 * send that same box up to the middle of the screen, where it opens on its own backdrop. The
 * claim, the cooldown and the refusal are untouched; only the way the box arrives and opens changed.
 *
 * The reveal is deliberately not rendered here. This widget sits inside the app shell, and the
 * shell is replaced by the loading and error screens whenever the profile bootstrap runs again,
 * which the claim itself triggers. The reveal is owned by App instead, above that switch, so a
 * refresh cannot take the member's prize off the screen. This button only says where the box is.
 */

export interface DailyBoxOpenPayload {
  anchor: DailyBoxAnchor;
  locked: boolean;
  nextAt: number | null;
}

interface DailyBoxWidgetProps {
  userId: string | null;
  lang?: 'ar' | 'en';
  /** True while the app is showing the reveal this button asked for. */
  revealOpen?: boolean;
  /** Hands the box's position to the app, which mounts the reveal above the shell switch. */
  onOpenReveal?: (payload: DailyBoxOpenPayload) => void;
}

/** The smallest readable countdown: hours and minutes, or minutes and seconds. */
export const compactCountdown = (target: number, now: number = Date.now()): string => {
  const diff = Math.max(0, target - now);
  const hours = Math.floor(diff / 3_600_000);
  const minutes = Math.floor((diff % 3_600_000) / 60_000);
  const seconds = Math.floor((diff % 60_000) / 1000);
  return hours > 0
    ? `${hours}:${String(minutes).padStart(2, '0')}`
    : `${minutes}:${String(seconds).padStart(2, '0')}`;
};

export const DailyBoxWidget: React.FC<DailyBoxWidgetProps> = ({
  userId,
  lang = 'ar',
  revealOpen = false,
  onOpenReveal,
}) => {
  const isAr = lang === 'ar';
  const [locked, setLocked] = useState(false);
  const [nextAt, setNextAt] = useState<number | null>(null);
  const [countdown, setCountdown] = useState('');
  const [sceneRequested, setSceneRequested] = useState(false);
  const requestScene = useCallback(() => setSceneRequested(true), []);
  const wasOpenRef = useRef(false);
  const [retryAt, setRetryAt] = useState<number | null>(null);
  const boxStageRef = useRef<HTMLSpanElement | null>(null);
  const giftRef = useRef<QuizGiftBoxHandle | null>(null);
  const buttonRef = useRef<HTMLButtonElement | null>(null);

  const readState = useCallback(() => {
    if (!userId) return;
    let cancelled = false;
    getDailyRewardBoxStatus()
      .then((status) => {
        if (cancelled) return;
        setLocked(Boolean(status.claimedToday));
        setNextAt(status.nextAvailableAt ? new Date(status.nextAvailableAt).getTime() : null);
      })
      .catch((error) => {
        // No guess. Whatever the box last knew stays on screen and the read is tried again: a
        // status that will not load must never flip a spent box to ready, which would open it
        // twice, nor a ready box to spent.
        console.warn('Daily box status unavailable:', error);
        if (!cancelled) setRetryAt(Date.now() + 60_000);
      });
    return () => {
      cancelled = true;
    };
  }, [userId]);

  useEffect(() => readState(), [readState]);

  useEffect(() => {
    if (nextAt === null) return undefined;
    const tick = () => setCountdown(compactCountdown(nextAt));
    tick();
    const timer = window.setInterval(tick, 1000);
    return () => window.clearInterval(timer);
  }, [nextAt]);

  // The server returns now() for an unopened box, so scheduling at nextAt unconditionally
  // creates a 1.5s RPC loop while the box is ready. Only a claimed box has a future server
  // boundary that can change its answer; read once after that cooldown expires.
  useEffect(() => {
    if (!shouldScheduleDailyRewardBoxStatusRefresh(locked, nextAt)) return undefined;
    const timer = window.setTimeout(() => readState(), Math.max(0, nextAt - Date.now()) + 1500);
    return () => window.clearTimeout(timer);
  }, [locked, nextAt, readState]);

  // A failed read comes back on its own instead of leaving the box stuck on an old answer.
  useEffect(() => {
    if (retryAt === null) return undefined;
    const timer = window.setTimeout(() => {
      setRetryAt(null);
      readState();
    }, Math.max(1000, retryAt - Date.now()));
    return () => window.clearTimeout(timer);
  }, [retryAt, readState]);

  /** Where the box is right now, so the reveal can start the flight from the corner it left. */
  const open = useCallback(() => {
    if (revealOpen) return;
    const image = boxStageRef.current?.getBoundingClientRect();
    const button = buttonRef.current?.getBoundingClientRect();
    let anchor: DailyBoxAnchor;
    if (image && image.width > 0) {
      anchor = { cx: image.left + image.width / 2, cy: image.top + image.height / 2, width: image.width };
    } else if (button && button.width > 0) {
      anchor = { cx: button.left + button.width / 2, cy: button.top + button.height / 2, width: button.width * 1.5 };
    } else {
      anchor = { cx: window.innerWidth - 48, cy: window.innerHeight - 56, width: 96 };
    }
    onOpenReveal?.({ anchor, locked, nextAt });
  }, [revealOpen, onOpenReveal, locked, nextAt]);

  // The reveal closed (or the claim landed and the app put it away): the box asks the server what
  // it looks like now, once, and only when it was open before.
  useEffect(() => {
    if (wasOpenRef.current && !revealOpen) readState();
    wasOpenRef.current = revealOpen;
  }, [revealOpen, readState]);

  /** A spent box answers the tap itself: a quarter turn in place, and no reveal. */
  const handleTap = useCallback(() => {
    requestScene();
    if (locked) {
      giftRef.current?.turn(90);
      return;
    }
    open();
  }, [locked, open, requestScene]);

  if (!userId) return null;

  const label = locked
    ? isAr
      ? `صندوق الجوائز اليومي، يفتح بعد ${countdown || 'قليل'}`
      : `Daily reward box, opens in ${countdown || 'a moment'}`
    : isAr
      ? 'افتح صندوق الجوائز اليومي'
      : 'Open the daily reward box';

  return (
    <>
      <button
        ref={buttonRef}
        type="button"
        onClick={handleTap}
        onMouseEnter={requestScene}
        onFocus={requestScene}
        data-testid="daily-box-widget"
        data-state={locked ? 'locked' : 'ready'}
        aria-haspopup="dialog"
        aria-expanded={revealOpen}
        aria-label={label}
        title={label}
        style={{ bottom: 'calc(env(safe-area-inset-bottom, 0px) + 10px)' }}
        className="fixed right-2 z-40 grid h-16 w-16 place-items-center rounded-full bg-transparent text-slate-400 transition-transform active:scale-95"
      >
        {!locked && (
          <span
            aria-hidden="true"
            className="pointer-events-none absolute h-11 w-11 rounded-full bg-[#2AC3BB]/40 blur-xl motion-safe:animate-[boxHalo_3.4s_ease-in-out_infinite]"
          />
        )}
        {/* The still was rendered from this same model. Keep it until someone reaches for the box;
            a floating control is already in view, so intersection would start the download on boot. */}
        <span
          ref={boxStageRef}
          className={`pointer-events-none relative block h-[150%] w-[150%] transition-[filter,opacity] duration-300 ${
            locked ? 'opacity-45 saturate-50' : 'drop-shadow-[0_10px_18px_rgba(0,0,0,0.45)]'
          }`}
        >
          <QuizGiftBox
            ref={giftRef}
            open={false}
            compact
            deferScene={!sceneRequested}
            openOnClick={false}
            label={label}
            still={<img src="/box/daily-box.webp" alt="" draggable={false} className="h-full w-full object-contain" />}
          />
        </span>
        {locked && (
          <span
            data-testid="daily-box-widget-countdown"
            className="absolute end-0 top-0 rounded-full border border-white/10 bg-[#031717]/95 px-1.5 py-0.5 font-mono text-[9px] font-black leading-none text-[#FBDFC7]"
          >
            {countdown || '—'}
          </span>
        )}
      </button>

    </>
  );
};

export default DailyBoxWidget;
