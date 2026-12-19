import * as React from 'react';
import SnowGlobe from '../reactbits/SnowGlobe';
import { FRAME_PAN_LIMIT, canRenderSnowGlobe, dragReachFor, normalizeFramePan, panScaleFor } from '../../lib/snowGlobeFrame';

const DRAG_THRESHOLD = 5;
/** Crops the photo tighter than the published default, which framed a whole scene. */
const DEFAULT_ZOOM = 1.6;

const readStoredPan = (key?: string) => {
  if (!key || typeof window === 'undefined') return { x: 0, y: 0 };
  try {
    const raw = window.localStorage.getItem(key);
    if (!raw) return { x: 0, y: 0 };
    return normalizeFramePan(JSON.parse(raw));
  } catch {
    return { x: 0, y: 0 };
  }
};

type SnowGlobeFrameProps = {
  photoUrl?: string | null;
  /** 'profile' fills the avatar slot; 'tile' is the smaller square in the store and the picker. */
  variant?: 'profile' | 'tile';
  theme?: 'dark' | 'light';
  className?: string;
  label?: string;
  /** Shown instead of a photo, the way the avatar circle shows a name's first letter. */
  initial?: string;
  /** How much of the box the glass fills. The globe stays put here, so this can be close to 1. */
  size?: number;
  /** Magnification of the photo inside the glass. */
  zoom?: number;
  /** Where to remember this member's pan locally, so a drag does not wait on a round trip. */
  storageKey?: string;
  /** The placement every viewer sees, read from the member's row. */
  initialPan?: { x?: number; y?: number } | null;
  /** Called when a drag ends, so the member's row can carry the placement to everyone else. */
  onPanCommit?: (pan: { x: number; y: number }) => void;
};

/**
 * The Snow Globe frame around a member's own photo.
 *
 * The gesture is the published component's, not a wrapper's imitation of it: the globe takes
 * the pointer itself, so a drag gets the same spring, the same tilt of the scene inside the
 * glass and the same kick into the snow that the original has. What is local is where the
 * movement lands. The published globe slides half out of its canvas because its demo has room;
 * in a 112px avatar slot the glass may only travel as far as the frame allows, so the photo
 * inside the glass carries the rest of the travel, through the same spring, and is saved to the
 * member's row when the hand lifts.
 */
export function SnowGlobeFrame({
  photoUrl,
  variant = 'profile',
  theme = 'dark',
  className = '',
  label,
  initial,
  size = variant === 'profile' ? 0.9 : 0.86,
  zoom = DEFAULT_ZOOM,
  storageKey,
  initialPan,
  onPanCommit,
}: SnowGlobeFrameProps) {
  const webgl = React.useMemo(canRenderSnowGlobe, []);
  const hostRef = React.useRef<HTMLDivElement>(null);
  const [boxPx, setBoxPx] = React.useState(0);
  const [pan, setPan] = React.useState(() => {
    if (initialPan) return normalizeFramePan(initialPan);
    return readStoredPan(storageKey);
  });
  // A drag ends with a click the avatar behind it would read as a tap on the VIP card.
  const dragged = React.useRef(false);
  const down = React.useRef<{ id: number; x: number; y: number } | null>(null);
  const photo = String(photoUrl || '').trim();

  React.useEffect(() => {
    const host = hostRef.current;
    if (!host || typeof ResizeObserver === 'undefined') return undefined;
    const measure = (width: number, height: number) => setBoxPx(Math.round(Math.min(width, height)));
    measure(host.clientWidth, host.clientHeight);
    const observer = new ResizeObserver((entries) => {
      const rect = entries[0]?.contentRect;
      if (rect) measure(rect.width, rect.height);
    });
    observer.observe(host);
    return () => observer.disconnect();
  }, []);

  React.useEffect(() => {
    if (!storageKey || typeof window === 'undefined') return;
    try {
      window.localStorage.setItem(storageKey, JSON.stringify(pan));
    } catch {
      // A private window without storage still pans for this visit.
    }
  }, [pan, storageKey]);

  const px = boxPx || (variant === 'profile' ? 112 : 144);
  const radiusPx = Math.max(1, (px * size) / 2);
  const panScale = panScaleFor(zoom, radiusPx);
  const dragReach = dragReachFor(px, radiusPx);
  // The snow is an accent at avatar size and a scene at store size, so it follows the box.
  const snowCount = Math.round(Math.min(4200, Math.max(420, px * px * 0.055)));
  const flakeSize = Math.min(0.9, Math.max(0.34, px / 280));
  const flakeAlpha = Math.min(0.8, Math.max(0.34, px / 300));

  const commitPan = React.useCallback(
    (next: { x: number; y: number }) => {
      const settled = normalizeFramePan(next);
      dragged.current = true;
      setPan(settled);
      onPanCommit?.(settled);
    },
    [onPanCommit]
  );

  // Bookkeeping only, in the bubble phase: the globe owns the gesture, and this just tells a
  // drag from a tap so a drag does not land as a click on the card behind the avatar.
  const trackDown = (event: React.PointerEvent) => {
    down.current = { id: event.pointerId, x: event.clientX, y: event.clientY };
    dragged.current = false;
  };
  const trackMove = (event: React.PointerEvent) => {
    const start = down.current;
    if (!start || start.id !== event.pointerId) return;
    if (Math.hypot(event.clientX - start.x, event.clientY - start.y) > DRAG_THRESHOLD) dragged.current = true;
  };
  const trackUp = () => {
    down.current = null;
  };
  const swallowDragClick = (event: React.MouseEvent) => {
    if (!dragged.current) return;
    dragged.current = false;
    event.stopPropagation();
    event.preventDefault();
  };

  if (!webgl || !photo) {
    return (
      <div className={`relative flex items-center justify-center ${className}`}>
        <div className="h-[86%] w-[86%] overflow-hidden rounded-full border-4 border-white bg-slate-100 shadow-xl dark:border-[#031717] dark:bg-[#072424]">
          {photo ? (
            <img src={photo} alt={label || ''} className="h-full w-full object-cover" />
          ) : (
            <div className="flex h-full w-full items-center justify-center bg-[#007472]/15 text-2xl font-black text-[#007472] dark:text-[#2AC3BB]">
              {initial || 'U'}
            </div>
          )}
        </div>
      </div>
    );
  }

  return (
    <div
      ref={hostRef}
      className={`relative touch-none ${className}`}
      onPointerDown={trackDown}
      onPointerMove={trackMove}
      onPointerUp={trackUp}
      onPointerCancel={trackUp}
      onClick={swallowDragClick}
    >
      <SnowGlobe
        image={photo}
        theme={theme}
        size={size}
        imageZoom={zoom}
        imageOffset={pan}
        snowCount={snowCount}
        flakeSize={flakeSize}
        flakeAlpha={flakeAlpha}
        dragReach={dragReach}
        panScale={panScale}
        panLimit={FRAME_PAN_LIMIT}
        onPanCommit={commitPan}
        intro={variant === 'profile'}
        className="h-full w-full"
      />
    </div>
  );
}

export default SnowGlobeFrame;
