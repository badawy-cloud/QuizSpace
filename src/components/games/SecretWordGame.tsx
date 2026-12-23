import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import confetti from 'canvas-confetti';
import gsap from 'gsap';
import { Check, ChevronLeft, KeyRound, Lightbulb, Lock, RotateCcw, Star, Volume2, VolumeX, X } from 'lucide-react';
import { playNotificationSound } from '../../lib/sound';
import { matchSelection, type GridCell } from '../../lib/secretWordGrid';
import { dragPath, poolIndexAtCell, ribbonLine, type RibbonStroke } from '../../lib/secretWordSelection';
import { SECRET_WORD_STAGES, stageById, type SecretWordStage } from '../../lib/secretWordStages';
import { buildStageBoard, type StageBoard } from '../../lib/secretWordStageEngine';
import {
  adDue,
  ladderComplete,
  MAX_STARS_PER_STAGE,
  nextStageAfter,
  STAGE_COUNT,
  starsForAttempts,
  stageUnlocked,
} from '../../lib/secretWordRules';
import {
  clearSecretWordStage,
  cachedSecretWordProgress,
  prefetchSecretWordProgress,
  rememberSecretWordProgress,
  acknowledgeSecretWordAd,
  type SecretWordProgress,
  type StageClearOutcome,
} from '../../lib/secretWordProgress';
import { resolveAdProvider, showStageBreakAd } from '../../lib/ads/rewardedAd';
import { colorsForStage, ribbonForFoundRank, WORD_SURFACE, type WordColor, type WordTheme } from '../../lib/secretWordColors';
import { SURFACES, surfaceVars } from '../../lib/secretWordSurface';
import { useThemeOptional } from '../../context/ThemeContext';
import { SecretWordLogo } from './GameLogos';
import { GameStartScreen, Odometer, Stamp } from './shared';
import './games.css';

export interface SecretWordGameProps {
  onClose?: () => void;
  onComplete?: (rewards: { coins: number; xp: number }) => void;
  userId?: string;
  /** Opens one stage directly (a harness or a link). */
  levelIndex?: number;
  /** Kept for callers that used to open a dated level. The stages are fixed now. */
  initialDate?: string;
  /**
   * Forces a board, for a harness or a test. Left out, the game draws in the theme
   * it is mounted under, so the app's own switch reaches it and the arcade does not
   * have to pass anything.
   */
  theme?: WordTheme;
  /**
   * Forces a board, for a harness or a test, the way `theme` does. Left out, the
   * game draws the stage the ladder says is current.
   */
  stage?: SecretWordStage;
  className?: string;
}

type Phase = 'find' | 'secret' | 'done';

function documentIsDark(): boolean {
  return typeof document !== 'undefined' && document.documentElement.classList.contains('dark');
}

/**
 * Which board the game draws on.
 *
 * The app's theme is the source of truth, so whichever theme the game is mounted
 * under is the one it draws: the arcade passes nothing and the app's switch reaches
 * the board. An explicit `theme` prop still wins, for a harness or a test. Outside
 * the app, where there is no provider, the document's own `dark` class is read and
 * watched, so a board is never stuck on the wrong paper because a default won.
 */
function useBoardTheme(override?: WordTheme): WordTheme {
  const app = useThemeOptional();
  const [documentDark, setDocumentDark] = useState(documentIsDark);
  useEffect(() => {
    if (app || typeof MutationObserver === 'undefined') return;
    const observer = new MutationObserver(() => setDocumentDark(documentIsDark()));
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['class'] });
    return () => observer.disconnect();
  }, [app]);
  if (override) return override;
  if (app) return app.darkMode ? 'dark' : 'light';
  return documentDark ? 'dark' : 'light';
}

/** A stroke drawn on the board: the drag in progress, or a found word's highlighter. */
type Stroke = RibbonStroke;

/** Points one found word is worth, and what a hint takes off. */
const WORD_POINTS = 25;
const SECRET_BONUS = 150;
const HINT_COST = 20;

function scoreForRun(wordsFound: number, hintsUsed: number): number {
  return Math.max(0, wordsFound * WORD_POINTS + SECRET_BONUS - hintsUsed * HINT_COST);
}

/**
 * «كلمة السر» — the stage's words are hidden in a grid of letters.
 *
 * Drag across the board to find every word the stage asks for. The letters no
 * word uses are the password's, and only when the last word falls do the riddle
 * and the password's slots open. Stages are a ladder: the next one is locked
 * until this one is cleared, and the database checks that too.
 */
