import { useEffect, useRef, useState } from 'react';
import { BoardNode } from './WhiteboardPlayer';
import FrostedWindow from './shader/FrostedWindow';
import { SAMPLE_LESSONS } from '../../lib/whiteboard/sampleLessons';
import { BOARD_FONT_STACK, ensureBoardFonts } from '../../lib/whiteboard/textMetrics';
import { captureBoardPng } from '../../lib/whiteboard/boardSnapshot';

/**
 * The board a member sees behind the Gold/Diamond lock: a real lesson (the site's own sample, the
 * one written for Quiz Space) drawn at full progress by the same node renderer the player uses,
 * rasterised once and then frozen under the frost.
 *
 * It is a still on purpose. A player running behind glass would burn frames on a page that is not
 * playable yet, and a screenshot of an empty grid would sell nothing.
 */
const PREVIEW = SAMPLE_LESSONS[0];
const STEP = PREVIEW.steps[0];
const CANVAS = PREVIEW.canvas;

export default function LockedBoardPreview() {
  const svgRef = useRef<SVGSVGElement>(null);
  const [shot, setShot] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        await ensureBoardFonts();
        const svg = svgRef.current;
        if (!svg || cancelled) return;
        const png = await captureBoardPng(svg, CANVAS);
        if (!cancelled) setShot(png);
      } catch {
        // The still board stays as the fallback; the card is the message either way.
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  return (
    <div className="pointer-events-none absolute inset-0 overflow-hidden bg-[#fdfcf8]" aria-hidden="true">
      <svg
        ref={svgRef}
        viewBox={`0 0 ${CANVAS.width} ${CANVAS.height}`}
        preserveAspectRatio="xMidYMid slice"
        className="h-full w-full"
        style={{ fontFamily: BOARD_FONT_STACK }}
      >
        <defs>
          <pattern id="wb-lock-grid" width="40" height="40" patternUnits="userSpaceOnUse">
            <path d="M 40 0 L 0 0 0 40" fill="none" stroke="#e7e5df" strokeWidth="1" />
          </pattern>
        </defs>
        <rect width={CANVAS.width} height={CANVAS.height} fill="#fdfcf8" />
        <rect width={CANVAS.width} height={CANVAS.height} fill="url(#wb-lock-grid)" />
        {STEP.nodes.map(node => (
          <BoardNode key={node.id} node={node} progress={1} rtl={(PREVIEW.lang ?? 'ar') === 'ar'} />
        ))}
      </svg>
      {shot ? (
        <div className="absolute inset-0 z-10">
        <FrostedWindow
          image={shot}
          frost={0.42}
          haze={0.5}
          crispness={0.7}
          detail={2.2}
          refraction={1.7}
          tintStrength={0.26}
          highlight={0.24}
          saturation={1.05}
          brightness={0.94}
          introDuration={1.4}
        />
        </div>
      ) : null}
    </div>
  );
}
