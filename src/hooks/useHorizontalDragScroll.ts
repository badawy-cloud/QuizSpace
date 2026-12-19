import { useRef } from 'react';
import type { PointerEvent as ReactPointerEvent, WheelEvent as ReactWheelEvent } from 'react';

const DRAG_THRESHOLD = 8;

export function useHorizontalDragScroll() {
  const scrollRef = useRef<HTMLDivElement>(null);
  const dragRef = useRef({ pointerId: -1, startX: 0, startY: 0, lastX: 0, didDrag: false, captured: false });

  const onWheel = (event: ReactWheelEvent<HTMLDivElement>) => {
    const rail = scrollRef.current;
    const usesFinePointer = typeof window !== 'undefined' && window.matchMedia('(pointer: fine)').matches;
    if (!rail || !usesFinePointer || rail.scrollWidth <= rail.clientWidth) return;

    const delta = event.deltaX || event.deltaY;
    if (!delta) return;
    event.preventDefault();
    rail.scrollBy({ left: delta, behavior: 'auto' });
  };

  const onPointerDown = (event: ReactPointerEvent<HTMLDivElement>) => {
    dragRef.current = {
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      lastX: event.clientX,
      didDrag: false,
      captured: false,
    };
  };

  const onPointerMove = (event: ReactPointerEvent<HTMLDivElement>) => {
    const rail = scrollRef.current;
    const drag = dragRef.current;
    if (!rail || drag.pointerId !== event.pointerId) return;

    const totalX = event.clientX - drag.startX;
    const totalY = event.clientY - drag.startY;

    // Touch scrolling is handled natively by the browser (touch-pan-x); only track
    // whether the gesture turned into a pan so the tap is not swallowed.
    if (event.pointerType === 'touch') {
      if (Math.abs(totalX) > DRAG_THRESHOLD || Math.abs(totalY) > DRAG_THRESHOLD) drag.didDrag = true;
      return;
    }

    if (!drag.didDrag) {
      // Ignore finger tremor and vertical intent so a plain click still lands.
      if (Math.abs(totalX) < DRAG_THRESHOLD || Math.abs(totalX) < Math.abs(totalY)) return;
      drag.didDrag = true;
      drag.lastX = event.clientX;
      if (!drag.captured) {
        event.currentTarget.setPointerCapture(event.pointerId);
        drag.captured = true;
      }
      return;
    }

    const delta = drag.lastX - event.clientX;
    if (delta) {
      rail.scrollBy({ left: delta, behavior: 'auto' });
      drag.lastX = event.clientX;
    }
  };

  const onPointerEnd = (event: ReactPointerEvent<HTMLDivElement>) => {
    const drag = dragRef.current;
    if (drag.pointerId !== event.pointerId) return;
    if (drag.captured && event.currentTarget.hasPointerCapture(event.pointerId)) {
      event.currentTarget.releasePointerCapture(event.pointerId);
    }
    drag.pointerId = -1;
    drag.captured = false;
    window.setTimeout(() => { drag.didDrag = false; }, 0);
  };

  return {
    scrollRef,
    onWheel,
    onPointerDown,
    onPointerMove,
    onPointerEnd,
    shouldSuppressClick: () => dragRef.current.didDrag,
  };
}
