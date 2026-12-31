import React, { useEffect, useRef, useState } from 'react';
import { FormattedText } from './CosmoMarkdown';
import { type CosmoPalette } from './CosmoPalette';
import { usePrefersReducedMotion } from '../../hooks/usePrefersReducedMotion';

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

export function useTypewriterBuffer(targetText: string, speedMs: number = 14, startAt?: number, onReveal?: (length: number) => void): string {
  const reducedMotion = usePrefersReducedMotion();
  // If targetText is empty, start empty; otherwise start with first char for instant reactivity
  const [displayedText, setDisplayedText] = useState(() => reducedMotion ? targetText : targetText ? targetText.slice(0, Math.max(1, Math.min(startAt ?? 1, targetText.length))) : '');
  const displayedLengthRef = useRef(displayedText.length);
  const targetTextRef = useRef(targetText);
  targetTextRef.current = targetText;
  const onRevealRef = useRef(onReveal);
  onRevealRef.current = onReveal;

  useEffect(() => {
    if (reducedMotion) {
      // Reduced motion (including toggled mid-stream): the whole reply at
      // once, no typing effect to sit through.
      displayedLengthRef.current = targetTextRef.current.length;
      setDisplayedText(targetTextRef.current);
      onRevealRef.current?.(targetTextRef.current.length);
      return;
    }
    // The reply usually arrives whole (the gateway answers at once), so a
    // slow reveal is a second wait after the real one. A large backlog
    // shows at once; a medium one drains linearly against a 500ms
    // deadline. (Advancing lag/42 per frame was exponential decay on the
    // shrinking backlog: ~3s for 2,000 chars, not the claimed 700ms.)
    const fromLen = displayedLengthRef.current;
    const toLen = targetTextRef.current.length;
    if (toLen - fromLen > 400) {
      displayedLengthRef.current = toLen;
      setDisplayedText(targetTextRef.current);
      onRevealRef.current?.(toLen);
      return;
    }
    let lastTime = performance.now();
    const drainStart = lastTime;
    let rafId: number;

    const tick = (now: number) => {
      const targetLen = targetTextRef.current.length;
      const currentLen = displayedLengthRef.current;

      if (currentLen < targetLen) {
        const lag = targetLen - currentLen;
        const deadlineLen = fromLen + Math.ceil((toLen - fromLen) * Math.min(1, (now - drainStart) / 500));
        const gentleLen = now - lastTime >= speedMs ? currentLen + 1 : currentLen;
        const nextLen = Math.min(targetLen, Math.max(deadlineLen, gentleLen, lag > 42 ? currentLen + Math.ceil(lag / 8) : currentLen));
        if (nextLen > currentLen) {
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
  }, [targetText, speedMs, reducedMotion]);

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
          className="ml-1 inline-block h-4 w-2 rounded-xs bg-[#2AC3BB] align-middle motion-safe:animate-pulse"
          aria-hidden="true"
        />
      )}
    </div>
  );
}
