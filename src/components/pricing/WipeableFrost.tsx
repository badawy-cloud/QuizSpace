import { useEffect, useRef, useState, type PointerEvent as ReactPointerEvent, type ReactNode } from "react";
import FrostedWindow, { type FrostedWindowHandle } from '../whiteboard/shader/FrostedWindow';

/**
 * Ice over a card that a member can wipe away.
 *
 * The frost is the pack's own effect: it already melts under the pointer and refreezes on its own
 * (`refreeze` sets the delay), so this file is the wiring and the rails, not a shader.
 *
 * Three rules it keeps:
 *  - Nothing is ever unreadable because of it. Reduced motion, no WebGL2, a failed snapshot or a
 *    canvas that will not export all leave the card exactly as it was: plain, crisp, usable.
 *  - The card stays usable. The ice layer is `pointer-events-none`, so taps and the plan button go
 *    to the card; the wipe is driven from pointer movement that bubbles to this wrapper.
 *  - It is a surface, not a gate. The snapshot is taken once the card has laid out and the fonts
 *    have loaded, so what shows through a wipe is the card as it actually is.
 */
export default function WipeableFrost({
  children,
  className = '',
  hint = 'امسح التلج وشوف السعر',
}: {
  children: ReactNode;
  className?: string;
  /** A quiet line on the ice that invites the wipe. It leaves on the first touch and returns with the ice. */
  hint?: string;
}) {
  const wrapperRef = useRef<HTMLDivElement>(null);
  const contentRef = useRef<HTMLDivElement>(null);
  const frostRef = useRef<FrostedWindowHandle>(null);
  const [shot, setShot] = useState<string | null>(null);
  const [showHint, setShowHint] = useState(true);
  const hintTimer = useRef(0);

  useEffect(() => {
    let cancelled = false;
    if (typeof window === 'undefined') return undefined;
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return undefined;
    let webgl2 = false;
    try {
      webgl2 = !!document.createElement('canvas').getContext('webgl2');
    } catch {
      webgl2 = false;
    }
    if (!webgl2) return undefined;

    const timer = window.setTimeout(() => {
      void (async () => {
        const host = contentRef.current;
        if (!host || cancelled) return;
        try {
          if (document.fonts?.ready) await document.fonts.ready;
          const { captureNodePng } = await import('../../lib/captureNodePng');
          const png = await captureNodePng(host, Math.min(2, window.devicePixelRatio || 1));
          if (cancelled) return;
          if (png && png.length > 32) setShot(png);
        } catch {
          // A card without ice is the correct outcome when the picture cannot be taken.
        }
      })();
    }, 320);

    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, []);

  // A drag across a card must not select the plan: the card's own onClick fires wherever the
  // pointer is released, so a gesture that travelled is cancelled in the capture phase.
  const gesture = useRef<{ x: number; y: number; travelled: boolean } | null>(null);
  const DRAG_SLOP = 6;

  const startGesture = (event: ReactPointerEvent<HTMLDivElement>) => {
    gesture.current = { x: event.clientX, y: event.clientY, travelled: false };
    wipe(event);
  };

  const trackGesture = (event: ReactPointerEvent<HTMLDivElement>) => {
    const current = gesture.current;
    if (current && !current.travelled && Math.hypot(event.clientX - current.x, event.clientY - current.y) > DRAG_SLOP) {
      current.travelled = true;
    }
    wipe(event);
  };

  // The plan card's own onClick lives on an ancestor, so the guard has to sit there too: a native
  // capture listener on the card stops the click before React's bubble handler ever sees it.
  useEffect(() => {
    const card = wrapperRef.current?.closest('[data-plan-card]') as HTMLElement | null;
    if (!card) return undefined;
    const guard = (event: MouseEvent) => {
      const current = gesture.current;
      gesture.current = null;
      if (!current?.travelled) return;
      event.stopPropagation();
      event.preventDefault();
    };
    // The gesture is tracked on the card, not only on the ice, so a drag that starts on the card's
    // padding still counts as a drag and still must not select the plan.
    const down = (event: PointerEvent) => {
      gesture.current = { x: event.clientX, y: event.clientY, travelled: false };
    };
    const move = (event: PointerEvent) => {
      const current = gesture.current;
      if (current && !current.travelled && Math.hypot(event.clientX - current.x, event.clientY - current.y) > DRAG_SLOP) {
        current.travelled = true;
      }
    };
    card.addEventListener('pointerdown', down, true);
    card.addEventListener('pointermove', move, true);
    card.addEventListener('click', guard, true);
    return () => {
      card.removeEventListener('pointerdown', down, true);
      card.removeEventListener('pointermove', move, true);
      card.removeEventListener('click', guard, true);
    };
  }, []);

  const wipe = (event: ReactPointerEvent<HTMLDivElement>) => {
    const host = wrapperRef.current;
    if (!host || !frostRef.current) return;
    // The hint has done its job the moment a hand arrives; the ice brings it back when it re-forms.
    if (showHint) setShowHint(false);
    window.clearTimeout(hintTimer.current);
    hintTimer.current = window.setTimeout(() => setShowHint(true), 10000);
    const rect = host.getBoundingClientRect();
    frostRef.current.melt(
      (event.clientX - rect.left) / Math.max(rect.width, 1),
      (event.clientY - rect.top) / Math.max(rect.height, 1),
    );
  };

  return (
    <div
      ref={wrapperRef}
      className={`relative ${className}`.trim()}
      onPointerDown={shot ? startGesture : undefined}
      onPointerMove={shot ? trackGesture : undefined}
    >
      <div ref={contentRef}>{children}</div>
      {shot ? (
        <div className="pointer-events-none absolute inset-0 z-20" aria-hidden="true">
          <FrostedWindow
            ref={frostRef}
            image={shot}
            frost={0.46}
            haze={0.5}
            crispness={0.7}
            refraction={1.6}
            tintStrength={0.46}
            highlight={0.3}
            brightness={0.96}
            /* Ten seconds from the last wipe to fully refrozen, measured on the clock: the ice holds for
               16667/refreeze ms (~5.3s at 3.5) and then clears over the rest of refreezeMs. */
            refreeze={3.5}
            refreezeMs={10000}
            meltRadius={0.34}
            meltStrength={1}
            introDuration={1.2}
            className="absolute inset-0"
          />
          <div
            data-frost-hint={showHint ? 'on' : 'off'}
            className={`pointer-events-none absolute inset-x-0 bottom-6 flex items-center justify-center gap-2 text-[11px] font-black tracking-wide text-slate-500/80 transition-opacity dark:text-slate-300/70 ${showHint ? 'opacity-100 duration-500' : 'opacity-0 duration-0'}`}
          >
            <svg width="22" height="10" viewBox="0 0 22 10" fill="none" aria-hidden="true">
              <path d="M2 5h18M5 2 2 5l3 3M17 2l3 3-3 3" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
            <span>{hint}</span>
          </div>
        </div>
      ) : null}
    </div>
  );
}
