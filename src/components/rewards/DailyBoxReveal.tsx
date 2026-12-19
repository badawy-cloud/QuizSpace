import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import confetti from 'canvas-confetti';
import gsap from 'gsap';
import { Clock } from 'lucide-react';
import { claimDailyRewardBox, type RewardRarity } from '../../lib/db';
import { QuizGiftBox } from './QuizGiftBox';
import { QuizSpaceCoinsToken, QuizSpacePointsToken } from '../brand/QuizSpaceTokens';
import { rewardArtwork } from '../../lib/rewardArtwork';

/**
 * The daily box, opened in the middle of the screen.
 *
 * The box the member taps in the corner is the thing that travels: it rises from where it sits to
 * the centre with one turn, the screen dims behind it, and it opens on its own backdrop. What the
 * claim paid comes out as cards standing in the box's own glow. There is no panel around any of
 * it, and a tap anywhere puts it away.
 *
 * The draw still happens on the server, once. Nothing here picks a prize or prints a number the
 * claim did not return.
 */

export interface DailyBoxAnchor {
  /** Centre of the corner box, in viewport pixels. */
  cx: number;
  cy: number;
  /** Width the box is drawn at in the corner, in viewport pixels. */
  width: number;
}

interface DailyBoxRevealProps {
  anchor: DailyBoxAnchor;
  /** Today is already spent: the box flies out and refuses instead of asking the server. */
  locked: boolean;
  /** When the next box opens, for the line under a spent box. */
  nextAt: number | null;
  lang?: 'ar' | 'en';
  onClose: () => void;
  /** The claim landed: the caller re-reads the balance and the box's state. */
  onClaimed: () => void;
}

type Phase = 'flying' | 'opening' | 'refused' | 'failed';

interface Won {
  rarity: RewardRarity;
  label: string;
  points: number;
  coins: number;
  itemId?: string | null;
  itemName?: string | null;
  durationDays?: number | null;
}

/** Where the box's body sits inside the scene's square frame: measured from the rendered scene,
 *  not guessed, so the corner still and the live box are the same size when one hands over to
 *  the other. */
export const BOX_IN_FRAME = 0.58;

const RARITY: Record<RewardRarity, { name: string; nameEn: string; edge: string; card: string; chip: string }> = {
  ordinary: {
    name: 'عادي',
    nameEn: 'Ordinary',
    edge: 'border-[#2AC3BB]/45',
    card: 'from-[#0C3232] to-[#031717]',
    chip: 'bg-[#2AC3BB]/20 text-[#2AC3BB]',
  },
  gold: {
    name: 'ذهبي',
    nameEn: 'Gold',
    edge: 'border-amber-300/60',
    card: 'from-[#4a3410] to-[#1a1206]',
    chip: 'bg-amber-400/20 text-amber-300',
  },
  diamond: {
    name: 'ماسي',
    nameEn: 'Diamond',
    edge: 'border-[#FCF6EE]/70',
    card: 'from-[#3d2220] to-[#150a09]',
    chip: 'bg-[#EE8361]/20 text-[#FBDFC7]',
  },
};

const FLY = 0.66;

const reducedMotion = () =>
  typeof window !== 'undefined' && Boolean(window.matchMedia?.('(prefers-reduced-motion: reduce)').matches);

