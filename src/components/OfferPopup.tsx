import React from 'react';
import { X } from 'lucide-react';
import { OfferCard } from './OfferCard';
import { PublicOffer, pickOfferText } from '../lib/offers';

interface OfferPopupProps {
  offer: PublicOffer;
  lang: 'ar' | 'en';
  /** Close (X or backdrop). Caller remembers the offer as seen on this device. */
  onClose: () => void;
  /** Enter the offer: image tap or the CTA button. Caller also marks the offer seen. */
  onOpen: (slug: string) => void;
}

/** One-time popup shown on app open for a published offer this device has not seen yet. */
export function OfferPopup({ offer, lang, onClose, onOpen }: OfferPopupProps) {
  const isAr = lang === 'ar';
  const { title } = pickOfferText(offer, lang);

  React.useEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') onClose();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  return (
    <div
      className="fixed inset-0 z-[1000] flex items-center justify-center bg-slate-900/60 p-4 backdrop-blur-sm"
      dir={isAr ? 'rtl' : 'ltr'}
      role="dialog"
      aria-modal="true"
      aria-label={title}
      onClick={onClose}
    >
      <div
        className="relative max-h-[90dvh] w-full max-w-md overflow-y-auto overscroll-contain rounded-3xl bg-white shadow-2xl dark:bg-slate-900 [scrollbar-width:thin]"
        onClick={(event) => event.stopPropagation()}
      >
        <div className="sticky top-3 z-10 -mb-12 flex h-9 justify-end pe-3">
          <button
            type="button"
            onClick={onClose}
            aria-label={isAr ? 'إغلاق' : 'Close'}
            className="flex h-9 w-9 items-center justify-center rounded-full bg-slate-900/50 text-white shadow transition hover:bg-slate-900/70"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
        <OfferCard offer={{ ...offer, size: 'large' }} lang={lang} onOpen={() => onOpen(offer.slug)} />
        <div className="p-4 pt-3">
          <button
            type="button"
            onClick={() => onOpen(offer.slug)}
            className="inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-2xl bg-[#007472] px-4 text-sm font-black text-white shadow transition hover:brightness-110"
          >
            {isAr ? 'شاهد العرض' : 'View offer'}
          </button>
        </div>
      </div>
    </div>
  );
}
