import React, { useEffect, useRef, useState } from 'react';
import { FormattedText } from './CosmoMarkdown';
import { type CosmoPalette } from './CosmoPalette';

export interface CosmoTypewriterProps {
  fullText: string;
  theme: CosmoPalette;
  isStreaming?: boolean;
  speedMs?: number;
  onDrainComplete?: () => void;
  /** Characters already shown before this component mounted (continues a stream without restarting). */
  startAt?: number;
  onReveal?: (length: number) => void;
}

const prefersReducedMotion = () => typeof window !== 'undefined' && typeof window.matchMedia === 'function' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

export function useTypewriterBuffer(targetText: string, speedMs: number = 14, startAt?: number, onReveal?: (length: number) => void): string {
  // If targetText is empty, start empty; otherwise start with first char for instant reactivity
  const [displayedText, setDisplayedText] = useState(() => prefersReducedMotion() ? targetText : targetText ? targetText.slice(0, Math.max(1, Math.min(startAt ?? 1, targetText.length))) : '');
  const displayedLengthRef = useRef(displayedText.length);
  const targetTextRef = useRef(targetText);
  targetTextRef.current = targetText;
  const onRevealRef = useRef(onReveal);
  onRevealRef.current = onReveal;

  useEffect(() => {
    let lastTime = performance.now();
    let rafId: number;

    const tick = (now: number) => {
      const targetLen = targetTextRef.current.length;
      const currentLen = displayedLengthRef.current;

      if (currentLen < targetLen) {
        const delta = now - lastTime;
        const lag = targetLen - currentLen;
        // Adaptive catch-up: if chunks arrive fast, consume more characters per frame
        // One character per tick normally; only speed up when far behind so long replies still finish.
        const charsToAdvance = lag > 600 ? 5 : lag > 300 ? 3 : lag > 120 ? 2 : 1;
        const effectiveInterval = Math.max(4, speedMs / charsToAdvance);

        if (delta >= effectiveInterval) {
          const nextLen = Math.min(targetLen, currentLen + charsToAdvance);
          displayedLengthRef.current = nextLen;
          setDisplayedText(targetTextRef.current.slice(0, nextLen));
          onRevealRef.current?.(nextLen);
          lastTime = now;
        }
        rafId = requestAnimationFrame(tick);
      } else if (currentLen > targetLen) {
        displayedLengthRef.current = targetLen;
        setDisplayedText(targetTextRef.current);
      }
    };

    rafId = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(rafId);
  }, [targetText, speedMs]);

  return displayedText;
}

export function CosmoTypewriter({
  fullText,
  theme,
  isStreaming = true,
  speedMs = 14,
  startAt,
  onReveal,
}: CosmoTypewriterProps) {
  const displayedText = useTypewriterBuffer(fullText, speedMs, startAt, onReveal);

  return (
    <div className="relative">
      <FormattedText text={displayedText} fg={theme.FG} theme={theme} />
      {isStreaming && (
        <span
          className="inline-block w-2 h-4 bg-[#2AC3BB] animate-pulse ml-1 align-middle rounded-xs"
          aria-hidden="true"
        />
      )}
    </div>
  );
}
