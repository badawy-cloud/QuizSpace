import { forwardRef, useEffect, useImperativeHandle, useRef } from 'react';
import ShaderTransition, { type ShaderTransitionHandle } from '../whiteboard/shader/ShaderTransition';

/**
 * The app's one page-level sweep, used for two moments and nothing else:
 *
 *  - `theme`       pressing the moon/sun. The theme flips at full coverage, so the member sees the
 *                  new colours revealed rather than the page blinking.
 *  - `whiteboard`  opening the AI whiteboard, starting from the tab that was tapped.
 *
 * Both run the same shader with different effects so the trick does not play twice the same way.
 * Everything else in the app navigates instantly: a full-screen pass costs frames, and it only
 * earns them on a change the member asked for and would otherwise see as a jump.
 */
export type SweepVariant = 'theme' | 'whiteboard';

export interface ShaderSweepHandle {
  /**
   * Play the sweep, then run the caller's commit. A sweep that cannot run (no WebGL, reduced
   * motion) commits immediately, and a second call while one is in flight commits both changes at
   * once instead of being swallowed - a theme toggle must never fail to toggle.
   */
  run: (update: () => void, variant: SweepVariant) => void;
}

export const SWEEP_DURATION: Record<SweepVariant, number> = { theme: 0.9, whiteboard: 0.95 };

const ShaderSweep = forwardRef<ShaderSweepHandle, { durations?: Partial<Record<SweepVariant, number>> }>(
  function ShaderSweep({ durations }, ref) {
    const liquidRef = useRef<ShaderTransitionHandle>(null);
    const inkRef = useRef<ShaderTransitionHandle>(null);
    const pointer = useRef<{ clientX: number; clientY: number } | null>(null);
    const busy = useRef(false);
    /** The commit the running sweep has not made yet, so an interruption can make it now. */
    const pending = useRef<null | (() => void)>(null);
    const durationOf = (variant: SweepVariant) => durations?.[variant] ?? SWEEP_DURATION[variant];

    useEffect(() => {
      const track = (event: PointerEvent) => {
        pointer.current = { clientX: event.clientX, clientY: event.clientY };
      };
      window.addEventListener('pointerdown', track, { capture: true, passive: true });
      return () => window.removeEventListener('pointerdown', track, true);
    }, []);

    useImperativeHandle(
      ref,
      () => ({
        run(update: () => void, variant: SweepVariant) {
          const shader = variant === 'theme' ? liquidRef.current : inkRef.current;
          const reduced = typeof window !== 'undefined' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
          if (!shader || reduced) {
            update();
            return;
          }
          if (busy.current) {
            // Interruptible: the first sweep's commit is applied now, then this one, so two taps
            // in a second are two flips and neither is left waiting behind a cover.
            pending.current?.();
            update();
            return;
          }
          busy.current = true;
          let landed = false;
          const land = () => {
            if (landed) return;
            landed = true;
            pending.current = null;
            update();
          };
          pending.current = land;
          // A sweep that never reports back must never swallow the change.
          const guard = window.setTimeout(land, durationOf(variant) * 1000 + 800);
          void shader
            .run(land, { origin: pointer.current, effect: variant === 'theme' ? 'liquid' : 'ink' })
            .catch(land)
            .finally(() => {
              window.clearTimeout(guard);
              pending.current = null;
              busy.current = false;
            });
        },
      }),
      [durations],
    );

    return (
      <div className="pointer-events-none fixed inset-0 z-[90]" aria-hidden="true">
        <div className="absolute inset-0">
          <ShaderTransition
            ref={liquidRef}
            effect="liquid"
            fill="color"
            colors={['#062c2b', '#2AC3BB']}
            duration={durationOf('theme')}
            depth={0}
            className="h-full w-full"
          />
        </div>
        <div className="absolute inset-0">
          <ShaderTransition
            ref={inkRef}
            effect="ink"
            fill="color"
            colors={['#007472', '#EE8361']}
            duration={durationOf('whiteboard')}
            depth={0}
            className="h-full w-full"
          />
        </div>
      </div>
    );
  },
);

export default ShaderSweep;
