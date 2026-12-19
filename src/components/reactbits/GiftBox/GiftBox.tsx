// Vendored from React Bits, Advent Calendar 2026, day 1 "Gift Box".
// Component page: https://reactbits.dev/advent/1 (its payload is https://reactbits.dev/api/advent/1/gift).
// The Tailwind variant of the three source files, kept as published: the scene, the opening
// timeline and the component itself. Nothing here is re-drawn or simplified. Colours are the
// component's own boxColor / ribbonColor props, applied to the site palette by
// components/rewards/QuizGiftBox.tsx.
'use client';

import { forwardRef, useEffect, useImperativeHandle, useRef, useState } from 'react';
import type { ReactNode } from 'react';
import { createGiftScene } from './giftScene';
import { createOpening, OPEN_END, TIMES } from './opening';

export interface GiftBoxHandle {
  open: () => void;
  reset: () => void;
  /** Turn the object in place by this many degrees, then settle back. The refusal gesture. */
  turn: (degrees: number) => void;
}

export interface GiftBoxProps {
  children?: ReactNode;
  theme?: 'dark' | 'light';
  size?: number;
  grow?: number;
  boxColor?: string;
  ribbonColor?: string;
  openOnClick?: boolean;
  label?: string;
  onOpen?: () => void;
  onReveal?: () => void;
  className?: string;
  /** Drawn small and always on screen (the corner widget): no cast shadow map, lower pixel ratio. */
  compact?: boolean;
}

const DISTANCE = 6.6;
const rise = (k: number) => {
  const v = Math.min(1, Math.max(0, k));
  const base = v * v * v * (v * (v * 6 - 15) + 10);
  const settle = v > 0.62 ? 0.045 * Math.sin(Math.PI * Math.min(1, (v - 0.62) / 0.38)) : 0;
  return base + settle;
};

const smooth = (k: number) => {
  const v = Math.min(1, Math.max(0, k));
  return v * v * (3 - 2 * v);
};

