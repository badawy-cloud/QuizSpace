import React from 'react';
import { claimQuizResultCelebration } from '../lib/quizResultCelebration';

// Types only: both lines are erased at build time, so this file does not put PaperConfetti in
// the quiz bundle. The value comes from the dynamic import below and nowhere else.
import type { PaperConfettiHandle } from './reactbits/PaperConfetti';

type PaperConfettiComponent = (typeof import('./reactbits/PaperConfetti'))['default'];

/** The app's own paper: brand teal, its lighter step, coral, and cream for the highlights. */
export const RESULT_CONFETTI_COLORS = ['#007472', '#2AC3BB', '#EE8361', '#F3B79B', '#FCF6EE'];

// One burst up from the middle of the score card. The power is low on purpose: the component
// scales speed with the height of its box, and a full-power burst leaves a card-sized box in a
// fifth of a second, which reads as a flicker rather than confetti.
const RESULT_BURST = { angle: -90, spread: 130, power: 0.28, count: 110 };

export interface QuizResultConfettiProps {
  /** True only for a passing result the server has verified. */
  celebrate: boolean;
  /** Identity of this result; one burst per key per tab (see quizResultCelebrationKey). */
  celebrationKey: string;
  /** Placement of the layer, relative to the positioned element it sits in. */
  className?: string;
  colors?: string[];
}

function prefersReducedMotion(): boolean {
  try {
    return window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
  } catch {
    return false;
  }
}

/**
 * Paper Confetti over a quiz result card, fired once when a passing result appears.
 *
 * Three things keep it from being a cost the quiz pays: the chunk is imported dynamically so it
 * never rides in the quiz route's bundle, nothing is downloaded at all unless the result is a
 * pass this tab has not celebrated yet and the reader has not asked for reduced motion, and the
 * component unmounts with the result screen, which is what frees its WebGL context and canvases.
 */
export default function QuizResultConfetti({
  celebrate,
  celebrationKey,
  className = '-inset-x-6 -top-40 -bottom-20 z-20',
  colors = RESULT_CONFETTI_COLORS,
}: QuizResultConfettiProps) {
  const [PaperConfetti, setPaperConfetti] = React.useState<PaperConfettiComponent | null>(null);
  const [active, setActive] = React.useState(false);
  const handle = React.useRef<PaperConfettiHandle | null>(null);

  // Decide once, before anything is requested. A failed attempt, a result already celebrated in
  // this tab, and a reduced-motion preference all end here: no download, no WebGL context, no
  // canvas, no animation frame.
  React.useEffect(() => {
    setActive(celebrate && !prefersReducedMotion() && claimQuizResultCelebration(celebrationKey));
  }, [celebrate, celebrationKey]);

  React.useEffect(() => {
    if (!active) return undefined;
    let cancelled = false;
    import('./reactbits/PaperConfetti')
      .then(module => {
        if (!cancelled && module?.default) setPaperConfetti(() => module.default);
      })
      .catch(() => {
        // A decoration that will not load is not a reason to spoil a result screen. It simply
        // does not appear.
      });
    return () => {
      cancelled = true;
    };
  }, [active]);

  // The canvas is sized and its shaders are built in the component's own effect, so the burst
  // waits one frame after it mounts rather than firing into a canvas that is still 1x1.
  React.useEffect(() => {
    if (!PaperConfetti) return undefined;
    const frame = window.requestAnimationFrame(() => handle.current?.fire({ ...RESULT_BURST }));
    return () => window.cancelAnimationFrame(frame);
  }, [PaperConfetti]);

  if (!active || !PaperConfetti) return null;

  return (
    <div className={`pointer-events-none absolute ${className}`.trim()} aria-hidden="true" data-quiz-result-confetti="">
      <PaperConfetti
        ref={handle}
        colors={colors}
        size={0.9}
        shadow={0}
        fireOnClick={false}
        intro={false}
      />
    </div>
  );
}
