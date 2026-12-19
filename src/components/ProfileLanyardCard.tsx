import React from 'react';
import { createPortal } from 'react-dom';
import { ArrowLeft, ArrowRight } from 'lucide-react';
import { buildLanyardArtwork, type LanyardArtwork } from '../lib/lanyardArtwork';
import { lazyWithChunkRecovery } from '../lib/lazyChunk';

// Three.js stays out of the main bundle: it downloads only when a card opens.
const Lanyard = lazyWithChunkRecovery(() => import('./react-bits/Lanyard.jsx'), 'lanyard');

function hasWebGL(): boolean {
  try {
    const canvas = document.createElement('canvas');
    const context = canvas.getContext('webgl2') || canvas.getContext('webgl');
    context?.getExtension('WEBGL_lose_context')?.loseContext();
    return Boolean(context);
  } catch {
    return false;
  }
}

/**
 * Full-screen 3D lanyard VIP card for a profile. Rendered in a portal so it
 * sits above every page layer; the back button, Esc or a tap on the dim
 * backdrop closes it.
 */
export default function ProfileLanyardCard({
  photoUrl,
  name,
  role,
  level,
  profileUrl,
  lang,
  onClose,
}: {
  photoUrl: string;
  name: string;
  role: string;
  level: string;
  profileUrl: string;
  lang: 'ar' | 'en';
  onClose: () => void;
}) {
  const isAr = lang === 'ar';
  const [artwork, setArtwork] = React.useState<LanyardArtwork | null>(null);
  const [failed, setFailed] = React.useState(false);
  const webgl = React.useMemo(() => hasWebGL(), []);
  const reducedMotion = React.useMemo(
    () => window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false,
    []
  );

  React.useEffect(() => {
    let alive = true;
    buildLanyardArtwork(photoUrl, {
      name,
      role,
      level,
      scan: isAr ? 'امسح لزيارة الملف الشخصي' : 'Scan to view profile',
      profileUrl,
      host: new URL(profileUrl).host,
    })
      .then((art) => { if (alive) setArtwork(art); })
      .catch(() => { if (alive) setFailed(true); });
    return () => { alive = false; };
  }, [photoUrl, name, role, level, profileUrl, isAr]);

  React.useEffect(() => {
    const onKey = (event: KeyboardEvent) => { if (event.key === 'Escape') onClose(); };
    document.addEventListener('keydown', onKey);
    const previous = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.removeEventListener('keydown', onKey);
      document.body.style.overflow = previous;
    };
  }, [onClose]);

  const BackIcon = isAr ? ArrowRight : ArrowLeft;
  const showCard = webgl && artwork && !failed;

  return createPortal(
    <div
      className="fixed inset-0 z-[1400] bg-slate-950/85 backdrop-blur-md"
      style={{ animation: 'lanyard-in 260ms ease-out' }}
      dir={isAr ? 'rtl' : 'ltr'}
      role="dialog"
      aria-modal="true"
      aria-label={isAr ? 'كارت VIP' : 'VIP card'}
    >
      <style>{'@keyframes lanyard-in{from{opacity:0;transform:scale(.96)}to{opacity:1;transform:scale(1)}}'}</style>
      <button
        type="button"
        onClick={onClose}
        className="absolute z-10 inline-flex min-h-11 items-center gap-2 rounded-full border border-white/20 bg-white/10 px-4 py-2 text-sm font-black text-white shadow-lg backdrop-blur transition hover:bg-white/20 active:scale-95"
        style={{ top: 'max(1rem, env(safe-area-inset-top))', insetInlineStart: '1rem' }}
        aria-label={isAr ? 'رجوع' : 'Back'}
      >
        <BackIcon className="h-4 w-4" />
        {isAr ? 'رجوع' : 'Back'}
      </button>

      <div className="h-full w-full">
        {showCard ? (
          <React.Suspense fallback={<div className="grid h-full place-items-center text-sm font-bold text-white/70">{isAr ? 'جاري التحميل...' : 'Loading...'}</div>}>
            <Lanyard
              frontImage={artwork.front}
              backImage={artwork.back}
              strapImage={artwork.strap}
              cardColor={artwork.cardColor}
              strapColor={artwork.strapColor}
              cornerRadius={0.12}
              metal="gold"
              finish="glossy"
              breeze={0}
              intro={!reducedMotion}
              interactive={!reducedMotion}
              style={{}}
            />
          </React.Suspense>
        ) : artwork ? (
          <div className="grid h-full place-items-center p-6">
            <img src={artwork.front} alt={name} className="max-h-[80dvh] w-auto max-w-full rounded-2xl object-contain shadow-2xl" />
          </div>
        ) : (
          <div className="grid h-full place-items-center text-sm font-bold text-white/70">{isAr ? 'جاري التحميل...' : 'Loading...'}</div>
        )}
      </div>
    </div>,
    document.body
  );
}