export const SecretWordGame: React.FC<SecretWordGameProps> = ({
  onClose,
  onComplete,
  userId,
  levelIndex,
  className = '',
  theme: themeOverride,
  stage: stageOverride,
}) => {
  const theme = useBoardTheme(themeOverride);
  const signedIn = Boolean(userId) && !String(userId).startsWith('guest');

  const [stageNumber, setStageNumber] = useState(() =>
    levelIndex !== undefined ? Math.min(STAGE_COUNT, Math.max(1, levelIndex + 1)) : 1,
  );
  const [progress, setProgress] = useState<SecretWordProgress | null>(() => cachedSecretWordProgress());
  /**
   * Where the ladder read stands. Until it answers, the card paints a skeleton: the
   * stage-1 fallback is a real puzzle with a real stage number, and showing it to a
   * member who is on stage 7 reads as their progress being wiped.
   */
  const [progressState, setProgressState] = useState<'loading' | 'ready' | 'failed'>(
    signedIn && levelIndex === undefined && !cachedSecretWordProgress() ? 'loading' : 'ready',
  );
  const [phase, setPhase] = useState<Phase>('find');
  const [found, setFound] = useState<string[]>([]);
  const [drag, setDrag] = useState<GridCell[] | null>(null);
  const [trail, setTrail] = useState<Stroke | null>(null);
  /** The highlighter under each found word, measured from the laid-out board. */
  const [ribbons, setRibbons] = useState<Array<Stroke & { key: string; color: string }>>([]);
  const [hinted, setHinted] = useState<GridCell[] | null>(null);
  const [hintsUsed, setHintsUsed] = useState(0);
  /** The word the last hint lit, so the next press moves to the following remaining word. */
  const lastHintedWord = useRef<string | null>(null);
  /** How many times the password was tried in the wrong order. */
  const [wrongAttempts, setWrongAttempts] = useState(0);
  const [slots, setSlots] = useState<Array<number | null>>([]);
  /** Slots the second hint filled. They hold the right letter and stay put. */
  const [revealedSlots, setRevealedSlots] = useState<number[]>([]);
  /** Which slots are in the wrong place after a try, or null before a try. */
  const [wrongSlots, setWrongSlots] = useState<number[] | null>(null);
  const [outcome, setOutcome] = useState<StageClearOutcome | null>(null);
  const [claiming, setClaiming] = useState(false);
  const [stagesOpen, setStagesOpen] = useState(false);
  // The start screen covers the board until «ابدأ اللعب»; the stage list
  // stays reachable from it, above the cover.
  const [started, setStarted] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const [adPlaying, setAdPlaying] = useState(false);
  const [runScore, setRunScore] = useState(0);
  /**
   * The header's sound pill. The sound module already reads this preference, so the
   * pill is a switch over something real rather than a decoration.
   */
  const [soundOn, setSoundOn] = useState(() => {
    if (typeof window === 'undefined') return true;
    try {
      return window.localStorage.getItem('quiz_sound_effects_muted') !== 'true';
    } catch {
      return true;
    }
  });
  const toggleSound = useCallback(() => {
    setSoundOn((current) => {
      const next = !current;
      try {
        window.localStorage.setItem('quiz_sound_effects_muted', next ? 'false' : 'true');
      } catch {
        /* storage unavailable, the pill still flips for this visit */
      }
      return next;
    });
  }, []);

  const stage: SecretWordStage = stageOverride ?? stageById(stageNumber) ?? SECRET_WORD_STAGES[0];
  const board: StageBoard = useMemo(() => buildStageBoard(stage), [stage]);
  // One colour per word, spread as far apart as the palette allows for this
  // stage's word count, resolved for the board the game is drawn on.
  const stageColors: WordColor[] = useMemo(
    () => colorsForStage(stage.id, board.words.length, theme),
    [stage.id, board.words.length, theme],
  );
  const surface = WORD_SURFACE[theme] ?? WORD_SURFACE.light;

  const gridRef = useRef<HTMLDivElement | null>(null);
  const boardRef = useRef<HTMLDivElement | null>(null);
  const startCell = useRef<GridCell | null>(null);
  const dragCells = useRef<GridCell[] | null>(null);
  const timers = useRef<Array<ReturnType<typeof setTimeout>>>([]);
  const finishedRef = useRef(false);

  const highestCleared = progress?.highestCleared ?? 0;

  // Where the member left off, read from the account on every open so the game
  // follows them to another device. A stage handed in by the caller wins.
  const aliveRef = useRef(true);
  useEffect(() => {
    aliveRef.current = true;
    return () => {
      aliveRef.current = false;
    };
  }, []);

  const loadProgress = useCallback(() => {
    if (!signedIn || levelIndex !== undefined) {
      setProgressState('ready');
      return;
    }
    // The ladder read does not depend on the profile: paint what this page already read,
    // and start (or join) the request straight away.
    const cached = cachedSecretWordProgress();
    if (cached) {
      setProgress(cached);
      setStageNumber((current) => (cached.highestCleared > 0 && current === 1 ? cached.nextStage : current));
      setProgressState('ready');
    } else {
      setProgressState('loading');
    }
    void prefetchSecretWordProgress().then((next) => {
      if (!aliveRef.current) return;
      if (!next) {
        // A read that failed is not a fresh ladder. Say so and offer the retry, unless the
        // page already knew the answer and only the refresh failed.
        if (!cached) setProgressState('failed');
        return;
      }
      setProgress(next);
      setStageNumber((current) => (next.highestCleared > 0 && current === 1 ? next.nextStage : current));
      setProgressState('ready');
    });
  }, [signedIn, levelIndex, userId]);

  useEffect(() => {
    loadProgress();
  }, [loadProgress]);

  // A new stage starts with an empty board and no riddle.
  useEffect(() => {
    finishedRef.current = false;
    timers.current.forEach(clearTimeout);
    timers.current = [];
    setPhase('find');
    setFound([]);
    setDrag(null);
    setTrail(null);
    setHinted(null);
    setHintsUsed(0);
    lastHintedWord.current = null;
    setWrongAttempts(0);
    setSlots(stage.password.split('').map(() => null));
    setRevealedSlots([]);
    setWrongSlots(null);
    setOutcome(null);
    setClaiming(false);
  }, [stage]);

  useEffect(() => () => timers.current.forEach(clearTimeout), []);

  // The payoff: the spare letters light up, then the slots and the tray arrive.
  useEffect(() => {
    if (phase !== 'secret') return;
    const root = boardRef.current;
    if (!root) return;
    const spares = Array.from(root.querySelectorAll<HTMLElement>('[data-leftover="true"]'));
    const slotNodes = Array.from(root.querySelectorAll<HTMLElement>('[data-slot]'));
    const tray = Array.from(root.querySelectorAll<HTMLElement>('[data-tray]'));
    try {
      const timeline = gsap.timeline();
      if (spares.length) {
        timeline.fromTo(
          spares,
          { scale: 1 },
          { scale: 1.14, duration: 0.18, stagger: 0.035, yoyo: true, repeat: 1, ease: 'power2.inOut' },
          0,
        );
      }
      if (slotNodes.length) {
        timeline.fromTo(
          slotNodes,
          { y: 14, opacity: 0 },
          { y: 0, opacity: 1, duration: 0.34, stagger: 0.05, ease: 'back.out(1.8)' },
          0.15,
        );
      }
      if (tray.length) {
        timeline.fromTo(
          tray,
          { scale: 0.7, opacity: 0, rotate: -6 },
          { scale: 1, opacity: 1, rotate: 0, duration: 0.3, stagger: 0.03, ease: 'back.out(2)' },
          0.3,
        );
      }
    } catch {
      // Motion is a nicety; the board is already correct without it.
    }
  }, [phase]);

  // A wrong arrangement shakes the slots so the miss is felt, not just read.
  useEffect(() => {
    if (!wrongSlots || wrongSlots.length === 0) return;
    const slotsRow = boardRef.current?.querySelector<HTMLElement>('[data-testid="sw-slots"]');
    if (!slotsRow) return;
    try {
      gsap.fromTo(slotsRow, { x: 0 }, { x: 6, duration: 0.07, repeat: 3, yoyo: true, clearProps: 'x' });
    } catch {
      // Motion only.
    }
  }, [wrongSlots]);

  const toast = useCallback((message: string) => {
    setNote(message);
    timers.current.push(setTimeout(() => setNote(null), 2400));
  }, []);

  /** The cell under a pointer, from the grid's own cells. */
  const cellFromPoint = (x: number, y: number): GridCell | null => {
    const element = document.elementFromPoint(x, y) as HTMLElement | null;
    const node = element?.closest<HTMLElement>('[data-cell]');
    if (!node) return null;
    const [row, col] = (node.dataset.cell ?? '').split('-').map(Number);
    if (!Number.isFinite(row) || !Number.isFinite(col)) return null;
    return { row, col };
  };

  const cellPoint = (cell: GridCell): { x: number; y: number; size: number } | null => {
    const grid = gridRef.current;
    const node = grid?.querySelector<HTMLElement>(`[data-cell="${cell.row}-${cell.col}"]`);
    if (!grid || !node) return null;
    const gridBox = grid.getBoundingClientRect();
    const cellBox = node.getBoundingClientRect();
    return {
      x: cellBox.left - gridBox.left + cellBox.width / 2,
      y: cellBox.top - gridBox.top + cellBox.height / 2,
      size: cellBox.width,
    };
  };

  // A found word is marked with a highlighter stroke between its two end cells,
  // drawn under the letters the way a marker goes on the paper first. Its
  // geometry comes from the laid-out board, so it is measured again whenever the
  // board is resized or the phone turns.
  useLayoutEffect(() => {
    const grid = gridRef.current;
    if (!grid) return;
    const measure = () => {
      const lines: Array<Stroke & { key: string; color: string }> = [];
      found.forEach((word) => {
        const index = board.words.findIndex((entry) => entry.word === word);
        const placed = board.words[index];
        if (!placed || placed.cells.length < 2) return;
        const from = cellPoint(placed.cells[0]);
        const to = cellPoint(placed.cells[placed.cells.length - 1]);
        if (!from || !to) return;
        // His ribbons cycle in the order the words are found, not in board order.
        const color = ribbonForFoundRank(found.indexOf(word), theme);
        lines.push({ key: word, color: color.stroke, ...ribbonLine(from, to, from.size) });
      });
      setRibbons(lines);
    };
    measure();
    const observer = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(measure);
    observer?.observe(grid);
    window.addEventListener('resize', measure);
    return () => {
      observer?.disconnect();
      window.removeEventListener('resize', measure);
    };
  }, [found, board, stageColors]);

  const finishStage = useCallback(
    (didSolve: boolean) => {
      if (finishedRef.current) return;
      finishedRef.current = true;
      const score = scoreForRun(found.length, hintsUsed);
      const stars = starsForAttempts(hintsUsed, wrongAttempts);
      setRunScore(score);
      setPhase('done');

      if (didSolve) {
        try {
          playNotificationSound('success');
          confetti({
            particleCount: 120,
            spread: 82,
            origin: { y: 0.62 },
            colors: ['#F7F0DF', '#C9A24B', '#A87F33', '#B3402A', '#123B2F'],
          });
        } catch {
          // Sound and confetti are extra; the clear still counts.
        }
      }

      if (!signedIn) {
        setOutcome(null);
        return;
      }

      setClaiming(true);
      void clearSecretWordStage(stageNumber, score, hintsUsed, wrongAttempts).then(async (result) => {
        setClaiming(false);
        setOutcome(result);
        if (result.progress) {
          setProgress(result.progress);
          rememberSecretWordProgress(result.progress);
        }
        if (result.ok) onComplete?.({ coins: result.coinsAwarded, xp: result.xpAwarded });
        if (!result.ok) {
          toast(result.reason === 'locked' ? 'المرحلة دي مقفولة. خلّص اللي قبلها الأول.' : 'مش قادرين نحفظ المرحلة دلوقتي.');
          return;
        }
        // Every few cleared stages an ad plays, then play carries on. With no
        // provider installed this is skipped entirely and nothing waits.
        const provider = resolveAdProvider();
        const since = result.progress?.stagesSinceAd ?? 0;
        if (provider.isConfigured() && adDue(since)) {
          setAdPlaying(true);
          await showStageBreakAd(provider);
          const next = await acknowledgeSecretWordAd(result.progress?.highestCleared ?? stageNumber);
          if (next) setProgress(next);
          setAdPlaying(false);
        }
      });
    },
    [found.length, hintsUsed, onComplete, signedIn, stageNumber, toast, wrongAttempts],
  );

  const commitSelection = useCallback(
    (cells: GridCell[]) => {
      if (phase !== 'find') return;
      const match = matchSelection(cells, board.grid, board.words, found);
      if (!match) return;
      const next = [...found, match.word];
      setFound(next);
      try {
        playNotificationSound('success');
      } catch {}
      if (next.length === board.words.length) {
        timers.current.push(setTimeout(() => setPhase('secret'), 620));
      }
    },
    [board, found, phase],
  );

  const beginDrag = (event: React.PointerEvent<HTMLDivElement>) => {
    if (phase === 'done') return;
    const cell = cellFromPoint(event.clientX, event.clientY);
    if (!cell) return;
    event.currentTarget.setPointerCapture?.(event.pointerId);
    // The hint stays lit until the player starts their next drag.
    setHinted(null);
    startCell.current = cell;
    dragCells.current = [cell];
    setDrag([cell]);
    const point = cellPoint(cell);
    setTrail(
      point
        ? { x1: point.x, y1: point.y, x2: point.x, y2: point.y, width: Math.max(20, point.size * 0.72) }
        : null,
    );
    try {
      playNotificationSound('tap');
    } catch {}
  };

  const moveDrag = (event: React.PointerEvent<HTMLDivElement>) => {
    const start = startCell.current;
    if (!start) return;
    const cell = cellFromPoint(event.clientX, event.clientY);
    if (!cell) return;
    // The path follows the finger's lean rather than demanding a perfect line,
    // and it is rebuilt from the start cell on every move, so a drag that turns
    // back leaves no cells behind.
    const path = dragPath(start, cell, stage.size);
    dragCells.current = path;
    setDrag(path);
    const from = cellPoint(start);
    const to = cellPoint(cell);
    if (from && to) {
      setTrail({ x1: from.x, y1: from.y, x2: to.x, y2: to.y, width: Math.max(20, from.size * 0.72) });
    }
  };

  const endDrag = () => {
    const start = startCell.current;
    const selection = dragCells.current;
    startCell.current = null;
    dragCells.current = null;
    setDrag(null);
    setTrail(null);
    if (!start || !selection) return;
    // One cell is not a selection. On the board it means one letter of the
    // password, and only once every word is found: tapping a leftover letter
    // puts it in the next empty slot.
    if (selection.length === 1) {
      if (phase === 'secret') {
        const index = poolIndexAtCell(board.leftovers, selection[0]);
        if (index !== null) placeLetter(index);
      }
      return;
    }
    commitSelection(selection);
  };

  const isSelected = (row: number, col: number) => Boolean(drag?.some((cell) => cell.row === row && cell.col === col));
  const isHinted = (row: number, col: number) => Boolean(hinted?.some((cell) => cell.row === row && cell.col === col));
  const isLeftover = (row: number, col: number) => board.leftovers.some((cell) => cell.row === row && cell.col === col);

  const handleHint = () => {
    if (phase !== 'find') return;
    // Every press lights the next remaining word; always lighting the
    // first one made repeat presses look dead while still charging.
    const remaining = board.words.filter((entry) => !found.includes(entry.word));
    if (remaining.length === 0) return;
    const lastIndex = remaining.findIndex((entry) => entry.word === lastHintedWord.current);
    const pick = remaining[(lastIndex + 1) % remaining.length];
    lastHintedWord.current = pick.word;
    setHintsUsed((count) => count + 1);
    setHinted(pick.cells);
    try {
      playNotificationSound('chime');
    } catch {}
  };

  const usedPool = slots.filter((index): index is number => index !== null);

  /**
   * The second hint: his «كشف حرف من السر». It fills one slot with the letter that
   * belongs there and locks it, and it never fills the last one, so the answer is
   * still the player's to finish. It costs what the first hint costs.
   */
  const canRevealLetter =
    phase === 'secret' && revealedSlots.length < Math.max(0, stage.password.length - 1);

  const revealSecretLetter = () => {
    if (!canRevealLetter) return;
    let target = -1;
    for (let at = 0; at < stage.password.length; at += 1) {
      if (revealedSlots.includes(at)) continue;
      const held = slots[at];
      if (held === null || board.pool[held] !== stage.password[at]) {
        target = at;
        break;
      }
    }
    if (target < 0) return;
    let poolIndex = board.pool.findIndex(
      (letter, at) => letter === stage.password[target] && !usedPool.includes(at),
    );
    const next = [...slots];
    if (poolIndex < 0) {
      // The letter the hint needs is already placed, in a wrong slot: take
      // it from there (never from a revealed slot) instead of leaving the
      // hint button dead on every press.
      for (let at = 0; at < next.length; at += 1) {
        if (at === target || revealedSlots.includes(at)) continue;
        const held = next[at];
        if (held !== null && board.pool[held] === stage.password[target]
          && board.pool[held] !== stage.password[at]) {
          poolIndex = held;
          next[at] = null;
          break;
        }
      }
    }
    if (poolIndex < 0) return;
    next[target] = poolIndex;
    setSlots(next);
    setRevealedSlots((previous) => [...previous, target]);
    setHintsUsed((count) => count + 1);
    setWrongSlots((previous) => (previous === null ? null : marksFor(next)));
    try {
      playNotificationSound('chime');
    } catch {}
  };

  /** Which filled slots hold the wrong letter for their place. */
  const marksFor = (next: Array<number | null>): number[] =>
    next
      .map((poolIndex, at) => (poolIndex !== null && board.pool[poolIndex] !== stage.password[at] ? at : -1))
      .filter((at) => at >= 0);

  const placeLetter = (index: number) => {
    if (phase !== 'secret' || usedPool.includes(index)) return;
    const slot = slots.findIndex((value) => value === null);
    if (slot < 0) return;
    const next = [...slots];
    next[slot] = index;
    setSlots(next);
    // After a wrong try the marks follow the letters as they move, so a slot that
    // now holds the right letter turns green before the answer is complete.
    setWrongSlots((previous) => (previous === null ? null : marksFor(next)));
    try {
      playNotificationSound('tap');
    } catch {}

    if (!next.every((value) => value !== null)) return;

    // The answer checks itself once the last slot fills, and it is forgiving: a
    // wrong arrangement shakes, marks which letters are in the wrong place, and
    // leaves every letter where it is so the player can move one. It costs
    // nothing and it never ends the stage.
    const spelled = next.map((poolIndex) => board.pool[poolIndex as number]).join('');
    if (spelled === stage.password) {
      setWrongSlots(null);
      finishStage(true);
      return;
    }
    setWrongAttempts((count) => count + 1);
    setWrongSlots(marksFor(next));
    try {
      playNotificationSound('delete');
    } catch {}
  };

  /**
   * Takes one letter out. Only that letter leaves: the letters after it slide one
   * slot toward the end and keep their order, so fixing a swap in the middle does
   * not mean retyping the tail. The marks follow the letters as they move.
   */
  const takeBack = (slot: number) => {
    // A letter the second hint put there is the answer's, not the player's.
    if (revealedSlots.includes(slot)) return;
    if (phase !== 'secret') return;
    setSlots((current) => {
      const next = [...current];
      next.splice(slot, 1);
      next.push(null);
      setWrongSlots((previous) => (previous === null ? null : marksFor(next)));
      return next;
    });
    // The letters after the removed one slide a slot earlier, so the
    // hint's locked slots slide with them — otherwise the lock lands on
    // the wrong letter and the revealed one becomes removable.
    setRevealedSlots((previous) => previous.map((at) => (at > slot ? at - 1 : at)));
  };

  const openStage = (id: number) => {
    if (!stageUnlocked(id, highestCleared)) {
      toast('المرحلة دي مقفولة. خلّص اللي قبلها الأول.');
      return;
    }
    setStagesOpen(false);
    setStageNumber(id);
  };

  const nextStage = nextStageAfter(Math.max(highestCleared, stageNumber));
  const atLadderEnd = ladderComplete(Math.max(highestCleared, stageNumber));
  const clearedCount = progress?.cleared.length ?? (stageNumber > 1 ? stageNumber - 1 : 0);
  const remaining = board.words.length - found.length;
  const progressRatio = board.words.length ? found.length / board.words.length : 0;
  const accent = stage.accent;

  return (
    <div
      ref={boardRef}
      dir="rtl"
      data-testid="secret-word-game"
      data-stage={stage.id}
      data-theme={theme}
      className={`qs-games relative mx-auto w-full max-w-3xl overflow-hidden rounded-[26px] bg-[var(--sw-canvas)] text-[var(--sw-text)] ${className}`}
      style={{
        ...surfaceVars(theme),
        fontFamily: "'IBM Plex Sans Arabic', 'Cairo', sans-serif",
        boxShadow: '0 8px 22px rgba(3, 23, 23, 0.28)',
      }}
    >
      <div
        className="pointer-events-none absolute inset-x-0 top-0 h-40"
        style={{ background: `radial-gradient(120% 90% at 88% -30%, ${accent}22, rgba(243,246,244,0) 70%)` }}
      />

      <div className="relative px-4 pb-4 pt-4">
        <div
          className="rounded-[20px] border border-[var(--sw-border)] bg-[var(--sw-card)] p-[14px]"
          style={{ boxShadow: 'var(--sw-shadow-card)' }}
          data-testid="sw-header-card"
        >
          <div className="flex items-center gap-2">
            {onClose && (
              <button
                type="button"
                onClick={onClose}
                aria-label="رجوع للردهة"
                data-testid="sw-back"
                className="hidden h-9 w-9 shrink-0 items-center justify-center rounded-xl border border-[var(--sw-border)] bg-[var(--sw-card)] text-[var(--sw-muted)] transition-colors hover:border-[var(--sw-edge)] min-[460px]:flex"
              >
                <ChevronLeft className="h-4 w-4 rotate-180" strokeWidth={2.6} />
              </button>
            )}
            <SecretWordLogo size={44} />
            <div className="min-w-0 flex-1">
              <h2
                className="truncate text-[20px] font-extrabold leading-tight"
                style={{ fontFamily: "'Baloo Bhaijaan 2', 'IBM Plex Sans Arabic', sans-serif" }}
              >
                كلمة السر
              </h2>
              <p className="text-[12.5px] font-semibold leading-tight text-[var(--sw-muted)]" data-testid="sw-stage-line">
                {progressState === 'ready' ? (
                  <>
                    المرحلة {stage.id} من {STAGE_COUNT}
                    <span className="mx-1 text-[var(--sw-edge)]">·</span>
                    خلّصت {clearedCount}
                  </>
                ) : (
                  <span
                    data-testid="sw-stage-line-pending"
                    aria-label="بنجهّز مرحلتك"
                    className="inline-block h-[13px] w-28 animate-pulse rounded-[4px] bg-[var(--sw-border)] align-middle"
                  />
                )}
              </p>
            </div>
            <div className="flex shrink-0 flex-wrap items-center justify-end gap-1.5">
              {hintsUsed > 0 && (
                <span
                  data-testid="sw-hint-count"
                  title="المساعدات المستخدمة"
                  className="inline-flex items-center gap-[5px] rounded-[12px] border px-[11px] py-[6px] text-[13.6px] font-bold"
                  style={{
                    background: 'var(--sw-ochre-tint)',
                    borderColor: 'var(--sw-ochre-border)',
                    color: 'var(--sw-ochre-text)',
                  }}
                >
                  <Lightbulb className="h-[15px] w-[15px]" strokeWidth={2.4} aria-hidden="true" />
                  {hintsUsed}
                </span>
              )}
              <button
                type="button"
                onClick={() => setStagesOpen(true)}
                data-testid="sw-stages"
                className="flex h-[34px] items-center gap-[6px] rounded-[12px] border border-[var(--sw-border)] bg-[var(--sw-canvas)] px-3 py-[7px] text-[13.6px] font-semibold text-[var(--sw-text)] transition-colors hover:border-[var(--sw-edge)]"
              >
                <span className="grid grid-cols-2 gap-0.5" aria-hidden="true">
                  <span className="h-1.5 w-1.5 rounded-[2px] bg-[var(--sw-muted)]" />
                  <span className="h-1.5 w-1.5 rounded-[2px] bg-[var(--sw-muted)]" />
                  <span className="h-1.5 w-1.5 rounded-[2px] bg-[var(--sw-muted)]" />
                  <span className="h-1.5 w-1.5 rounded-[2px] bg-[var(--sw-muted)]" />
                </span>
                <span>المراحل</span>
              </button>
              <button
                type="button"
                onClick={toggleSound}
                data-testid="sw-sound"
                aria-pressed={soundOn}
                aria-label={soundOn ? 'تبديل الصوت: الصوت شغال' : 'تبديل الصوت: صامت'}
                title={soundOn ? 'الصوت شغال' : 'صامت'}
                className="flex h-[34px] w-[34px] items-center justify-center rounded-[12px] border border-[var(--sw-border)] bg-[var(--sw-canvas)] text-[var(--sw-text)] transition-colors hover:border-[var(--sw-edge)]"
              >
                {soundOn ? (
                  <Volume2 className="h-4 w-4 text-[var(--sw-muted)]" strokeWidth={2.2} />
                ) : (
                  <VolumeX className="h-4 w-4 text-[var(--sw-muted)]" strokeWidth={2.2} />
                )}
              </button>
            </div>
          </div>
        </div>

        {progressState !== 'ready' && (
          <div className="mt-3" data-testid={progressState === 'loading' ? 'sw-ladder-loading' : 'sw-ladder-failed'}>
            {progressState === 'loading' ? (
              <section
                aria-busy="true"
                aria-label="بنجهّز مرحلتك"
                className="rounded-2xl border border-[var(--sw-border)] bg-[var(--sw-card)] p-3"
              >
                <div className="mb-3 flex items-center justify-between gap-2">
                  <span className="h-[18px] w-28 animate-pulse rounded-[5px] bg-[var(--sw-border)]" />
                  <span className="h-[18px] w-16 animate-pulse rounded-full bg-[var(--sw-border)]" />
                </div>
                <div className="grid grid-cols-6 gap-1" aria-hidden="true">
                  {Array.from({ length: 36 }, (_, index) => (
                    <span key={index} className="aspect-square animate-pulse rounded-[6px] bg-[var(--sw-canvas)]" />
                  ))}
                </div>
                <div className="mt-3 grid grid-cols-2 gap-2" aria-hidden="true">
                  <span className="h-[41px] animate-pulse rounded-[12px] bg-[var(--sw-canvas)]" />
                  <span className="h-[41px] animate-pulse rounded-[12px] bg-[var(--sw-canvas)]" />
                </div>
              </section>
            ) : (
              <section className="rounded-2xl border border-[var(--sw-border)] bg-[var(--sw-card)] p-4 text-center">
                <p className="text-[14px] font-bold text-[var(--sw-text)]" data-testid="sw-ladder-failed-text">
                  مقدرناش نقرا تقدمك في المراحل دلوقتي
                </p>
                <p className="mt-1 text-[12px] font-semibold text-[var(--sw-muted)]">
                  تقدمك محفوظ في حسابك، جرّب تقراها تاني.
                </p>
                <button
                  type="button"
                  onClick={loadProgress}
                  data-testid="sw-ladder-retry"
                  className="mt-3 rounded-[12px] border border-[var(--sw-border)] bg-[var(--sw-canvas)] px-4 py-2 text-[13px] font-bold text-[var(--sw-text)] transition-colors hover:border-[var(--sw-edge)]"
                >
                  جرّب تاني
                </button>
              </section>
            )}
          </div>
        )}

        <div
          className={`mt-3 grid gap-3 sm:grid-cols-[minmax(0,1.05fr)_minmax(0,0.95fr)] ${progressState === 'ready' ? '' : 'hidden'}`}
          aria-hidden={progressState === 'ready' ? undefined : true}
          data-testid="sw-ladder-body"
        >
          <section className="rounded-2xl border border-[var(--sw-border)] bg-[var(--sw-card)] p-3 shadow-[0_1px_2px_rgba(20,36,29,0.04)]">
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2" data-testid="sw-board-head">
          <h3
            className="text-[18.4px] font-extrabold leading-tight"
            style={{ fontFamily: "'Baloo Bhaijaan 2', 'IBM Plex Sans Arabic', sans-serif" }}
          >
            {stage.title}
          </h3>
          <div className="flex flex-wrap items-center justify-end gap-1">
            <span
              data-testid="sw-type-pill"
              className="rounded-full px-2 py-[3px] text-[11.8px] font-bold"
              style={{ background: `${accent}1F`, color: accent }}
            >
              {stage.type}
            </span>
            <span
              data-testid="sw-difficulty-pill"
              className="rounded-full px-2 py-[3px] text-[11.8px] font-bold"
              style={{ background: `${accent}1F`, color: accent }}
            >
              {stage.difficulty}
            </span>
            <span
              data-testid="sw-count-pill"
              className="rounded-full px-2 py-[3px] text-[11.8px] font-bold tabular-nums"
              style={{ background: `${accent}1F`, color: accent }}
            >
              {found.length} من {board.words.length} كلمات
            </span>
          </div>
        </div>

        <div className="mt-2 h-1.5 overflow-hidden rounded-full bg-[var(--sw-track)]">
          <div
            className="h-full rounded-full transition-[width] duration-300"
            style={{ width: `${Math.round(progressRatio * 100)}%`, background: accent }}
            data-testid="sw-progress-bar"
          />
        </div>

            <div
              ref={gridRef}
              data-testid="sw-grid"
              onPointerDown={beginDrag}
              onPointerMove={moveDrag}
              onPointerUp={endDrag}
              onPointerCancel={endDrag}
              className="relative mx-auto grid w-full touch-none select-none overflow-hidden rounded-2xl border-[1.5px] border-[var(--sw-sheet-edge)]"
              style={{
                direction: 'rtl',
                gridTemplateColumns: `repeat(${stage.size}, minmax(0, 1fr))`,
                background: surface.board,
                color: surface.letter,
                boxShadow: SURFACES[theme].sheetShadow,
              }}
            >
              <svg
                className="pointer-events-none absolute inset-0 z-0 h-full w-full"
                aria-hidden="true"
                data-testid="sw-strokes"
              >
                {ribbons.map((line) => (
                  <line
                    key={line.key}
                    data-testid={`sw-ribbon-${line.key}`}
                    x1={line.x1}
                    y1={line.y1}
                    x2={line.x2}
                    y2={line.y2}
                    stroke={line.color}
                    strokeWidth={line.width}
                    strokeLinecap="round"
                  />
                ))}
                {trail && (
                  <line
                    data-testid="sw-trail"
                    x1={trail.x1}
                    y1={trail.y1}
                    x2={trail.x2}
                    y2={trail.y2}
                    stroke={accent}
                    strokeOpacity="0.32"
                    strokeWidth={trail.width}
                    strokeLinecap="round"
                  />
                )}
              </svg>
              {board.grid.map((row, rowIndex) =>
                row.map((letter, colIndex) => {
                  const selected = isSelected(rowIndex, colIndex);
                  const hintedHere = phase === 'find' && isHinted(rowIndex, colIndex);
                  const hintOn = phase === 'find' && Boolean(hinted && hinted.length > 0);
                  const spare = phase === 'secret' && isLeftover(rowIndex, colIndex);
                  return (
                    <div
                      key={`${rowIndex}-${colIndex}`}
                      data-cell={`${rowIndex}-${colIndex}`}
                      data-testid={`sw-cell-${rowIndex}-${colIndex}`}
                      data-leftover={spare ? 'true' : undefined}
                      data-selecting={selected ? 'true' : undefined}
                      data-hinted={hintedHere ? 'true' : undefined}
                      data-dimmed={hintOn && !hintedHere ? 'true' : undefined}
                      className={`relative z-[1] flex aspect-square items-center justify-center text-[clamp(17.92px,3.5vw,24.32px)] font-bold transition-[transform,opacity,background-color] duration-150 ${
                        selected
                          ? 'scale-[1.08] text-[var(--sw-accent)]'
                          : spare
                            ? 'animate-pulse bg-[var(--sw-spare-bg)] text-[var(--sw-spare-text)]'
                            : ''
                      } ${hintedHere ? 'scale-[1.06]' : ''} ${hintOn && !hintedHere ? 'opacity-35' : ''}`}
                      style={{
                        boxShadow: spare
                          ? 'inset 0 0 0 1.5px var(--sw-spare-text)'
                          : hintedHere
                            ? 'inset 0 0 0 2px var(--sw-ochre-border)'
                            : 'inset 0 0 0 0.5px var(--sw-hairline)',
                        background: hintedHere ? 'var(--sw-ochre-tint)' : undefined,
                        color: hintedHere ? 'var(--sw-ochre-text)' : undefined,
                      }}
                    >
                      {letter}
                    </div>
                  );
                }),
              )}
            </div>

            <div className="mt-2 flex min-h-[24px] items-center justify-center gap-1.5 text-[12px] font-bold" data-testid="sw-live">
              {drag && drag.length > 0 ? (
                <span
                  className="rounded-full border px-3 py-0.5"
                  style={{ borderColor: `${accent}44`, background: `${accent}10`, color: accent }}
                >
                  {drag.map((cell) => board.grid[cell.row][cell.col]).join('')}
                </span>
              ) : (
                <span
                  data-testid="sw-caption"
                  className="flex h-8 max-w-full items-center justify-center truncate rounded-full border px-2.5 text-[15.2px] font-bold"
                  style={{
                    background: `${accent}1F`,
                    borderColor: 'var(--sw-accent-wash-border-strong)',
                    color: accent,
                  }}
                >
                  {phase === 'find' ? 'اسحب على حروف الكلمة' : 'اضغط على الحروف المضيئة لتكوين كلمة السر'}
                </span>
              )}
            </div>
          </section>

          <div className="flex flex-col gap-3">
            <section className="rounded-2xl border border-[var(--sw-border)] bg-[var(--sw-card)] p-3">
              <div className="mb-2 flex items-center justify-between">
                <span className="text-[14px] font-bold" style={{ color: accent }}>
                  الكلمات المطلوبة
                </span>
                <span className="text-[13px] font-bold" style={{ color: accent }}>
                  {remaining === 0 ? 'خلصت الكلمات' : `فاضل ${remaining}`}
                </span>
              </div>
              <div className="flex flex-wrap gap-1.5" data-testid="sw-words">
                {board.words.map((entry, index) => {
                  const done = found.includes(entry.word);
                  const color = ribbonForFoundRank(Math.max(0, found.indexOf(entry.word)), theme);
                  return (
                    <span
                      key={entry.word}
                      data-testid={`sw-word-${index}`}
                      data-found={done ? 'true' : 'false'}
                      className={`rounded-[10px] border px-[12px] py-[6px] text-[14.4px] font-semibold transition-colors ${
                        done ? 'line-through' : 'border-[var(--sw-hairline)] bg-[var(--sw-canvas)] text-[var(--sw-text)]'
                      }`}
                      style={done ? { background: color.chip, borderColor: color.line, color: color.line } : undefined}
                    >
                      {entry.word}
                    </span>
                  );
                })}
              </div>

              <div className="my-2.5 h-px bg-[var(--sw-border)]" />

              <div className="grid grid-cols-2 gap-2">
                <button
                  type="button"
                  onClick={handleHint}
                  disabled={phase !== 'find' || remaining === 0}
                  data-testid="sw-hint"
                  className="flex items-center justify-center gap-0.5 rounded-[12px] border border-[var(--sw-border)] bg-[var(--sw-canvas)] px-1.5 py-2.5 text-[12.6px] font-semibold text-[var(--sw-text)] transition-colors hover:border-[var(--sw-edge)] hover:bg-[var(--sw-accent-wash)] disabled:text-[var(--sw-faint)] disabled:opacity-60"
                >
                  <Lightbulb className="h-[15px] w-[15px] shrink-0" strokeWidth={2.4} />
                  <span className="truncate">كشف كلمة</span>
                  <span className="font-mono text-[9.5px] text-[var(--sw-faint)]">−{HINT_COST}</span>
                </button>
                <button
                  type="button"
                  onClick={revealSecretLetter}
                  disabled={!canRevealLetter}
                  data-testid="sw-hint-letter"
                  className="flex items-center justify-center gap-0.5 rounded-[12px] border border-[var(--sw-border)] bg-[var(--sw-canvas)] px-1.5 py-2.5 text-[12.6px] font-semibold text-[var(--sw-text)] transition-colors hover:border-[var(--sw-edge)] hover:bg-[var(--sw-accent-wash)] disabled:text-[var(--sw-faint)] disabled:opacity-60"
                >
                  <KeyRound className="h-[15px] w-[15px] shrink-0" strokeWidth={2.4} />
                  <span className="whitespace-nowrap" aria-label="كشف حرف من السر">
                    كشف حرف<span className="hidden md:inline"> من السر</span>
                  </span>
                  <span className="font-mono text-[9.5px] text-[var(--sw-faint)]">−{HINT_COST}</span>
                </button>
              </div>
            </section>

            <section
              className="rounded-[20px] border-[1.5px] p-3.5 transition-colors"
              data-testid="sw-password-card"
              data-active={phase === 'secret' ? 'true' : 'false'}
              style={{
                borderColor: phase === 'secret' ? 'var(--sw-ochre-border)' : 'var(--sw-border)',
                background:
                  phase === 'secret'
                    ? 'linear-gradient(180deg, var(--sw-clue-from) 0%, var(--sw-clue-to) 100%)'
                    : 'var(--sw-card)',
                boxShadow: 'var(--sw-shadow-card)',
              }}
            >
              <div className="flex items-start gap-2">
                <span
                  className="flex h-[42px] w-[42px] shrink-0 items-center justify-center rounded-[13px] border border-[var(--sw-ochre-border)] bg-[var(--sw-ochre-tint)] text-[var(--sw-ochre-text)]"
                  aria-hidden="true"
                >
                  <KeyRound className="h-5 w-5" strokeWidth={2.2} />
                </span>
                <div className="min-w-0 flex-1">
                  <p className="line-clamp-2 text-[14.7px] font-semibold leading-snug" data-testid="sw-riddle">
                    {phase === 'secret' ? stage.clue : 'الفزورة هتظهر لما تجمع كل الكلمات'}
                  </p>
                  <p className="mt-0.5 truncate text-[12.5px] font-semibold text-[var(--sw-muted)]">
                    {phase === 'secret'
                      ? 'رتّب الحروف المتبقية في الشبكة'
                      : `${stage.password.length} حروف مستنية`}
                  </p>
                </div>
              </div>

              <div className="mt-2.5 flex flex-wrap justify-center gap-1.5" data-testid="sw-slots">
                {slots.map((poolIndex, slot) => (
                  <button
                    key={slot}
                    type="button"
                    data-slot={slot}
                    data-testid={`sw-slot-${slot}`}
                    onClick={() => takeBack(slot)}
                    disabled={phase !== 'secret' || revealedSlots.includes(slot)}
                    aria-label={
                      revealedSlots.includes(slot)
                        ? `خانة ${slot + 1} كشفها المساعد`
                        : poolIndex === null
                          ? `خانة ${slot + 1} فاضية`
                          : 'شيل الحرف'
                    }
                    data-wrong={wrongSlots?.includes(slot) ? 'true' : undefined}
                    data-revealed={revealedSlots.includes(slot) ? 'true' : undefined}
                    className={`flex h-10 w-9 items-center justify-center rounded-lg border text-[17px] font-black transition-colors ${
                      revealedSlots.includes(slot)
                        ? 'border-[var(--sw-olive-text)] bg-[var(--sw-olive-tint)] text-[var(--sw-olive-text)]'
                        : poolIndex !== null
                          ? wrongSlots?.includes(slot)
                            ? 'border-[var(--sw-slot-wrong-border)] bg-[var(--sw-slot-wrong-bg)] text-[var(--sw-slot-wrong-text)]'
                            : 'border-[var(--sw-accent)] bg-[var(--sw-accent-wash)] text-[var(--sw-accent)]'
                          : 'border-dashed border-[var(--sw-edge)] bg-[var(--sw-sheet)] text-[var(--sw-slot-empty-text)]'
                    }`}
                  >
                    {poolIndex !== null ? board.pool[poolIndex] : '·'}
                  </button>
                ))}
              </div>

              {wrongSlots && wrongSlots.length > 0 && (
                <p className="mt-1.5 text-center text-[11px] font-bold text-[var(--sw-slot-wrong-text)]" data-testid="sw-wrong">
                  الحروف الحمرا مش في مكانها. دوس على الخانة تشيل الحرف وجرب تاني
                </p>
              )}

              {phase === 'secret' && (
                <>
                  <div className="mt-2.5 flex flex-wrap justify-center gap-1.5" data-testid="sw-pool">
                    {board.pool.map((letter, index) => {
                      const used = usedPool.includes(index);
                      return (
                        <button
                          key={`${letter}-${index}`}
                          type="button"
                          data-tray={index}
                          data-testid={`sw-pool-${index}`}
                          onClick={() => placeLetter(index)}
                          disabled={used}
                          aria-label={used ? `الحرف ${letter} اتحط` : `الحرف ${letter}`}
                          className={`flex h-8 w-8 items-center justify-center rounded-lg border text-[15px] font-black transition-all ${
                            used
                              ? 'border-[var(--sw-hairline)] bg-transparent text-[var(--sw-edge)]'
                              : 'border-[var(--sw-edge)] bg-[var(--sw-card)] text-[var(--sw-text)] shadow-[var(--sw-sheet-shadow)] active:scale-95'
                          }`}
                        >
                          {letter}
                        </button>
                      );
                    })}
                  </div>
                  <button
                    type="button"
                    onClick={() => {
                      setWrongSlots(null);
                      setSlots(stage.password.split('').map(() => null));
                      setRevealedSlots([]);
                    }}
                    disabled={usedPool.length === 0}
                    data-testid="sw-clear"
                    className="mt-2 flex w-full items-center justify-center gap-1.5 rounded-xl border border-[var(--sw-border)] bg-[var(--sw-sheet)] px-3 py-1.5 text-[11px] font-bold text-[var(--sw-muted)] disabled:opacity-40"
                  >
                    <RotateCcw className="h-3.5 w-3.5" strokeWidth={2.6} />
                    امسح الخانات
                  </button>
                </>
              )}
            </section>
          </div>
        </div>

        <div className="mt-2 flex items-center justify-between border-t border-[var(--sw-hairline)] pt-2 text-[11px] font-bold text-[var(--sw-muted)]">
          <span data-testid="sw-cleared">
            {progressState === 'ready' ? `خلصت ${clearedCount} من ${STAGE_COUNT}` : `خلصت — من ${STAGE_COUNT}`}
          </span>
          <span className="flex items-center gap-1.5">
            <span className="font-mono tabular-nums" data-testid="sw-score">{runScore}</span>
            <span>نقطة</span>
          </span>
        </div>
      </div>

      {note && (
        <div className="pointer-events-none absolute inset-x-3 bottom-3 rounded-xl bg-[var(--sw-toast-bg)] px-3 py-2 text-center text-[11px] font-bold text-[var(--sw-toast-text)]">
          {note}
        </div>
      )}

      {phase === 'done' && (
        <div
          className="absolute inset-0 z-30 flex flex-col items-center justify-center overflow-y-auto px-6 py-5 text-center backdrop-blur-sm"
          style={{ background: SURFACES[theme].overlay }}
          data-testid="sw-done"
        >
          <Stamp text="فكيت كلمة السر" brass />
          <p className="mt-2 text-[11px] font-bold text-[var(--sw-faint)]">
            المرحلة {stage.id} · {stage.title}
          </p>
          <div className="mt-1 text-[32px] font-black leading-tight" data-testid="sw-answer">
            {stage.password}
          </div>
          <p className="mt-1 max-w-[280px] text-[11px] font-semibold leading-snug text-[var(--sw-muted)]">{stage.clue}</p>
          <div className="mt-1 text-[16px] font-black"><Odometer value={runScore} /> نقطة</div>
          {hintsUsed > 0 && (
            <div
              className="mt-0.5 font-mono text-[11px] font-bold text-[var(--sw-faint)]"
              data-testid="sw-score-hint-penalty"
            >
              خصم التلميحات −{hintsUsed * HINT_COST}
            </div>
          )}

          <div className="mt-2 flex items-center gap-1" data-testid="sw-stars">
            {Array.from({ length: MAX_STARS_PER_STAGE }, (_, index) => (
              <Star
                key={index}
                className={`h-5 w-5 ${index < starsForAttempts(hintsUsed, wrongAttempts) ? 'text-[var(--sw-star)]' : 'text-[var(--sw-hairline)]'}`}
                fill={index < starsForAttempts(hintsUsed, wrongAttempts) ? 'var(--sw-star)' : 'transparent'}
                strokeWidth={2}
              />
            ))}
          </div>

          {claiming && (
            <p className="mt-2 text-[11px] font-bold text-[var(--sw-faint)]" data-testid="sw-claiming">
              بنحفظ المرحلة في حسابك
            </p>
          )}

          {outcome?.ok && (
            <div className="mt-3 flex w-full max-w-[260px] gap-2" data-testid="sw-paid">
              <div className="flex-1 rounded-xl border border-[var(--sw-hairline)] bg-[var(--sw-card)] py-2">
                <div className="text-[10px] font-bold text-[var(--sw-faint)]">عملات</div>
                <div className="text-[16px] font-black text-[var(--sw-coin)]">
                  +<Odometer value={outcome.coinsAwarded} />
                </div>
              </div>
              <div className="flex-1 rounded-xl border border-[var(--sw-hairline)] bg-[var(--sw-card)] py-2">
                <div className="text-[10px] font-bold text-[var(--sw-faint)]">خبرة</div>
                <div className="text-[16px] font-black text-[var(--sw-accent)]">
                  +<Odometer value={outcome.xpAwarded} />
                </div>
              </div>
            </div>
          )}

          {outcome?.ok && outcome.alreadyCleared && (
            <p className="mt-2 text-[11px] font-bold text-[var(--sw-faint)]">المرحلة دي كانت متخلصة قبل كده</p>
          )}

          {!signedIn && (
            <p className="mt-2 max-w-[260px] text-[11px] font-bold text-[var(--sw-faint)]">
              سجّل الدخول عشان تقدمك يتحفظ في حسابك
            </p>
          )}

          <div className="mt-4 flex flex-wrap items-center justify-center gap-2">
            <button
              type="button"
              onClick={() => setStageNumber(stage.id)}
              className="rounded-xl border border-[var(--sw-border)] bg-[var(--sw-card)] px-4 py-2 text-[12px] font-black text-[var(--sw-text)]"
            >
              العبها تاني
            </button>
            {!atLadderEnd && (
              <button
                type="button"
                onClick={() => openStage(nextStage)}
                data-testid="sw-next"
                className="inline-flex items-center gap-1.5 rounded-xl px-4 py-2 text-[12px] font-black text-[var(--sw-on-accent)]"
                style={{ background: accent }}
              >
                <Check className="h-4 w-4" strokeWidth={3} />
                المرحلة {nextStage}
              </button>
            )}
            {atLadderEnd && (
              <span className="rounded-xl border border-[var(--sw-border)] bg-[var(--sw-card)] px-4 py-2 text-[12px] font-black text-[var(--sw-accent)]">
                خلّصت المراحل الثلاثين
              </span>
            )}
          </div>
        </div>
      )}

      {!started && (
        <GameStartScreen
          logo={<SecretWordLogo size={84} />}
          title="كلمة السر"
          howTo="اسحب على الحروف ودور على كلمات المرحلة، وبعدها رتب الحروف الباقية لتكوين كلمة السر."
          stats={
            progressState === 'ready'
              ? [
                  { label: 'المرحلة', value: `${stage.id} من ${STAGE_COUNT}` },
                  { label: 'مراحل خلصتها', value: clearedCount },
                ]
              : undefined
          }
          onStart={() => setStarted(true)}
          testId="sw-start"
          extra={
            <button
              type="button"
              onClick={() => setStagesOpen(true)}
              data-testid="sw-start-stages"
              className="qs-btn-ghost"
            >
              قائمة المراحل
            </button>
          }
        />
      )}

      {adPlaying && (
        <div className="absolute inset-0 z-40 flex flex-col items-center justify-center gap-3 bg-[#031717]/92 text-center text-white" data-testid="sw-ad">
          <span className="text-[12px] font-bold">استنى لحظة، الإعلان شغال</span>
          <span className="h-1 w-32 overflow-hidden rounded-full bg-[var(--sw-card)]/20">
            <span className="block h-full w-1/2 animate-pulse rounded-full bg-[var(--sw-card)]/70" />
          </span>
        </div>
      )}

      {stagesOpen && (
        <div
          className="absolute inset-0 z-40 flex items-center justify-center bg-[#031717]/55 p-3 backdrop-blur-sm"
          data-testid="sw-stages-modal"
          onClick={(event) => {
            if (event.target === event.currentTarget) setStagesOpen(false);
          }}
        >
          <div className="max-h-[80%] w-full max-w-lg overflow-y-auto rounded-2xl border border-[var(--sw-border)] bg-[var(--sw-card)] p-3">
            <div className="mb-2 flex items-center justify-between">
              <h3 className="text-[15px] font-black">المراحل</h3>
              <button
                type="button"
                onClick={() => setStagesOpen(false)}
                aria-label="إغلاق"
                className="rounded-lg border border-[var(--sw-border)] p-1.5 text-[var(--sw-muted)]"
              >
                <X className="h-4 w-4" strokeWidth={2.6} />
              </button>
            </div>
            <div className="grid grid-cols-1 gap-1.5 sm:grid-cols-2">
              {SECRET_WORD_STAGES.map((entry) => {
                const cleared = entry.id <= highestCleared;
                const open = stageUnlocked(entry.id, highestCleared);
                return (
                  <button
                    key={entry.id}
                    type="button"
                    onClick={() => openStage(entry.id)}
                    data-testid={`sw-stage-${entry.id}`}
                    data-locked={open ? 'false' : 'true'}
                    data-cleared={cleared ? 'true' : 'false'}
                    className={`flex items-center justify-between gap-2 rounded-xl border px-2.5 py-2 text-start transition-colors ${
                      entry.id === stage.id
                        ? 'border-[var(--sw-accent)] bg-[var(--sw-accent-wash)]'
                        : open
                          ? 'border-[var(--sw-border)] bg-[var(--sw-sheet)]'
                          : 'border-[var(--sw-hairline)] bg-[var(--sw-canvas)] opacity-70'
                    }`}
                  >
                    <span className="min-w-0">
                      <span className="block truncate text-[12px] font-black">
                        {entry.id}. {entry.title}
                      </span>
                      <span className="block text-[10px] font-semibold text-[var(--sw-faint)]">
                        {entry.difficulty} · {entry.words.length} كلمات
                      </span>
                    </span>
                    {cleared ? (
                      <Check className="h-4 w-4 shrink-0 text-[var(--sw-accent)]" strokeWidth={3} />
                    ) : open ? (
                      <span className="h-2 w-2 shrink-0 rounded-full bg-[var(--sw-accent)]" />
                    ) : (
                      <Lock className="h-4 w-4 shrink-0 text-[var(--sw-faint)]" strokeWidth={2.2} />
                    )}
                  </button>
                );
              })}
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

export default SecretWordGame;
