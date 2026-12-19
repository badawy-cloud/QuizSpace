import React from 'react';

/** Poster image with an optional muted looping clip. The clip loads only when visible and never on
 * data saver, slow connections or reduced motion, so it stays light. */
function canPlayClip(): boolean {
  if (typeof window === 'undefined') return false;
  if (window.matchMedia?.('(prefers-reduced-motion: reduce)').matches) return false;
  const c = (navigator as unknown as { connection?: { saveData?: boolean; effectiveType?: string } }).connection;
  if (c?.saveData) return false;
  if (c?.effectiveType && /(^|-)2g$/.test(c.effectiveType)) return false;
  return true;
}

export default function ArtClip({ poster, video, className = '', fit = 'cover', bg, fade = false }: { poster: string; video?: string; className?: string; fit?: 'cover' | 'contain'; bg?: string; fade?: boolean }) {
  const ref = React.useRef<HTMLDivElement>(null);
  const [visible, setVisible] = React.useState(false);
  React.useEffect(() => {
    if (!video || !ref.current || !canPlayClip()) return;
    if (typeof IntersectionObserver === 'undefined') { setVisible(true); return; }
    const io = new IntersectionObserver(([e]) => setVisible(e.isIntersecting), { rootMargin: '120px' });
    io.observe(ref.current);
    return () => io.disconnect();
  }, [video]);
  const fitClass = fit === 'cover' ? 'object-cover' : 'object-contain';
  return (
    <div
      ref={ref}
      className={`${/\babsolute\b/.test(className) ? '' : 'relative'} overflow-hidden ${className}`}
      style={{ background: bg, ...(fade ? { WebkitMaskImage: 'radial-gradient(closest-side, #000 72%, transparent 100%)', maskImage: 'radial-gradient(closest-side, #000 72%, transparent 100%)' } : null) }}
      aria-hidden="true"
    >
      <img src={poster} alt="" loading="lazy" decoding="async" className={`absolute inset-0 h-full w-full ${fitClass}`} />
      {video && visible && (
        <video key={video} src={video} poster={poster} autoPlay muted loop playsInline preload="metadata" className={`absolute inset-0 h-full w-full ${fitClass}`} />
      )}
    </div>
  );
}
