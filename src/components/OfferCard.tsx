import React from 'react';
import { Gift, Percent } from 'lucide-react';
import { OfferSize, PublicOffer, pickOfferText } from '../lib/offers';

export const OFFER_SIZE_CLASS: Record<OfferSize, string> = {
  small: 'md:col-span-2',
  medium: 'md:col-span-3',
  large: 'md:col-span-6',
};

const IMAGE_HEIGHT: Record<OfferSize, string> = {
  small: 'h-32',
  medium: 'h-44',
  large: 'h-56 sm:h-72',
};

// Offer copy is written in Arabic with Latin brand names, numbers and punctuation inline. Left to
// the browser, those runs drag the sentence end to the wrong side and strand "!" or "%" away from
// the word they belong to. Each Latin/number run is isolated so it keeps its own direction and the
// Arabic around it stays in reading order.
const LATIN_RUN = /[A-Za-z0-9][A-Za-z0-9%.,:/#@&+_!?=-]*/g;
function isolateLatinRuns(text: string): React.ReactNode[] {
  const parts: React.ReactNode[] = [];
  let last = 0;
  let key = 0;
  LATIN_RUN.lastIndex = 0;
  let match: RegExpExecArray | null;
  while ((match = LATIN_RUN.exec(text)) !== null) {
    if (match.index > last) parts.push(text.slice(last, match.index));
    parts.push(<bdi key={key++} dir="ltr">{match[0]}</bdi>);
    last = match.index + match[0].length;
  }
  if (last < text.length) parts.push(text.slice(last));
  return parts;
}

interface OfferCardProps {
  offer: Pick<PublicOffer, 'title_ar' | 'title_en' | 'body_ar' | 'body_en' | 'image_url' | 'size' | 'discount_percent' | 'has_coupon'>;
  lang: 'ar' | 'en';
  onOpen?: () => void;
  badge?: string;
}

export function OfferCard({ offer, lang, onOpen, badge }: OfferCardProps) {
  const { title, body } = pickOfferText(offer, lang);
  const size = offer.size || 'medium';
  const Wrapper: any = onOpen ? 'button' : 'div';
  return (
    <Wrapper
      type={onOpen ? 'button' : undefined}
      onClick={onOpen}
      className={`group relative flex w-full flex-col overflow-hidden rounded-3xl border border-slate-200/80 bg-white text-start shadow-sm transition dark:border-slate-800 dark:bg-slate-900 ${onOpen ? 'hover:-translate-y-0.5 hover:shadow-lg' : ''}`}
      data-offer-size={size}
    >
      <div className={`relative w-full overflow-hidden bg-gradient-to-br from-[#007472] via-[#2AC3BB] to-[#EE8361] ${IMAGE_HEIGHT[size]}`}>
        {offer.image_url ? (
          <img src={offer.image_url} alt={title} loading="lazy" className="h-full w-full object-cover" />
        ) : (
          <div className="flex h-full w-full items-center justify-center text-white/90"><Gift className="h-10 w-10" /></div>
        )}
        {(badge || (offer.has_coupon && offer.discount_percent)) && (
          <span className="absolute end-3 top-3 inline-flex items-center gap-1 rounded-full bg-[#EE8361] px-3 py-1 text-xs font-black text-white shadow">
            {offer.discount_percent ? <><Percent className="h-3 w-3" />{offer.discount_percent}</> : badge}
          </span>
        )}
      </div>
      <div className="space-y-1.5 p-4">
        <h3 dir={lang === 'ar' ? 'rtl' : 'ltr'} className="text-base font-black text-slate-900 dark:text-white">{isolateLatinRuns(title)}</h3>
        {body && <p dir={lang === 'ar' ? 'rtl' : 'ltr'} className="whitespace-pre-wrap text-sm font-semibold leading-relaxed text-slate-600 dark:text-slate-300">{isolateLatinRuns(body)}</p>}
      </div>
    </Wrapper>
  );
}
