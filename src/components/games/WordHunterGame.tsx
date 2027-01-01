import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Heart, Lightbulb, RotateCcw, Shuffle, Trash2, X } from 'lucide-react';
import gsap from 'gsap';
import { DrawSVGPlugin } from 'gsap/DrawSVGPlugin';

gsap.registerPlugin(DrawSVGPlugin);
import {
  WORD_HUNTER_WORDS,
  wordHunterLengthRange,
  wordHunterLevel,
  wordHunterSeconds,
  type WordHunterEntry,
} from '../../data/wordHunterWords';
import { claimGamePlay, playRefusalNote, startGameSession } from '../../lib/miniGamesServer';
import { awardGameStars, getGameProgress } from '../../lib/db';
import { playNotificationSound } from '../../lib/sound';
import { WordHunterLogo } from './GameLogos';
import { GameStartScreen, Odometer, Stamp, paperConfetti, prefersReducedMotion } from './shared';
import './games.css';
import { CosmoMascot } from '../mascot/CosmoMascot';

/**
 * «صياد الكلمات» — the game the section's paper-and-ink family was drawn from.
 *
 * A category hint, a shuffled row of letterpress tiles, and answer slots:
 * tap tiles to build the word before the bar drains. Three hearts; a wrong
 * full word or an empty bar costs one. Points grow with the word, the time
 * left and the streak; a hint stamps the first letter in for points. Every
 * five solved words is a level, and the words lengthen with it (the ladder
 * lives with the word bank).
 *
 * Payouts ride the two existing paths and both fail soft: stars and level
 * progress through the generic `award_game_stars` / `my_game_progress`
 * functions, coins and XP through `claim_mini_game_play`. Until the
 * word_hunter migration is applied by hand in Supabase, the claim comes back
 * refused and the game-over panel says so in the usual refusal-note words —
 * the run, the best score and the stars still land.
 *
 * A level game under the unlimited policy: playable and paying all the time,
 * so there is no allowance read, no attempts stat and no lockout here.
 */

export interface WordHunterGameProps {
  onClose?: () => void;
  onComplete?: (rewards: { coins: number; xp: number }) => void;
  userId?: string;
  className?: string;
}

const BEST_KEY = 'qs_word_hunter_best';
const HINT_COST = 30;
const MAX_HEARTS = 3;

interface Tile {
  id: number;
  letter: string;
}

function shuffled<T>(items: T[]): T[] {
  const copy = [...items];
  for (let i = copy.length - 1; i > 0; i -= 1) {
    const j = Math.floor(Math.random() * (i + 1));
    [copy[i], copy[j]] = [copy[j], copy[i]];
  }
  // A shuffle that hands back the solved word is not a puzzle.
  if (copy.length > 1 && copy.every((item, index) => item === items[index])) {
    [copy[0], copy[1]] = [copy[1], copy[0]];
  }
  return copy;
}

function readBest(): number {
  try {
    return Math.max(0, Number(window.localStorage.getItem(BEST_KEY)) || 0);
  } catch {
    return 0;
  }
}

type Phase = 'start' | 'playing' | 'over';