const GiftBox = forwardRef<GiftBoxHandle, GiftBoxProps>(
  (
    {
      children,
      theme = 'dark',
      size = 360,
      grow = 1.2,
      boxColor = '#c8102e',
      ribbonColor = '#f5c518',
      openOnClick = true,
      label = 'Open the gift',
      onOpen,
      onReveal,
      className = '',
      compact = false
    },
    ref
  ) => {
    const hostRef = useRef<HTMLDivElement>(null);
    const contentRef = useRef<HTMLDivElement>(null);
    const engine = useRef<{ open: () => void; reset: () => void; turn: (degrees: number) => void } | null>(null);
    const callbacks = useRef({ onOpen, onReveal, size, grow });
    callbacks.current = { onOpen, onReveal, size, grow };
    const [phase, setPhase] = useState<'closed' | 'opening' | 'open'>('closed');

    useImperativeHandle(ref, () => ({
      open: () => engine.current?.open(),
      reset: () => engine.current?.reset(),
      turn: (degrees: number) => engine.current?.turn(degrees)
    }));

    useEffect(() => {
      const host = hostRef.current;
      const content = contentRef.current;
      if (!host || !content) return undefined;
      const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
      // A 56px box does not need a 3x backing store: one device pixel per CSS pixel keeps it sharp
      // and keeps the corner instance cheap.
      const pixelRatio = compact ? 1 : Math.min(window.devicePixelRatio || 1, 2);
      let gift: any = null;
      let opening: any = null;
      const canvas = document.createElement('canvas');
      canvas.className = 'pointer-events-none absolute inset-0 z-2 block h-full w-full';
      canvas.setAttribute('aria-hidden', 'true');
      host.appendChild(canvas);
      try {
        gift = createGiftScene({
          theme,
          pixelRatio,
          distance: DISTANCE,
          boxColor,
          ribbonColor,
          shadows: !compact
        });
        gift.attach(canvas);
        opening = createOpening(gift);
      } catch {
        gift = null;
      }

      let width = 1;
      let height = 1;
      let raf = 0;
      let last = 0;
      let idleTime = 0;
      let openTime = -1;
      let visible = true;
      // The refusal turns the object itself, not the canvas: the idle owns root.rotation.y, so the
      // turn is an offset added on top of it, eased toward its target every frame.
      const turn = { offset: 0, target: 0 };
      let turnBack = 0;
      const applyTurn = (step: number) => {
        if (!gift) return;
        if (turn.offset !== turn.target) {
          turn.offset += (turn.target - turn.offset) * Math.min(1, step * 11);
          if (Math.abs(turn.target - turn.offset) < 0.002) turn.offset = turn.target;
        }
        if (turn.offset) gift.root.rotation.y += turn.offset;
      };
      let state: 'closed' | 'opening' | 'open' = 'closed';

      const fromFrame = () => {
        const s = Math.min(callbacks.current.size, width * 0.9, height * 0.9);
        return { x: width / 2 - s / 2, y: height / 2 - s / 2, size: s };
      };

      const layout = () => {
        const rect = host.getBoundingClientRect();
        width = Math.max(1, rect.width);
        height = Math.max(1, rect.height);
        if (!gift) return;
        gift.getRenderer().setSize(width, height, false);
        if (state === 'closed')
          opening.start({
            width,
            height,
            time: idleTime,
            from: fromFrame(),
            to: fromFrame(),
            center: [width / 2, height / 2],
            tiles: []
          });
      };

      const toFrame = () => {
        const from = fromFrame();
        const s = Math.min(from.size * Math.max(1, callbacks.current.grow), width, height);
        return { x: from.x + from.size / 2 - s / 2, y: from.y + from.size / 2 - s / 2, size: s };
      };

      const origin = () => {
        const frame = toFrame();
        return `${(frame.x + frame.size / 2).toFixed(1)}px ${(frame.y + frame.size * 0.46).toFixed(1)}px`;
      };

      const show = (t: number) => {
        const k = (t - TIMES.pop - 0.12) / 0.85;
        const scale = 0.08 + 0.92 * rise(k);
        const fade = smooth(k / 0.3);
        content.style.transformOrigin = origin();
        content.style.opacity = fade.toFixed(3);
        content.style.transform = `scale(${scale.toFixed(4)})`;
        canvas.style.opacity = (1 - smooth((t - TIMES.pop - 0.75) / 0.3)).toFixed(3);
      };

      const finish = () => {
        state = 'open';
        setPhase('open');
        content.style.opacity = '1';
        content.style.transform = '';
        canvas.style.opacity = '0';
        callbacks.current.onReveal?.();
      };

      const loop = (now: number) => {
        raf = 0;
        if (!visible || !gift) return;
        // The corner instance only breathes, so it is drawn at 30 fps: half the work for a motion
        // nobody can tell apart at this size. The opening always runs at full rate.
        if (compact && state === 'closed' && last && now - last < 33) {
          raf = requestAnimationFrame(loop);
          return;
        }
        // The opening is a fixed piece of about 3.1 s, so it advances on the wall clock: a slow
        // device drops frames instead of stretching the reveal, and it opens in the same time at
        // 60 fps and at 15 fps. The idle keeps the published capped step, so a stalled tab does
        // not make the box jump when it wakes.
        const elapsed = last ? (now - last) / 1000 : 0;
        const dt = Math.min(0.034, elapsed);
        last = now;
        if (state === 'closed') {
          idleTime += reduce ? 0 : dt;
          opening.renderIdle(idleTime);
          applyTurn(dt);
          raf = requestAnimationFrame(loop);
          return;
        }
        if (state === 'opening') {
          openTime += elapsed;
          const t = Math.min(openTime, OPEN_END + 0.1);
          opening.render(Math.min(t, OPEN_END));
          show(t);
          if (t >= OPEN_END + 0.1) {
            finish();
            return;
          }
          raf = requestAnimationFrame(loop);
        }
      };

      const start = () => {
        if (!raf && visible && gift && state !== 'open') {
          last = 0;
          raf = requestAnimationFrame(loop);
        }
      };

      const open = () => {
        if (state !== 'closed') return;
        callbacks.current.onOpen?.();
        if (!gift || reduce) {
          finish();
          return;
        }
        const from = fromFrame();
        const to = toFrame();
        opening.start({
          width,
          height,
          time: idleTime,
          from,
          to,
          center: [to.x + to.size / 2, to.y + to.size / 2],
          tiles: []
        });
        state = 'opening';
        setPhase('opening');
        openTime = 0;
        start();
      };

      const reset = () => {
        if (state === 'opening') return;
        state = 'closed';
        setPhase('closed');
        content.style.opacity = '0';
        content.style.transform = '';
        canvas.style.opacity = '1';
        if (gift) {
          opening.reset();
          layout();
        }
        start();
      };

      const turnBy = (degrees: number) => {
        if (state !== 'closed') return;
        turn.target = (degrees * Math.PI) / 180;
        window.clearTimeout(turnBack);
        // Held for a beat, then the box comes back to face the reader: a quarter turn and back is
        // the box saying no, and it leaves the widget where it was.
        turnBack = window.setTimeout(() => {
          turn.target = 0;
        }, 520);
        start();
      };

      engine.current = { open, reset, turn: turnBy };
      content.style.opacity = '0';

      const observer = new ResizeObserver(() => {
        layout();
        if (state === 'closed' && gift) opening.renderIdle(idleTime);
      });
      observer.observe(host);
      const io = new IntersectionObserver(entries => {
        visible = entries.some(entry => entry.isIntersecting);
        if (visible) start();
      });
      io.observe(host);
      layout();
      if (gift) {
        opening
          .warm()
          .catch(() => {})
          .then(() => start());
      } else {
        finish();
      }

      return () => {
        cancelAnimationFrame(raf);
        window.clearTimeout(turnBack);
        observer.disconnect();
        io.disconnect();
        engine.current = null;
        if (gift) {
          opening.dispose();
          gift.scene.traverse((object: any) => {
            object.geometry?.dispose();
            const materials = Array.isArray(object.material)
              ? object.material
              : object.material
                ? [object.material]
                : [];
            materials.forEach((material: any) => {
              Object.values(material).forEach((value: any) => value?.isTexture && value.dispose());
              material.dispose();
            });
          });
          gift.scene.environment?.dispose();
          const renderer = gift.getRenderer();
          renderer?.dispose();
          renderer?.forceContextLoss();
        }
        canvas.remove();
        setPhase('closed');
      };
    }, [theme, boxColor, ribbonColor, compact]);

    return (
      <div ref={hostRef} className={`relative h-full w-full ${className}`.trim()}>
        <div
          ref={contentRef}
          className={`absolute inset-0 grid origin-center place-items-center opacity-0 ${phase === 'open' ? '' : 'pointer-events-none'}`.trim()}
          aria-hidden={phase !== 'open'}
        >
          {children}
        </div>
        {phase === 'closed' && openOnClick && (
          <button
            type="button"
            className="absolute top-1/2 left-1/2 z-3 -translate-x-1/2 -translate-y-1/2 cursor-pointer rounded-[28%] border-0 bg-transparent p-0 focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-current"
            style={{ width: size * 0.6, height: size * 0.6 }}
            onClick={() => engine.current?.open()}
            aria-label={label}
          />
        )}
      </div>
    );
  }
);

GiftBox.displayName = 'GiftBox';

export default GiftBox;
