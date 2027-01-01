import { useEffect, useState } from 'react';

const QUERY = '(prefers-reduced-motion: reduce)';
import { motionReduced } from '../lib/motionPreference';

export function usePrefersReducedMotion(): boolean {
  const [reduced, setReduced] = useState(() =>
    typeof window !== 'undefined' ? motionReduced() : false,
  );
  useEffect(() => {
    if (typeof window.matchMedia !== 'function') return;
    const media = window.matchMedia(QUERY);
    const onChange = () => setReduced(motionReduced());
    const onMotion = () => setReduced(motionReduced());
    window.addEventListener('quizspace-motion-updated', onMotion);
    media.addEventListener?.('change', onChange);
    return () => { media.removeEventListener?.('change', onChange); window.removeEventListener('quizspace-motion-updated', onMotion); };
  }, []);
  return reduced;
}
