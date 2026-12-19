import React, { useEffect, useState } from 'react';
import { Gift, Loader2, Ticket } from 'lucide-react';
import { OfferCard, OFFER_SIZE_CLASS } from '../components/OfferCard';
import { PublicOffer, getOfferBySlug, getPublishedOffers, pickOfferText, stashPendingOfferCoupon } from '../lib/offers';

interface OffersProps {
  lang: 'ar' | 'en';
  /** Set on #/offer/<slug>: show that one offer and carry its coupon into checkout. */
  slug?: string | null;
  isAuthenticated: boolean;
  onOpenOffer: (slug: string) => void;
  onRequireSignIn: () => void;
  onGoToBilling: () => void;
}

export default function Offers({ lang, slug, isAuthenticated, onOpenOffer, onRequireSignIn, onGoToBilling }: OffersProps) {
  const isAr = lang === 'ar';
  const [offers, setOffers] = useState<PublicOffer[]>([]);
  const [single, setSingle] = useState<PublicOffer | null>(null);
  const [loading, setLoading] = useState(true);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    let active = true;
    setLoading(true);
    setFailed(false);
    const load = slug
      ? getOfferBySlug(slug).then((row) => { if (active) setSingle(row); })
      : getPublishedOffers().then((rows) => { if (active) setOffers(rows); });
    load.catch(() => { if (active) setFailed(true); }).finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [slug]);

  const couponCode = single?.coupon_code || null;

  // Signed-in visitors see the full offer page too; the CTA below hands the
  // coupon to billing, which applies it.
  const handleClaim = () => {
    if (!couponCode) return;
    stashPendingOfferCoupon(couponCode);
    if (isAuthenticated) onGoToBilling();
    else onRequireSignIn();
  };

  if (loading) {
    return <div className="flex min-h-[50vh] items-center justify-center"><Loader2 className="h-8 w-8 animate-spin text-[#007472]" /></div>;
  }

  if (slug) {
    if (failed || !single) {
      return (
        <div dir={isAr ? 'rtl' : 'ltr'} className="mx-auto flex min-h-[50vh] max-w-xl flex-col items-center justify-center gap-3 px-4 text-center">
          <Gift className="h-10 w-10 text-slate-400" />
          <p className="text-lg font-black text-slate-900 dark:text-white">{isAr ? 'هذا العرض غير متاح أو انتهى.' : 'This offer is not available or has ended.'}</p>
          <button type="button" onClick={() => onOpenOffer('')} className="rounded-2xl bg-[#007472] px-5 py-2.5 text-sm font-black text-white">
            {isAr ? 'شاهد كل العروض' : 'See all offers'}
          </button>
        </div>
      );
    }
    const { title } = pickOfferText(single, lang);
    return (
      <div dir={isAr ? 'rtl' : 'ltr'} className="mx-auto w-full max-w-3xl space-y-5 px-4 py-6 sm:px-6">
        <OfferCard offer={{ ...single, size: 'large' }} lang={lang} />
        {couponCode && (
          <div className="flex flex-col items-center gap-3 rounded-3xl border border-[#2AC3BB]/40 bg-[#2AC3BB]/10 p-5 text-center">
            <Ticket className="h-6 w-6 text-[#007472]" />
            <p className="text-sm font-bold text-slate-800 dark:text-slate-100">
              {isAuthenticated
                ? (isAr ? `خصم "${title}" هيتحسب تلقائياً في صفحة الاشتراك.` : `The "${title}" discount applies automatically at checkout.`)
                : (isAr ? `سجّل دخولك وسنفعّل خصم "${title}" تلقائياً.` : `Sign in and we will apply the "${title}" discount automatically.`)}
            </p>
            <button type="button" onClick={handleClaim} className="rounded-2xl bg-[#007472] px-6 py-3 text-sm font-black text-white shadow">
              {isAuthenticated ? (isAr ? 'احصل على الخصم' : 'Get the discount') : (isAr ? 'سجّل الدخول واحصل على الخصم' : 'Sign in to get the discount')}
            </button>
          </div>
        )}
        <div className="text-center">
          <button type="button" onClick={() => onOpenOffer('')} className="text-sm font-black text-[#007472] underline">
            {isAr ? 'كل العروض' : 'All offers'}
          </button>
        </div>
      </div>
    );
  }

  return (
    <div dir={isAr ? 'rtl' : 'ltr'} className="mx-auto w-full max-w-6xl space-y-5 px-4 py-6 sm:px-6">
      <header>
        <h1 className="text-2xl font-black text-slate-900 dark:text-white">{isAr ? 'العروض' : 'Offers'}</h1>
        <p className="mt-1 text-sm font-semibold text-slate-600 dark:text-slate-400">
          {isAr ? 'أحدث العروض والخصومات من كويز سبيس.' : 'The latest deals and discounts from Quiz Space.'}
        </p>
      </header>
      {failed ? (
        <p className="rounded-2xl bg-red-50 p-4 text-sm font-bold text-red-700 dark:bg-red-950/40 dark:text-red-300">
          {isAr ? 'تعذر تحميل العروض. حاول مرة أخرى.' : 'Could not load offers. Please try again.'}
        </p>
      ) : offers.length === 0 ? (
        <div className="flex min-h-[40vh] flex-col items-center justify-center gap-2 text-center text-slate-500">
          <Gift className="h-10 w-10" />
          <p className="text-sm font-black">{isAr ? 'لا توجد عروض الآن. ترقّب قريباً!' : 'No offers right now. Check back soon!'}</p>
        </div>
      ) : (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-6">
          {offers.map((offer) => (
            <div key={offer.id} className={OFFER_SIZE_CLASS[offer.size] || OFFER_SIZE_CLASS.medium}>
              <OfferCard offer={offer} lang={lang} onOpen={() => onOpenOffer(offer.slug)} />
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
