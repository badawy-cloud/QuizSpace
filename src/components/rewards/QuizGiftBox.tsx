import React, { forwardRef, useEffect, useImperativeHandle, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { loadChunkWithRecovery } from '../../lib/lazyChunk';

/**
 * The site's gift box: React Bits' Gift Box (Advent Calendar 2026, day 1) painted in the Quiz Space
 * palette. The component and its scene live untouched in components/reactbits/GiftBox.
 *
 * three.js is only imported by a box that is still closed. A room opened on a day that was already
 * claimed never downloads it: the caller passes startOpen and its content is simply shown.
 *
 * If WebGL is refused or the chunk will not load, the caller's own still (the drawn chest) stays on
 * screen instead of an empty stage, and once the box is meant to be open the content is shown
 * directly, so the room never goes blank and never loses the reward.
 */

/** Body is the site's primary teal, ribbon the coral accent. Sheen, rim light and glow are derived
 *  from these two inside the component, so the scene itself is not edited. */
export const GIFT_BOX_PALETTE = { box: '#007472', ribbon: '#EE8361' } as const;

/** Long edge the box is drawn at, in px. The room sizes the box as a share of its own width (45%,
 *  clamped to 15rem-28rem), so the canvas is drawn at that ceiling and scaled down by CSS: it stays
 *  sharp at the widest size instead of being stretched from a phone-sized buffer. */
export const GIFT_BOX_SIZE = 448;

/**
 * How long the room waits for the box's own reveal before it shows the reward anyway.
 *
 * The published opening timeline is 3.08 s and it never skips frames, so a device drawing fewer
 * than about 30 fps stretches it: the claim has already been paid by the server, and the player
 * would be watching a slow box with no reward and no sign that it worked. At the cap the box is
 * unmounted (which frees its canvas) and the card is shown; nothing is lost, because the card
 * carries the numbers the claim returned.
 */
export const GIFT_BOX_REVEAL_CAP_MS = 4000;

/**
 * The longest a claim may wait for the scene to arrive at all.
 *
 * The cap above is measured from the moment the box is actually drawing, so the opening timeline
 * always gets its budget. This one is the outer wall: if the scene never arrives (a dead chunk, a
 * device that cannot run it), the card still appears, just later. The claim is already paid, so the
 * reward must never be lost to a scene that never came.
 */
export const GIFT_BOX_SCENE_WAIT_MS = 12000;

/**
 * The scene, imported once and kept.
 *
 * Intent at the corner can warm the import for the reveal. Both surfaces share the same scene
 * promise, so the first real interaction downloads it once.
 */
let giftBoxScene: Promise<unknown> | null = null;
export const loadGiftBoxScene = () => {
  if (!giftBoxScene) giftBoxScene = import('../reactbits/GiftBox/GiftBox');
  return giftBoxScene;
};

export interface QuizGiftBoxHandle {
  open: () => void;
  reset: () => void;
  /** Turn the box itself in place, for the refusal of a day that is already spent. */
  turn: (degrees: number) => void;
}

export interface QuizGiftBoxProps {
  /** Flip to true to play the opening. The box only opens once. */
  open: boolean;
  /** Already claimed before the room mounted: show the content, do not download three.js to animate. */
  startOpen?: boolean;
  /** Shown while three.js downloads, and kept for as long as the box cannot run. */
  still: ReactNode;
  /** Accessible name for the clickable box. */
  label: string;
  /** The opening finished and the content is on screen. */
  onReveal?: () => void;
  /** Drawn small and always on screen: no cast shadow map, lower pixel ratio. */
  compact?: boolean;
  /** Leave the still in place until the corner button receives intent. */
  deferScene?: boolean;
  /** The box draws its own click target when this is on. Off when the caller owns the button. */
  openOnClick?: boolean;
  children?: ReactNode;
}

function hasWebGL(): boolean {
  try {
    const canvas = document.createElement('canvas');
    const context = canvas.getContext('webgl2') || canvas.getContext('webgl');
    context?.getExtension('WEBGL_lose_context')?.loseContext();
    return Boolean(context);
  } catch {
    return false;
  }
}

export const QuizGiftBox = forwardRef<QuizGiftBoxHandle, QuizGiftBoxProps>(function QuizGiftBox(
  { open, startOpen = false, still, label, onReveal, compact = false, deferScene = false, openOnClick = true, children },
  ref,
) {
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const [Box, setBox] = useState<any>(null);
  const [unavailable, setUnavailable] = useState(false);
  // The scene is on screen and drawing. Only then does the reveal's budget start running.
  const [sceneDrawing, setSceneDrawing] = useState(false);
  // The box revealed, or the cap below gave up waiting for it: either way the content is due.
  const [revealed, setRevealed] = useState(false);
  const boxRef = useRef<QuizGiftBoxHandle | null>(null);
  const queuedTurn = useRef(0);
  useEffect(() => {
    if (!Box || !queuedTurn.current) return;
    boxRef.current?.turn(queuedTurn.current);
    queuedTurn.current = 0;
  }, [Box]);
  // The scene is only mounted while the box is closed and three.js can run; once the content is
  // shown the box is gone. The handle therefore forwards to whatever is mounted right now, so a
  // call made while it is unmounted does nothing instead of throwing.
  useImperativeHandle(
    ref,
    () => ({
      open: () => boxRef.current?.open(),
      reset: () => boxRef.current?.reset(),
      turn: (degrees: number) => {
        if (boxRef.current) boxRef.current.turn(degrees);
        else queuedTurn.current += degrees;
      },
    }),
    [],
  );
  const reveal = useRef(onReveal);
  reveal.current = onReveal;
  const notified = useRef(false);

  // The box's own callback. Every other way the wait can end goes through the same `revealed`
  // state, so exactly one place reports it.
  const finishReveal = () => setRevealed(true);

  useEffect(() => {
    if (startOpen || deferScene) return undefined;
    if (!hasWebGL()) {
      setUnavailable(true);
      return undefined;
    }
    let alive = true;
    loadChunkWithRecovery(() => loadGiftBoxScene() as Promise<Record<string, unknown>>, 'gift-box')
      .then((module) => {
        if (!alive) return;
        const component = (module as any).default;
        if (!component) throw new Error('CHUNK_LOAD_EMPTY_MODULE:gift-box');
        setBox(() => component);
      })
      .catch(() => {
        if (alive) setUnavailable(true);
      });
    return () => {
      alive = false;
    };
  }, [startOpen, deferScene]);

  // The scene has mounted: two frames later it is drawing, and the reveal's clock starts there.
  useEffect(() => {
    if (!open || unavailable || !Box) return undefined;
    let second = 0;
    const first = requestAnimationFrame(() => {
      second = requestAnimationFrame(() => setSceneDrawing(true));
    });
    return () => {
      cancelAnimationFrame(first);
      if (second) cancelAnimationFrame(second);
    };
  }, [open, unavailable, Box]);

  // Ask the box to open. When it cannot run at all there is nothing to animate, so the content is
  // due the moment the room asks for it.
  useEffect(() => {
    if (!open) return;
    if (unavailable) setRevealed(true);
    else boxRef.current?.open();
  }, [open, Box, unavailable]);

  // The reveal budget. Once the scene is drawing, the published timeline gets its own cap measured
  // from there, so a slow network cannot eat the animation. Before that, the outer wait covers a
  // scene that never arrives. Either way the reward lands: the claim is already paid.
  useEffect(() => {
    if (!open || unavailable) return undefined;
    const budget = sceneDrawing ? GIFT_BOX_REVEAL_CAP_MS : GIFT_BOX_SCENE_WAIT_MS;
    const timer = window.setTimeout(() => setRevealed(true), budget);
    return () => window.clearTimeout(timer);
  }, [open, unavailable, sceneDrawing]);

  // One reveal report, whoever gets there first: the box's own callback, the cap, or a browser that
  // cannot run the scene. The room celebrates on this, so it fires exactly once and is never
  // skipped, whichever of those paths produced it.
  useEffect(() => {
    if (!open || !revealed || notified.current) return;
    notified.current = true;
    reveal.current?.();
  }, [open, revealed]);

  const content = (
    <div className="grid h-full w-full place-items-center">{children ?? still}</div>
  );

  if (startOpen || revealed) return content;
  if (unavailable) return open ? content : <>{still}</>;
  if (!Box) return <>{still}</>;
  return (
    <Box
      ref={boxRef}
      theme="dark"
      size={GIFT_BOX_SIZE}
      boxColor={GIFT_BOX_PALETTE.box}
      ribbonColor={GIFT_BOX_PALETTE.ribbon}
      label={label}
      onReveal={finishReveal}
      compact={compact}
      openOnClick={openOnClick}
      className="h-full w-full"
    >
      {children}
    </Box>
  );
});

export default QuizGiftBox;