export const WordHunterGame: React.FC<WordHunterGameProps> = ({
  onClose,
  onComplete,
  userId = 'guest-player',
  className = '',
}) => {
  const [phase, setPhase] = useState<Phase>('start');
  const [entry, setEntry] = useState<WordHunterEntry | null>(null);
  const [tiles, setTiles] = useState<Tile[]>([]);
  /** Tile ids placed in the answer slots, in order; null is an empty slot. */
  const [slots, setSlots] = useState<Array<number | null>>([]);
  const [score, setScore] = useState(0);
  const [solved, setSolved] = useState(0);
  const [streak, setStreak] = useState(0);
  const [hearts, setHearts] = useState(MAX_HEARTS);
  const [timeLeft, setTimeLeft] = useState(0);
  const [timeTotal, setTimeTotal] = useState(1);
  const [shaking, setShaking] = useState(false);
  const [popping, setPopping] = useState(false);
  const [lastGain, setLastGain] = useState<number | null>(null);
  const [best, setBest] = useState<number>(() => (typeof window === 'undefined' ? 0 : readBest()));
  const [newRecord, setNewRecord] = useState(false);
  const [serverProgress, setServerProgress] = useState<{ clearedLevels: number; stars: number } | null>(null);
  const [rewardNote, setRewardNote] = useState<string | null>(null);
  const [earned, setEarned] = useState<{ coins: number; xp: number } | null>(null);
  const usedWords = useRef<Set<string>>(new Set());
  const tileSeq = useRef(0);
  const settledRef = useRef(false);
  /** True while a solved or wrong word is being shown; the bar must not bite then. */
  const busyRef = useRef(false);
  const squiggleRef = useRef<SVGPathElement>(null);
  const checkRef = useRef<SVGPathElement>(null);

  const level = wordHunterLevel(solved);
  const signedIn = Boolean(userId) && !String(userId).startsWith('guest');

  // What the account already holds, for the start screen. The read fails
  // soft: a guest, or a database without the migration yet, simply sees no
  // numbers rather than invented ones.
  useEffect(() => {
    let live = true;
    if (signedIn) {
      void getGameProgress('word_hunter').then((next) => {
        if (live) setServerProgress(next);
      }).catch(() => {});
    }
    return () => {
      live = false;
    };
  }, [signedIn]);

  const pickWord = useCallback((forSolved: number): WordHunterEntry => {
    const range = wordHunterLengthRange(wordHunterLevel(forSolved));
    let pool = WORD_HUNTER_WORDS.filter(
      (candidate) =>
        Array.from(candidate.word).length >= range.min
        && Array.from(candidate.word).length <= range.max
        && !usedWords.current.has(candidate.word),
    );
    if (pool.length === 0) {
      usedWords.current.clear();
      pool = WORD_HUNTER_WORDS.filter(
        (candidate) =>
          Array.from(candidate.word).length >= range.min
          && Array.from(candidate.word).length <= range.max,
      );
    }
    const next = pool[Math.floor(Math.random() * pool.length)];
    usedWords.current.add(next.word);
    return next;
  }, []);

  const dealWord = useCallback(
    (forSolved: number) => {
      const next = pickWord(forSolved);
      const letters = Array.from(next.word);
      tileSeq.current += 1;
      const base = tileSeq.current * 100;
      setEntry(next);
      setTiles(shuffled(letters.map((letter, index) => ({ id: base + index, letter }))));
      setSlots(letters.map(() => null));
      const seconds = wordHunterSeconds(wordHunterLevel(forSolved));
      setTimeTotal(seconds);
      setTimeLeft(seconds);
      setLastGain(null);
      busyRef.current = false;
    },
    [pickWord],
  );

  const startRun = useCallback(() => {
    usedWords.current.clear();
    settledRef.current = false;
    setScore(0);
    setSolved(0);
    setStreak(0);
    setHearts(MAX_HEARTS);
    setNewRecord(false);
    setRewardNote(null);
    setEarned(null);
    dealWord(0);
    setPhase('playing');
    void startGameSession('word_hunter');
  }, [dealWord]);

  const finishRun = useCallback(
    (finalScore: number, finalSolved: number) => {
      setPhase('over');
      const previousBest = readBest();
      const record = finalScore > previousBest && finalScore > 0;
      setNewRecord(record);
      if (record) {
        setBest(finalScore);
        try {
          window.localStorage.setItem(BEST_KEY, String(finalScore));
        } catch {
          /* the record still shows for this visit */
        }
      }
      paperConfetti(record ? 130 : 70);
      try {
        playNotificationSound('success');
      } catch {}
      if (settledRef.current) return;
      settledRef.current = true;

      // Coins and XP: the server decides, and until the migration is applied
      // it refuses with unknown_game — shown as a note, never a crash, and
      // the stars below are a separate path that still lands.
      void claimGamePlay('word_hunter', finalScore)
        .then((outcome) => {
          if (outcome.ok) {
            setEarned({ coins: outcome.coinsAwarded, xp: outcome.xpAwarded });
            setRewardNote(null);
            onComplete?.({ coins: outcome.coinsAwarded, xp: outcome.xpAwarded });
          } else if (outcome.reason === 'unknown_game') {
            setRewardNote('مكافأة العملات لسه بتتجهز على السيرفر، ونتيجتك ونجومك محفوظين.');
          } else {
            setRewardNote(playRefusalNote(outcome.reason));
          }
        })
        .catch(() => setRewardNote(playRefusalNote('unavailable')));

      // Stars for the shared bank, by how deep the hunt went.
      const stars = finalSolved >= 15 ? 3 : finalSolved >= 8 ? 2 : finalSolved >= 1 ? 1 : 0;
      if (stars > 0 && signedIn) {
        void awardGameStars('word_hunter', wordHunterLevel(finalSolved), stars).catch(() => {});
      }
    },
    [onComplete, signedIn],
  );

  const loseHeart = useCallback(
    (currentHearts: number, currentScore: number, currentSolved: number) => {
      const nextHearts = currentHearts - 1;
      setHearts(nextHearts);
      setStreak(0);
      try {
        playNotificationSound('tap');
      } catch {}
      if (nextHearts <= 0) {
        finishRun(currentScore, currentSolved);
      } else {
        dealWord(currentSolved);
      }
    },
    [dealWord, finishRun],
  );

  // The bar drains in tenth-second steps so it moves like a bar, not a clock.
  useEffect(() => {
    if (phase !== 'playing') return;
    const timer = window.setInterval(() => {
      setTimeLeft((current) => Math.max(0, Math.round((current - 0.1) * 10) / 10));
    }, 100);
    return () => window.clearInterval(timer);
  }, [phase, entry]);

  useEffect(() => {
    if (phase === 'playing' && timeLeft <= 0 && entry && !busyRef.current) {
      loseHeart(hearts, score, solved);
    }
    // Only the empty bar triggers this; hearts/score/solved are read as they stand.
  }, [timeLeft, phase]);

  // The category hint is underlined by a hand-drawn squiggle that draws
  // itself for each new word (GSAP DrawSVG, now free with the core package).
  useEffect(() => {
    if (!entry || !squiggleRef.current || prefersReducedMotion()) return;
    const tween = gsap.fromTo(
      squiggleRef.current,
      { drawSVG: '0%' },
      { drawSVG: '100%', duration: 0.55, ease: 'power2.out' },
    );
    return () => {
      tween.kill();
    };
  }, [entry]);

  // A caught word earns a checkmark that draws itself beside the gain.
  useEffect(() => {
    if (!popping || !checkRef.current || prefersReducedMotion()) return;
    const tween = gsap.fromTo(
      checkRef.current,
      { drawSVG: '0%' },
      { drawSVG: '100%', duration: 0.3, ease: 'power2.out' },
    );
    return () => {
      tween.kill();
    };
  }, [popping]);

  const placedLetters = useMemo(
    () =>
      slots.map((tileId) => {
        if (tileId === null) return '';
        return tiles.find((tile) => tile.id === tileId)?.letter ?? '';
      }),
    [slots, tiles],
  );

  const checkWord = useCallback(
    (nextSlots: Array<number | null>) => {
      if (!entry || nextSlots.some((slot) => slot === null)) return;
      const built = nextSlots
        .map((tileId) => tiles.find((tile) => tile.id === tileId)?.letter ?? '')
        .join('');
      busyRef.current = true;
      if (built === entry.word) {
        const multiplier = 1 + Math.min(2, Math.floor(streak / 3));
        const gain = (Array.from(entry.word).length * 10 + Math.ceil(timeLeft)) * multiplier;
        const nextScore = score + gain;
        const nextSolved = solved + 1;
        setScore(nextScore);
        setSolved(nextSolved);
        setStreak((current) => current + 1);
        setLastGain(gain);
        setPopping(true);
        window.setTimeout(() => setPopping(false), 280);
        try {
          playNotificationSound('chime');
        } catch {}
        window.setTimeout(() => dealWord(nextSolved), 420);
      } else {
        setShaking(true);
        window.setTimeout(() => setShaking(false), 340);
        window.setTimeout(() => loseHeart(hearts, score, solved), 360);
      }
    },
    [dealWord, entry, hearts, loseHeart, score, solved, streak, tiles, timeLeft],
  );

  const placeTile = (tile: Tile) => {
    if (phase !== 'playing' || busyRef.current || slots.includes(tile.id)) return;
    const emptyIndex = slots.indexOf(null);
    if (emptyIndex === -1) return;
    const nextSlots = [...slots];
    nextSlots[emptyIndex] = tile.id;
    setSlots(nextSlots);
    try {
      playNotificationSound('tap');
    } catch {}
    checkWord(nextSlots);
  };

  const liftSlot = (index: number) => {
    if (phase !== 'playing' || busyRef.current || slots[index] === null) return;
    const nextSlots = [...slots];
    nextSlots[index] = null;
    setSlots(nextSlots);
  };

  const clearSlots = () => {
    if (phase !== 'playing' || busyRef.current) return;
    setSlots(slots.map(() => null));
  };

  const shuffleTiles = () => {
    if (phase !== 'playing' || busyRef.current) return;
    const placed = new Set(slots.filter((slot): slot is number => slot !== null));
    const loose = shuffled(tiles.filter((tile) => !placed.has(tile.id)));
    let cursor = 0;
    setTiles(tiles.map((tile) => (placed.has(tile.id) ? tile : loose[cursor++])));
  };

  // The hint stamps the next wrong/empty slot's letter in for points,
  // every press — it used to stop after the first letter, so a second
  // press did nothing. The tile comes from the loose tiles first, then
  // from a wrong slot; a correctly placed tile is never stolen.
  const useHint = () => {
    if (phase !== 'playing' || busyRef.current || !entry) return;
    const letters = Array.from(entry.word);
    const slot = letters.findIndex((letter, index) => placedLetters[index] !== letter);
    if (slot < 0) return;
    const wanted = letters[slot];
    const placedIds = new Set(slots.filter((id): id is number => id !== null));
    let tile = tiles.find((candidate) => candidate.letter === wanted && !placedIds.has(candidate.id));
    if (!tile) {
      for (let index = 0; index < slots.length; index += 1) {
        if (index === slot || placedLetters[index] === letters[index]) continue;
        const candidate = tiles.find((item) => item.id === slots[index]);
        if (candidate && candidate.letter === wanted) {
          tile = candidate;
          break;
        }
      }
    }
    if (!tile) return;
    setScore((current) => Math.max(0, current - HINT_COST));
    const nextSlots = slots.map((id) => (id === tile.id ? null : id));
    nextSlots[slot] = tile.id;
    setSlots(nextSlots);
    checkWord(nextSlots);
  };

  const startStats = [
    ...(best > 0 ? [{ label: 'أفضل نتيجة', value: <Odometer value={best} /> }] : []),
    ...(serverProgress && serverProgress.clearedLevels > 0
      ? [{ label: 'أعلى مستوى', value: serverProgress.clearedLevels }]
      : []),
  ];

  return (
    <div
      dir="rtl"
      data-testid="word-hunter-game"
      className={`qs-games qs-paper relative mx-auto min-h-[580px] w-full max-w-2xl select-none overflow-hidden rounded-3xl p-5 md:p-7 ${className}`}
      style={{ border: '1px solid var(--qs-line-strong)', boxShadow: '4px 4px 0 var(--qs-shadow-hard)' }}
    >
      <div className="relative mb-4 flex items-center justify-between gap-3">
        <div className="flex items-center gap-3">
          <WordHunterLogo size={44} />
          <div>
            <h2 className="text-xl font-black leading-tight">صياد الكلمات</h2>
            <p className="text-xs font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              المستوى {level} · حللت {solved} كلمة
            </p>
          </div>
        </div>
        {onClose && (
          <button type="button" onClick={onClose} className="qs-btn-ghost" aria-label="إغلاق" title="إغلاق">
            <X className="h-5 w-5" />
          </button>
        )}
      </div>

      {/* Score, streak and hearts */}
      <div className="relative mb-4 grid grid-cols-3 gap-2">
        <div className="qs-stat px-3 py-2 text-center">
          <div className="qs-stat-label text-[11px] font-bold">النقاط</div>
          <div className="text-lg font-black">
            <Odometer value={score} />
          </div>
        </div>
        <div className="qs-stat px-3 py-2 text-center">
          <div className="qs-stat-label text-[11px] font-bold">سلسلة الصيد</div>
          <div className="text-lg font-black tabular-nums">×{1 + Math.min(2, Math.floor(streak / 3))}</div>
        </div>
        <div className="qs-stat px-3 py-2 text-center" aria-label={`القلوب المتبقية ${hearts}`}>
          <div className="qs-stat-label text-[11px] font-bold">القلوب</div>
          <div className="flex items-center justify-center gap-1 pt-0.5">
            {Array.from({ length: MAX_HEARTS }, (_, index) => (
              <Heart
                key={index}
                className={`qs-heart h-5 w-5 ${index < hearts ? '' : 'qs-heart-lost'}`}
                fill="currentColor"
                aria-hidden="true"
              />
            ))}
          </div>
        </div>
      </div>

      {streak >= 3 && (
        <div className="relative mb-4 flex items-center justify-center gap-2.5" aria-live="polite">
          <CosmoMascot state="streak" size={68} />
          <span className="text-sm font-black">
            سلسلة {streak} صح ورا بعض، النقاط ×{1 + Math.min(2, Math.floor(streak / 3))}
          </span>
        </div>
      )}

      {/* Timer bar */}
      <div className="qs-timer-track relative mb-5" role="timer" aria-label={`الوقت المتبقي ${Math.ceil(timeLeft)} ثانية`}>
        <div
          className={`qs-timer-fill ${timeLeft <= 5 ? 'qs-timer-low' : ''}`}
          style={{ transform: `scaleX(${timeTotal > 0 ? timeLeft / timeTotal : 0})` }}
        />
      </div>

      {entry && (
        <>
          <p className="relative mb-4 text-center text-[15px] font-bold">
            الكلمة من فئة{' '}
            <span className="relative inline-block font-black">
              {entry.category}
              <svg
                className="absolute -bottom-1 start-0 w-full"
                height="6"
                viewBox="0 0 100 6"
                preserveAspectRatio="none"
                aria-hidden="true"
              >
                <path
                  ref={squiggleRef}
                  d="M1 4 Q 12 1, 25 3.5 T 50 3.5 T 75 3.5 T 99 3"
                  fill="none"
                  stroke="var(--qs-brass)"
                  strokeWidth="2.4"
                  strokeLinecap="round"
                />
              </svg>
            </span>
            {lastGain !== null && (
              <span className="qs-pop ms-2 inline-flex items-center gap-1 font-black" style={{ color: 'var(--qs-success)' }}>
                <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true">
                  <path
                    ref={checkRef}
                    d="M4 12.5 L9.5 18 L20 6"
                    fill="none"
                    stroke="var(--qs-success)"
                    strokeWidth="3.2"
                    strokeLinecap="round"
                    strokeLinejoin="round"
                  />
                </svg>
                +{lastGain}
              </span>
            )}
          </p>

          {/* Answer slots */}
          <div
            className={`relative mb-5 flex flex-wrap items-center justify-center gap-2 ${shaking ? 'qs-shake' : ''} ${popping ? 'qs-pop' : ''}`}
            data-testid="wh-slots"
          >
            {slots.map((tileId, index) => (
              <button
                key={index}
                type="button"
                onClick={() => liftSlot(index)}
                data-testid={`wh-slot-${index}`}
                aria-label={tileId === null ? 'خانة فاضية' : `حرف ${placedLetters[index]}، اضغط للإرجاع`}
                className={`qs-slot flex h-14 w-12 items-center justify-center text-2xl font-black sm:h-16 sm:w-14 ${tileId !== null ? 'qs-slot-filled' : ''}`}
                style={shaking ? { borderColor: 'var(--qs-brick)', color: 'var(--qs-brick)' } : undefined}
              >
                {placedLetters[index]}
              </button>
            ))}
          </div>

          {/* Letter tiles */}
          <div className="relative mb-5 flex flex-wrap items-center justify-center gap-2" data-testid="wh-tiles">
            {tiles.map((tile, index) => {
              const used = slots.includes(tile.id);
              return (
                <button
                  key={tile.id}
                  type="button"
                  onClick={() => placeTile(tile)}
                  disabled={used}
                  data-testid={`wh-tile-${tile.letter}`}
                  aria-label={`حرف ${tile.letter}`}
                  className={`qs-tile qs-rise flex h-14 w-12 items-center justify-center text-2xl font-black sm:h-16 sm:w-14 ${used ? 'qs-tile-used' : ''}`}
                  style={{ '--qs-i': Math.min(index, 8) } as React.CSSProperties}
                >
                  {tile.letter}
                </button>
              );
            })}
          </div>

          {/* Tools: hint, shuffle, clear */}
          <div className="relative flex flex-wrap items-center justify-center gap-2">
            <button type="button" onClick={useHint} className="qs-btn-ghost" data-testid="wh-hint">
              <Lightbulb className="h-4 w-4" />
              تلميح حرف ({HINT_COST} نقطة)
            </button>
            <button type="button" onClick={shuffleTiles} className="qs-btn-ghost" data-testid="wh-shuffle">
              <Shuffle className="h-4 w-4" />
              خلط الحروف
            </button>
            <button type="button" onClick={clearSlots} className="qs-btn-ghost" data-testid="wh-clear">
              <Trash2 className="h-4 w-4" />
              مسح
            </button>
          </div>
        </>
      )}

      {phase === 'start' && (
        <GameStartScreen
          logo={<WordHunterLogo size={84} />}
          title="صياد الكلمات"
          howTo="رتب الحروف المبعثرة وكون الكلمة من فئتها قبل ما الوقت يخلص. عندك ثلاثة قلوب، والعب براحتك في أي وقت."
          stats={startStats}
          onStart={startRun}
          testId="wh-start"
        />
      )}

      {phase === 'over' && (
        <div className="qs-end-overlay" data-testid="wh-over">
          <div className="qs-end-panel w-full max-w-sm p-6 text-center">
            <div className="mb-2 flex justify-center">
              <CosmoMascot state={newRecord ? 'success' : score > 0 ? 'win' : 'lose'} size={140} className="qs-mascot-pop" />
            </div>
            {newRecord ? (
              <Stamp text="رقم قياسي جديد" />
            ) : (
              <Stamp text="انتهى الصيد" brass />
            )}
            <h3 className="mt-4 text-2xl font-black">نتيجتك</h3>
            <div className="mt-1 text-4xl font-black">
              <Odometer value={score} />
            </div>
            <p className="mt-2 text-sm font-semibold" style={{ color: 'var(--qs-ink-soft)' }}>
              حللت {solved} كلمة ووصلت للمستوى {level}
              {best > 0 ? ` · أفضل نتيجة ${best}` : ''}
            </p>
            {earned && (
              <div className="mt-4 grid grid-cols-2 gap-2">
                <div className="qs-stat px-3 py-2">
                  <div className="qs-stat-label text-[11px] font-bold">عملات</div>
                  <div className="text-lg font-black">
                    +<Odometer value={earned.coins} />
                  </div>
                </div>
                <div className="qs-stat px-3 py-2">
                  <div className="qs-stat-label text-[11px] font-bold">خبرة</div>
                  <div className="text-lg font-black">
                    +<Odometer value={earned.xp} />
                  </div>
                </div>
              </div>
            )}
            {rewardNote && (
              <p className="mt-3 text-[12px] font-bold" style={{ color: 'var(--qs-ink-soft)' }}>
                {rewardNote}
              </p>
            )}
            <button type="button" onClick={startRun} className="qs-btn-primary mt-5 w-full">
              <RotateCcw className="h-5 w-5" />
              العب مرة أخرى
            </button>
            {onClose && (
              <button type="button" onClick={onClose} className="qs-btn-ghost mt-2 w-full">
                العودة للردهة
              </button>
            )}
          </div>
        </div>
      )}
    </div>
  );
};

export default WordHunterGame;
