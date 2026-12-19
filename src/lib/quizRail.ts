/**
 * Scroll maths for the home-page quiz rail. Kept out of the component so the RTL handling can be
 * tested without a DOM: the rail is the same list read in two directions.
 */

export interface RailScrollState {
  /** Distance travelled from the first card, always positive. */
  position: number;
  /** Furthest the track can travel. */
  max: number;
}

/**
 * Chrome and Firefox report a negative scrollLeft in a right-to-left track, so the magnitude is the
 * one reading that means the same thing in both directions.
 */
export function railScrollState(scrollLeft: number, scrollWidth: number, clientWidth: number): RailScrollState {
  return {
    position: Math.abs(scrollLeft),
    max: Math.max(0, scrollWidth - clientWidth),
  };
}

/** Whether an arrow at that edge has anywhere to go. The slack absorbs sub-pixel rounding. */
export function railCanScroll(state: RailScrollState, edge: 'start' | 'end'): boolean {
  const slack = 2;
  return edge === 'start' ? state.position > slack : state.position < state.max - slack;
}

/** One arrow press moves a whole card plus the gap after it. */
export function railStep(cardWidth: number, gap: number): number {
  if (!Number.isFinite(cardWidth) || cardWidth <= 0) return 0;
  return cardWidth + (Number.isFinite(gap) && gap > 0 ? gap : 0);
}

/** Which way the track has to move for "the next cards": negative in a right-to-left track. */
export function railDirectionSign(rtl: boolean, direction: 1 | -1): number {
  return (rtl ? -1 : 1) * direction;
}

/** How fast the row drifts on its own, in CSS pixels per second. */
export const RAIL_SPEED_PX_PER_SECOND = 26;

/** The pause after a touch, a drag or an arrow press before the drift picks up again. */
export const RAIL_RESUME_DELAY_MS = 1400;

/**
 * One step of the drift, wrapped so the row loops instead of running out.
 *
 * The track holds two copies of the same cards, so passing one set's width lands on pixels
 * identical to the start: subtracting that width is invisible and the loop is seamless.
 * `scrollLeft` is negative in a right-to-left track, which is why both ends are handled.
 */
export function railAdvance(scrollLeft: number, delta: number, setWidth: number): number {
  if (!(setWidth > 0) || !Number.isFinite(delta)) return scrollLeft;
  let next = scrollLeft + delta;
  if (next <= -setWidth) next += setWidth;
  else if (next >= setWidth) next -= setWidth;
  return next;
}