export const DailyBoxReveal: React.FC<DailyBoxRevealProps> = ({
  anchor,
  locked,
  nextAt,
  lang = 'ar',
  onClose,
  onClaimed,
}) => {
  const isAr = lang === 'ar';
  const stageRef = useRef<HTMLDivElement>(null);
  const boxRef = useRef<HTMLDivElement>(null);
  const haloRef = useRef<HTMLDivElement>(null);
  const dialogRef = useRef<HTMLDivElement>(null);
  const claimedRef = useRef(false);
  const cardRefs = useRef<(HTMLDivElement | null)[]>([]);

  const [arrived, setArrived] = useState(false);
  const [phase, setPhase] = useState<Phase>('flying');
  const [won, setWon] = useState<Won | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [countdown, setCountdown] = useState('');
  const [claimSettled, setClaimSettled] = useState(locked);

  // Countdown to the next box, for the line under a spent one.
  useEffect(() => {
    if (nextAt === null) return undefined;
    const tick = () => {
      const diff = Math.max(0, nextAt - Date.now());
      const hours = Math.floor(diff / 3_600_000);
      const minutes = Math.floor((diff % 3_600_000) / 60_000);
      const seconds = Math.floor((diff % 60_000) / 1000);
      setCountdown(`${hours}:${String(minutes).padStart(2, '0')}:${String(seconds).padStart(2, '0')}`);
    };
    tick();
    const timer = window.setInterval(tick, 1000);
    return () => window.clearInterval(timer);
  }, [nextAt]);

  // The draw goes out as the box leaves the corner, so the box is opening on a real answer
  // rather than on a wait. A refusal from the server is the same box as an already-spent day.
  useEffect(() => {
    if (locked) return undefined;
    let alive = true;
    claimDailyRewardBox()
      .then((result) => {
        if (!alive) return;
        if (result.claimed) {
          claimedRef.current = true;
          setWon({
            rarity: (result.rarity || 'ordinary') as RewardRarity,
            label: result.prize?.label || '',
            points: result.prize?.points || 0,
            coins: result.prize?.coins || 0,
            itemId: result.prize?.itemId ?? null,
            itemName: result.prize?.itemName ?? null,
            durationDays: result.prize?.durationDays ?? null,
          });
          onClaimed();
        } else {
          setNotice(isAr ? 'الصندوق ده اتفتح النهارده خلاص.' : 'This box was already opened today.');
        }
        setClaimSettled(true);
      })
      .catch(() => {
        if (!alive) return;
        setNotice(
          isAr
            ? 'تعذّر الوصول للخادم، ومسجلش حاجة. جرّب تاني.'
            : 'Could not reach the server, and nothing was recorded. Try again.'
        );
        setClaimSettled(true);
      });
    return () => {
      alive = false;
    };
    // The claim is sent once, when the box leaves the corner.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // The flight: from the corner box to the middle of the screen, one turn on the way up.
  useLayoutEffect(() => {
    const stage = stageRef.current;
    const box = boxRef.current;
    if (!stage || !box) return undefined;
    const rect = stage.getBoundingClientRect();
    if (!rect.width) return undefined;

    if (reducedMotion()) {
      gsap.set(box, { x: 0, y: 0, scale: 1, rotateY: 0 });
      gsap.set(haloRef.current, { opacity: 1, scale: 1 });
      setArrived(true);
      return undefined;
    }

    const startScale = Math.max(0.06, anchor.width / rect.width);
    gsap.set(box, {
      x: anchor.cx - (rect.left + rect.width / 2),
      y: anchor.cy - (rect.top + rect.height / 2),
      scale: startScale,
      rotate: 0,
      rotateY: -22,
      rotateX: 8,
      transformPerspective: 1100,
      transformOrigin: '50% 50%',
    });
    gsap.set(haloRef.current, { opacity: 0, scale: 0.55 });

    const timeline = gsap.timeline({ onComplete: () => setArrived(true) });
    timeline.to(haloRef.current, { opacity: 1, scale: 1, duration: FLY * 0.9, ease: 'power2.out' }, 0);
    timeline.to(
      box,
      { x: 0, y: -10, scale: 1.04, rotate: -330, rotateY: -4, rotateX: 0, duration: FLY * 0.72, ease: 'power2.inOut' },
      0
    );
    timeline.to(box, { y: 0, scale: 1, rotate: -360, rotateY: 0, duration: FLY * 0.28, ease: 'power2.out' }, FLY * 0.72);

    return () => {
      timeline.kill();
    };
    // The flight runs once, on mount.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  /** Three turns and back: the refusal of a box that is already spent, and it asks nothing. */
  const refuse = useCallback(() => {
    setPhase('refused');
    setNotice(
      isAr ? 'استلمت هدية النهارده. الصندوق يفتح تاني بعد العداد.' : 'Today’s box is spent. It opens again after the countdown.'
    );
    const box = boxRef.current;
    if (!box || reducedMotion()) return;
    gsap.fromTo(box, { rotate: 0 }, { rotate: -1080, duration: 1.05, ease: 'power2.inOut' });
  }, [isAr]);

  // The box only opens on an answer, and only once it is standing in the middle.
  useEffect(() => {
    if (!arrived || !claimSettled || phase !== 'flying') return;
    if (won) {
      setPhase('opening');
      return;
    }
    if (locked) {
      refuse();
      return;
    }
    setPhase('failed');
  }, [arrived, claimSettled, phase, won, locked, refuse]);

  const onReveal = useCallback(() => {
    if (reducedMotion()) return;
    confetti({
      particleCount: won?.rarity === 'diamond' ? 140 : 70,
      spread: 80,
      startVelocity: 34,
      origin: { x: 0.5, y: 0.42 },
      colors: ['#2AC3BB', '#007472', '#EE8361', '#F59E0B', '#FCF6EE'],
      disableForReducedMotion: true,
    });
  }, [won]);

  // Tap anywhere closes it, and Escape does the same for a keyboard.
  useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKey);
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    dialogRef.current?.focus();
    return () => {
      window.removeEventListener('keydown', onKey);
      document.body.style.overflow = previous;
    };
  }, [onClose]);

  const rarity = RARITY[won?.rarity || 'ordinary'];

  const cards = useMemo(() => {
    if (!won) return [];
    const list: { key: string; label: string; value: string; kind: 'points' | 'coins' | 'item'; art?: string | null }[] = [];
    if (won.points > 0) {
      list.push({
        key: 'points',
        label: isAr ? 'نقاط' : 'Points',
        value: `+${won.points.toLocaleString('en-US')}`,
        kind: 'points',
      });
    }
    if (won.coins > 0) {
      list.push({
        key: 'coins',
        label: isAr ? 'عملات' : 'Coins',
        value: `+${won.coins.toLocaleString('en-US')}`,
        kind: 'coins',
      });
    }
    if (won.itemName) {
      list.push({
        key: 'item',
        label: won.itemName,
        value: won.durationDays ? `${won.durationDays} ${isAr ? 'يوم' : 'days'}` : isAr ? 'هدية' : 'Gift',
        kind: 'item',
        // The frame's own artwork, the one the store shows. A reward the store has no picture
        // for gets no picture here either: the card prints its name and nothing else.
        art: rewardArtwork(won.itemId),
      });
    }
    return list;
  }, [won, isAr]);

  // The cards stand side by side and never overlap: a gift card with its number hidden behind the
  // next one is a card nobody can read. The middle one is square to the reader and the outer ones
  // turn away and sit a little further back, so the row has depth instead of being three flat
  // pictures.
  const fan = (index: number, total: number) => {
    if (total <= 1) return { x: 0, y: 0, rotate: 0, z: 0 };
    const step = index - (total - 1) / 2;
    return { x: step * 124, y: Math.abs(step) * 7, rotate: -step * 11, z: -Math.abs(step) * 42 };
  };

  // The cards come out of the box: each one starts inside it, small and edge-on, and swings up and
  // out into its place in the row, one after the other. The row it settles into is the same fan as
  // before; the depth is in the way they arrive.
  useEffect(() => {
    if (phase !== 'opening' || !arrived) return undefined;
    const els = cardRefs.current.slice(0, cards.length).filter(Boolean) as HTMLDivElement[];
    if (els.length === 0) return undefined;
    if (reducedMotion()) return undefined;
    const timeline = gsap.timeline();
    els.forEach((el, index) => {
      timeline.from(
        el,
        {
          x: 0,
          y: 84,
          z: -300,
          scale: 0.32,
          rotateY: 46,
          opacity: 0,
          transformPerspective: 1000,
          transformOrigin: '50% 50%',
          duration: 0.62,
          ease: 'back.out(1.5)',
        },
        index * 0.14,
      );
    });
    return () => {
      timeline.kill();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [phase, arrived, cards.length]);

  return (
    <div
      ref={dialogRef}
      role="dialog"
      aria-modal="true"
      aria-label={isAr ? 'صندوق الجوائز اليومي' : 'Daily reward box'}
      tabIndex={-1}
      data-testid="daily-box-reveal"
      data-phase={phase}
      onClick={onClose}
      className="qs-dark-surface fixed inset-0 z-[10000] overflow-hidden bg-[#010d0c]/90 outline-none dark:bg-[#010d0c]/86"
    >
      {/* The box's own background: a pool of light it stands in, and the floor under it. */}
      <div className="pointer-events-none absolute inset-0">
        <div
          ref={haloRef}
          className="absolute left-1/2 top-[45%] h-[560px] w-[560px] -translate-x-1/2 -translate-y-1/2 rounded-full"
          style={{
            background:
              'radial-gradient(circle, rgba(42,195,187,0.30) 0%, rgba(0,116,114,0.22) 38%, rgba(0,116,114,0.06) 62%, rgba(0,0,0,0) 72%)',
          }}
        />
        <div
          className="absolute left-1/2 top-[59%] h-24 w-[62%] -translate-x-1/2 rounded-[50%]"
          style={{ background: 'radial-gradient(ellipse, rgba(0,116,114,0.45) 0%, rgba(0,0,0,0) 70%)', filter: 'blur(10px)' }}
        />
      </div>

      <div className="relative h-full w-full">
        {/* The stage. Wider than a phone on purpose: the box is drawn at 58% of its frame, so the
            frame has to be bigger than the box the member should see. */}
        <div
          ref={stageRef}
          data-testid="daily-box-stage"
          className="pointer-events-none absolute left-1/2 top-[45%] w-[min(112vw,460px)] -translate-x-1/2 -translate-y-1/2"
          style={{ aspectRatio: '1 / 1' }}
        >
          <div ref={boxRef} className="h-full w-full">
            <QuizGiftBox
              open={phase === 'opening'}
              label={isAr ? 'افتح صندوق الجوائز اليومي' : 'Open the daily reward box'}
              onReveal={onReveal}
              still={<img src="/box/daily-box.webp" alt="" className="h-full w-full object-contain" draggable={false} />}
            >
              {cards.length > 0 && (
                <div className="relative h-[190px] w-full" style={{ perspective: '1000px' }}>
                  {cards.map((card, index) => {
                    const place = fan(index, cards.length);
                    return (
                      <div
                        key={card.key}
                        className="absolute left-1/2 top-1/2"
                        style={{
                          transform: `translate(-50%, -50%) translate3d(${place.x}px, ${place.y}px, ${place.z}px) rotateY(${place.rotate}deg)`,
                          transformStyle: 'preserve-3d',
                        }}
                      >
                        <div
                          ref={(el) => {
                            cardRefs.current[index] = el;
                          }}
                          data-testid="box-gift-card-slot"
                          style={{ transformStyle: 'preserve-3d' }}
                        >
                        <div
                          data-testid="box-gift-card"
                          className={`flex h-[150px] w-[116px] flex-col items-center justify-between rounded-[26px] border bg-gradient-to-b ${rarity.edge} ${rarity.card} px-2.5 py-4 shadow-[0_26px_46px_-18px_rgba(0,0,0,0.9)]`}
                        >
                          {card.kind === 'item' && card.art ? (
                            // A frame is a ring around a photo, and on its own a bare ring reads as a
                            // spinner. The quiet disc inside is the empty photo slot, so the artwork
                            // reads as the frame it is.
                            <span className="relative grid h-14 w-14 place-items-center">
                              <span className="h-8 w-8 rounded-full bg-black/35 shadow-[inset_0_1px_3px_rgba(0,0,0,0.55)] ring-1 ring-inset ring-white/10" aria-hidden="true" />
                              <img
                                src={card.art}
                                alt=""
                                aria-hidden="true"
                                draggable={false}
                                className="absolute inset-0 h-14 w-14 object-contain drop-shadow-[0_6px_12px_rgba(0,0,0,0.55)]"
                              />
                            </span>
                          ) : card.kind === 'item' ? (
                            <span className="h-14 w-14" aria-hidden="true" />
                          ) : (
                            <span className="grid h-11 w-11 place-items-center rounded-2xl bg-white/5">
                              {card.kind === 'points' ? (
                                <QuizSpacePointsToken className="h-7 w-7" />
                              ) : (
                                <QuizSpaceCoinsToken className="h-7 w-7" />
                              )}
                            </span>
                          )}
                          <span className="flex w-full min-w-0 flex-col items-center gap-1">
                            <span dir="ltr" className="text-xl font-black leading-none text-[#FCF6EE]">
                              {card.value}
                            </span>
                            {/* One line with an ellipsis. The card is 116px wide and 150px tall and the
                                row is rotated up to 11 degrees, so a second line of the item name fell off
                                the bottom edge and cut glyphs in half. A name too long for the card now
                                ends in an ellipsis, which reads as short rather than broken. */}
                            <span
                              data-testid="box-gift-card-label"
                              className="w-full truncate text-center text-[11.5px] font-bold leading-snug text-slate-200"
                            >
                              {card.label}
                            </span>
                          </span>
                          </div>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )}
            </QuizGiftBox>
          </div>
        </div>

        {/* Under the box: the rarity and what happens next, or why it refused. */}
        <div className="pointer-events-none absolute inset-x-0 top-[62%] flex flex-col items-center gap-1.5 px-6 text-center">
          {notice ? (
            <p data-testid="daily-box-reveal-notice" className="max-w-xs text-xs font-bold leading-relaxed text-[#FBDFC7]">
              {notice}
            </p>
          ) : phase === 'opening' && won ? (
            <p data-testid="daily-box-reveal-rarity" className={`rounded-full px-3 py-1 text-[11px] font-black ${rarity.chip}`}>
              {isAr ? `صندوق ${rarity.name}` : `${rarity.nameEn} box`}
            </p>
          ) : null}
          {phase === 'refused' && countdown && (
            <p className="flex items-center gap-1.5 text-[11px] font-bold text-[#8BAEAD]">
              <Clock className="h-3.5 w-3.5" aria-hidden="true" />
              <span>{isAr ? 'الصندوق الجديد بعد' : 'Next box in'}</span>
              <span className="font-mono font-black text-[#FCF6EE]">{countdown}</span>
            </p>
          )}
          {(phase === 'opening' || phase === 'refused' || phase === 'failed') && (
            <p className="mt-1 text-[10px] font-semibold text-[#8BAEAD]/70">
              {isAr ? 'دوس في أي مكان تقفل' : 'Tap anywhere to close'}
            </p>
          )}
        </div>
      </div>
    </div>
  );
};

export default DailyBoxReveal;
