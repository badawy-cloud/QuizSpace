/**
 * The Snow Globe profile frame (React Bits advent calendar, day 8).
 *
 * The frame is a normal reward-catalog item, so the catalog row is the only thing
 * that decides whether anyone can see it: `reward_store_items.is_active` for
 * `frame_snow_globe`.
 *
 * It is seeded inactive (supabase/migrations/20261210220000_snow_globe_frame.sql).
 * While that row is inactive the store query never returns it, the frame picker only
 * shows frames the member owns, and the database itself refuses to sell it
 * (`purchase_reward_item`) or equip it (`activate_reward_frame`), both of which read
 * `is_active`. Turning that row on in لوحة الإدارة → كتالوج المكافآت is the reveal:
 * no deploy, no code change.
 */
export const SNOW_GLOBE_FRAME_ID = 'frame_snow_globe';

/** How far the photo can slide inside the glass before empty glass would show. */
export const FRAME_PAN_LIMIT = 0.12;

/**
 * One unit of image travel per unit of glass the finger crossed, so the photo keeps up with
 * the hand instead of racing it.
 */
export function panScaleFor(zoom: number, radiusPx: number): number {
  const safeZoom = Number.isFinite(zoom) && zoom > 0 ? zoom : 1;
  const safeRadius = Number.isFinite(radiusPx) && radiusPx > 0 ? radiusPx : 1;
  return 1.25 / safeZoom / (2 * safeRadius);
}

/**
 * How far the glass itself may travel under a drag, as a fraction of its radius. The component
 * lets the glass move a long way because its own demo has room; in an avatar slot it may only
 * move as far as the frame allows, or it would be clipped by the slot's edge.
 */
export function dragReachFor(boxPx: number, radiusPx: number): number {
  if (!Number.isFinite(boxPx) || !Number.isFinite(radiusPx) || boxPx <= 0 || radiusPx <= 0) return 0;
  const sideRoom = (boxPx - 2 * radiusPx) / 2;
  // The component sits the glass a little below the centre, so the floor is the tight side.
  const floorRoom = boxPx / 2 - (radiusPx * 0.09 + radiusPx);
  const room = Math.min(sideRoom, floorRoom);
  return Math.max(0, Math.min(0.9, (room / radiusPx) * 0.85));
}

/** Keeps a pan inside the glass. */
export function clampPan(pan: { x?: unknown; y?: unknown }): { x: number; y: number } {
  return normalizeFramePan(pan);
}

/**
 * The placement stored on the member's row, made safe to render: numbers only, clamped to the
 * range the glass allows, centred when the row has nothing usable.
 */
export function normalizeFramePan(raw: unknown): { x: number; y: number } {
  const source = (raw ?? {}) as { x?: unknown; y?: unknown };
  const read = (value: unknown) => {
    const n = typeof value === 'number' ? value : Number(value);
    if (!Number.isFinite(n)) return 0;
    return Math.max(-FRAME_PAN_LIMIT, Math.min(FRAME_PAN_LIMIT, n));
  };
  return { x: read(source.x), y: read(source.y) };
}

/** True only for the Snow Globe frame; every other frame keeps the image overlay. */
export function isSnowGlobeFrame(id: string | null | undefined): boolean {
  return String(id ?? '').trim().toLowerCase() === SNOW_GLOBE_FRAME_ID;
}

let webgl2: boolean | null = null;

/**
 * Whether this browser can draw the globe at all. The component removes its canvas
 * and renders nothing when WebGL2 is missing, so callers show the plain photo instead
 * of an empty square. The probe is cached: one canvas per page, not one per render.
 */
export function canRenderSnowGlobe(): boolean {
  if (webgl2 !== null) return webgl2;
  if (typeof document === 'undefined') return false;
  try {
    const probe = document.createElement('canvas');
    webgl2 = Boolean(probe.getContext('webgl2'));
  } catch {
    webgl2 = false;
  }
  return webgl2;
}
