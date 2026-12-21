import React, { useEffect, useMemo, useRef, useState } from 'react';
import { X, Download, Share2, Check, Loader2 } from 'lucide-react';
import { showToast } from './Toast';
import { useAuth } from '../context/AuthContext';
import { resolveProfileImageUrl } from '../constants/profileAssets';
import {
  STORY_CARD_BACKGROUNDS,
  STORY_CARD_HEIGHT,
  STORY_CARD_LOGO_URL,
  STORY_CARD_WIDTH,
  drawStoryCard,
  loadCardImage,
  prepareStoryCardFonts,
} from '../lib/storyCard';

export interface StoryCardModalProps {
  isOpen: boolean;
  onClose: () => void;
  quizTitle: string;
  score: number;
  totalQuestions: number;
  /** Questions with a final verdict; the card reports against these while anything is pending. */
  objectiveTotal?: number;
  userName: string;
  userPhoto?: string | null;
  activeFrameUrl?: string | null;
  lang?: 'ar' | 'en';
  quizId?: string;
  /** True while an essay still waits for the creator: the card must not print a final percentage. */
  pending?: boolean;
}

export const StoryCardModal: React.FC<StoryCardModalProps> = ({
  isOpen,
  onClose,
  quizTitle,
  score,
  totalQuestions,
  objectiveTotal,
  userName,
  userPhoto,
  activeFrameUrl,
  lang = 'ar',
  quizId,
  pending = false,
}) => {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const { user } = useAuth();
  const isAr = lang === 'ar';

  const [backgroundId, setBackgroundId] = useState(STORY_CARD_BACKGROUNDS[0].id);
  const [isExporting, setIsExporting] = useState(false);
  const [assets, setAssets] = useState<{
    logo: HTMLImageElement | null;
    photo: HTMLImageElement | null;
    frame: HTMLImageElement | null;
    background: HTMLImageElement | null;
    fontsReady: boolean;
  }>({ logo: null, photo: null, frame: null, background: null, fontsReady: false });

  const photoSource = useMemo(() => {
    const raw = userPhoto || user?.photoURL || '';
    return raw ? resolveProfileImageUrl(raw) : '';
  }, [userPhoto, user?.photoURL]);

  const selectedBackground = useMemo(
    () => STORY_CARD_BACKGROUNDS.find((bg) => bg.id === backgroundId) || STORY_CARD_BACKGROUNDS[0],
    [backgroundId],
  );

  const quizUrl = typeof window !== 'undefined'
    ? `${window.location.origin}${window.location.pathname}?quizId=${quizId || ''}`
    : '';

  // Fonts, the brand mark and the user's own photo only need loading once per open.
  useEffect(() => {
    if (!isOpen) return;
    let cancelled = false;
    (async () => {
      await prepareStoryCardFonts();
      const [logo, photo, frame] = await Promise.all([
        loadCardImage(STORY_CARD_LOGO_URL),
        photoSource ? loadCardImage(photoSource) : Promise.resolve(null),
        activeFrameUrl ? loadCardImage(activeFrameUrl) : Promise.resolve(null),
      ]);
      if (cancelled) return;
      setAssets((prev) => ({ ...prev, logo, photo, frame, fontsReady: true }));
    })();
    return () => {
      cancelled = true;
    };
  }, [isOpen, photoSource, activeFrameUrl]);

  // The chosen background, loaded before it is drawn so the export never races it.
  useEffect(() => {
    if (!isOpen) return;
    let cancelled = false;
    (async () => {
      const image = await loadCardImage(selectedBackground.url);
      if (cancelled) return;
      setAssets((prev) => ({ ...prev, background: image }));
    })();
    return () => {
      cancelled = true;
    };
  }, [isOpen, selectedBackground.url]);

  // The on-screen canvas is the export canvas: same pixels, no second renderer.
  useEffect(() => {
    if (!isOpen || !assets.fontsReady) return;
    const canvas = canvasRef.current;
    if (!canvas) return;
    drawStoryCard(canvas, {
      userName,
      quizTitle,
      score,
      pending,
      objectiveTotal,
      totalQuestions,
      lang,
      background: assets.background,
      photo: assets.photo,
      logo: assets.logo,
      frame: assets.frame,
    });
  }, [
    isOpen,
    assets.fontsReady,
    assets.background,
    assets.photo,
    assets.logo,
    assets.frame,
    userName,
    quizTitle,
    score,
    totalQuestions,
    lang,
  ]);

  if (!isOpen) return null;

  const handleDownloadImage = async () => {
    const canvas = canvasRef.current;
    if (!canvas || isExporting) return;
    setIsExporting(true);
    try {
      const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/png'));
      if (!blob) throw new Error('Canvas produced no image');
      const objectUrl = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = objectUrl;
      link.download = `quizspace-achievement-${Date.now()}.png`;
      link.rel = 'noopener';
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.setTimeout(() => URL.revokeObjectURL(objectUrl), 15_000);
      showToast('success', isAr ? 'تم تحميل بطاقة الإنجاز!' : 'Achievement card downloaded!');
    } catch (err) {
      console.error('[StoryCard] export failed', err);
      showToast('error', isAr ? 'تعذر تصدير الصورة.' : 'Failed to export the card.');
    } finally {
      setIsExporting(false);
    }
  };

  const handleCopyLink = () => {
    if (!quizUrl) return;
    navigator.clipboard.writeText(quizUrl);
    showToast('success', isAr ? 'تم نسخ رابط الاختبار!' : 'Quiz link copied to clipboard!');
  };

  return (
    <div
      dir={isAr ? 'rtl' : 'ltr'}
      className="fixed inset-0 z-[100] flex items-center justify-center bg-black/80 p-4 backdrop-blur-md overflow-y-auto"
      role="dialog"
      aria-modal="true"
      aria-label={isAr ? 'بطاقة الإنجاز' : 'Achievement card'}
    >
      <div className="relative my-auto flex w-full max-w-sm flex-col items-center">
        <button
          type="button"
          onClick={onClose}
          className="absolute -top-12 end-0 flex h-10 w-10 items-center justify-center rounded-full bg-white/10 text-white backdrop-blur-md transition hover:bg-white/20"
          title={isAr ? 'إغلاق' : 'Close'}
          aria-label={isAr ? 'إغلاق' : 'Close'}
        >
          <X className="h-5 w-5" />
        </button>

        <div className="relative w-full overflow-hidden rounded-[32px] border border-[#2AC3BB]/30 shadow-2xl">
          <canvas
            ref={canvasRef}
            width={STORY_CARD_WIDTH}
            height={STORY_CARD_HEIGHT}
            className="block h-auto w-full"
            aria-label={isAr ? 'معاينة بطاقة الإنجاز' : 'Achievement card preview'}
          />
        </div>

        {/* Background choice */}
        <div className="mt-4 w-full">
 <p className="mb-2 text-[11px] font-black uppercase text-white/60">
            {isAr ? 'اختار الخلفية' : 'Pick a background'}
          </p>
          <div className="grid grid-cols-4 gap-2">
            {STORY_CARD_BACKGROUNDS.map((bg) => {
              const active = bg.id === backgroundId;
              return (
                <button
                  key={bg.id}
                  type="button"
                  onClick={() => setBackgroundId(bg.id)}
                  aria-pressed={active}
                  aria-label={isAr ? bg.labelAr : bg.labelEn}
                  title={isAr ? bg.labelAr : bg.labelEn}
                  className={`relative aspect-[9/16] overflow-hidden rounded-xl border-2 transition ${
                    active
                      ? 'border-[#2AC3BB] ring-2 ring-[#2AC3BB]/40'
                      : 'border-white/15 opacity-80 hover:opacity-100'
                  }`}
                >
                  <img
                    src={bg.url}
                    alt=""
                    loading="lazy"
                    className="h-full w-full object-cover"
                  />
                  {active && (
                    <span className="absolute inset-0 flex items-center justify-center bg-black/25">
                      <span className="flex h-6 w-6 items-center justify-center rounded-full bg-[#2AC3BB] text-[#031717]">
                        <Check className="h-4 w-4" strokeWidth={3} />
                      </span>
                    </span>
                  )}
                </button>
              );
            })}
          </div>
        </div>

        <div className="mt-3 flex w-full gap-2.5">
          <button
            type="button"
            disabled={isExporting}
            onClick={handleDownloadImage}
            className="flex min-h-11 flex-1 items-center justify-center gap-2 rounded-2xl bg-[#EE8361] px-4 py-2.5 text-xs font-black text-[#031717] shadow-lg shadow-[#EE8361]/25 transition hover:brightness-105 active:scale-98 disabled:opacity-50"
          >
            {isExporting ? <Loader2 className="h-4 w-4 animate-spin" /> : <Download className="h-4 w-4" />}
            <span>{isAr ? 'تحميل الصورة (PNG)' : 'Download image (PNG)'}</span>
          </button>
          <button
            type="button"
            onClick={handleCopyLink}
            className="flex min-h-11 items-center justify-center gap-2 rounded-2xl border border-white/20 bg-white/10 px-4 py-2.5 text-xs font-black text-[#FCF6EE] transition hover:bg-white/20"
            title={isAr ? 'نسخ الرابط' : 'Copy link'}
            aria-label={isAr ? 'نسخ الرابط' : 'Copy link'}
          >
            <Share2 className="h-4 w-4" />
          </button>
        </div>
      </div>
    </div>
  );
};

export default StoryCardModal;
