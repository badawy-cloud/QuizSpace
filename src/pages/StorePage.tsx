import * as React from 'react';
import { ArrowLeft, Gamepad2, Store, Trophy } from 'lucide-react';
import { getRewardsSummary } from '../lib/db';
import { IndependentStore, type StoreRewards } from '../components/IndependentStore';
import { ArcadeHub } from '../components/rewards/ArcadeHub';
import { CouponBar } from '../components/rewards/CouponBar';
import StarsShelf from '../components/rewards/StarsShelf';
import { getActiveDisplayCoupon, type DisplayCoupon } from '../lib/couponDisplay';
import { useCouponBarVisibility } from '../lib/useCouponBarVisibility';
import ArtClip from '../components/ArtClip';
import { artBg, themePosterUrl, themeVideoUrl } from '../lib/levelArt';

type StorePageProps = {
  userId: string;
  userName?: string;
  isPremium?: boolean;
  planName?: string;
  lang: 'ar' | 'en';
  onNavigate: (tab: string) => void;
  initialView?: 'games' | 'store';
};

export default function StorePage({
  userId,
  userName,
  isPremium,
  planName,
  lang,
  onNavigate,
  initialView = 'games',
}: StorePageProps) {
  const isAr = lang === 'ar';
  const [viewMode, setViewMode] = React.useState<'games' | 'store'>(initialView);
  const [rewards, setRewards] = React.useState<StoreRewards>({ points: 0, coins: 0, dailyStreak: 0 });
  // The one coupon this page advertises. Null means the database has none that can
  // still be redeemed, and then the bar does not exist at all.
  const [coupon, setCoupon] = React.useState<DisplayCoupon | null>(null);
  const [couponBarVisible] = useCouponBarVisibility();

  React.useEffect(() => {
    let active = true;
    void getActiveDisplayCoupon(lang).then((row) => {
      if (active) setCoupon(row);
    });
    return () => {
      active = false;
    };
  }, [lang]);

  React.useEffect(() => {
    setViewMode(initialView);
  }, [initialView]);

  const refresh = React.useCallback(async () => {
    if (!userId || userId.startsWith('user-')) return;
    const summary = await getRewardsSummary(userId);
    // getRewardsSummary reports a failed read instead of pretending the wallet is empty.
    setRewards({
      points: summary?.points || 0,
      coins: summary?.coins || 0,
      dailyStreak: summary?.dailyStreak || 0,
      failed: Boolean(summary?.loadFailed),
    });
  }, [userId]);

  React.useEffect(() => {
    void refresh();
  }, [refresh]);

  return (
    <main className="mx-auto w-full max-w-7xl px-4 pb-14 pt-3 sm:px-6 sm:pt-5 lg:px-10" dir={isAr ? 'rtl' : 'ltr'}>
      {/* Coupon ticker: full width, above the page content, and only while a coupon is live. */}
      <CouponBar
        coupon={coupon}
        lang={lang}
        visible={couponBarVisible}
        onOpenBilling={() => onNavigate('billing')}
        className="-mx-4 sm:-mx-6 lg:-mx-10"
      />

      {/* Header Hub */}
      <div className="qs-bleed-glow mb-4 sm:mb-6">
      <header className="dark qs-bleed-hero overflow-hidden rounded-3xl border border-[#2AC3BB]/30 p-4 text-white sm:rounded-[2rem] sm:p-8">
        <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
          <div data-guide="store-head">
            <h1 className="text-2xl font-black tracking-tight sm:text-4xl text-white">
              {viewMode === 'games'
                ? (isAr ? 'مركز المكافآت والألعاب' : 'Rewards & Arcade')
                : (isAr ? 'متجر الإطارات والباقات' : 'Store & Frames')}
            </h1>
            <p className="mt-1.5 max-w-2xl text-sm leading-6 text-teal-50/90 sm:mt-2 sm:leading-7">
              {viewMode === 'games'
                ? (isAr
                    ? `العب واجمع النقاط والعملات، دور عجلة الحظ، حل الألغاز واكسب الشارات — أهلاً ${userName || ''}`
                    : `Play mini-games, spin the wheel, solve word puzzles, and claim daily gifts — welcome ${userName || ''}`)
                : (isAr
                    ? `إطارات الملف الشخصي الحصرية وحزم نقاط المكافآت — أهلاً ${userName || ''}`
                    : `Exclusive profile frames and reward points packages — welcome ${userName || ''}`)}
            </p>
          </div>
          <ArtClip
            poster={themePosterUrl(viewMode === 'games' ? 'arcade' : 'rewards')}
            video={themeVideoUrl(viewMode === 'games' ? 'arcade' : 'rewards')}
            bg={artBg(viewMode === 'games' ? 'arcade' : 'rewards')}
            fade
            className="hidden h-44 w-36 shrink-0 sm:block"
          />
          <div className="flex flex-wrap items-center gap-2.5">
            <button
              type="button"
              onClick={() => onNavigate('customization')}
              className="inline-flex min-h-11 items-center justify-center gap-2 rounded-2xl border border-white/25 bg-white/15 px-4 py-2.5 text-xs font-black text-white transition hover:bg-white/25 cursor-pointer backdrop-blur-xs"
            >
              <ArrowLeft className="h-4 w-4 rtl:rotate-180" />
              {isAr ? 'تخصيص الملف' : 'Profile customization'}
            </button>
          </div>
        </div>

        {/* Interactive Mode Switcher Tabs */}
        <div className="mt-3 grid grid-cols-1 gap-2 border-t border-white/15 pt-2 sm:mt-6 sm:flex sm:flex-wrap sm:gap-2.5 sm:pt-4">
          <button
            type="button"
            onClick={() => setViewMode('games')}
            className={`inline-flex w-full items-center justify-center gap-2 rounded-2xl px-4 py-2 text-xs font-black transition-all cursor-pointer sm:w-auto sm:py-2.5 sm:justify-start sm:px-5 ${
              viewMode === 'games'
                ? 'bg-[#2AC3BB] text-[#04211f] shadow-lg shadow-[#2AC3BB]/25 scale-102 ring-2 ring-[#2AC3BB]/50'
                : 'bg-black/25 text-white/90 hover:bg-black/35 hover:text-white'
            }`}
          >
            <Gamepad2 className="h-4 w-4 shrink-0 text-[#EE8361]" />
            <span className="min-w-0 truncate">{isAr ? 'مركز المكافآت والألعاب المصغرة' : 'Rewards & Arcade Games'}</span>
            <span
              className={`ms-auto shrink-0 rounded-full px-2 py-0.5 text-[10px] font-black sm:ms-0 sm:text-xs ${
                viewMode === 'games'
                  ? 'bg-[#FCF6EE]/90 text-[#031717]'
                  : 'bg-[#EE8361]/20 text-[#031717]'
              }`}
            >
              {isAr ? 'جديد' : 'NEW'}
            </span>
          </button>

          <button
            type="button"
            onClick={() => setViewMode('store')}
            className={`inline-flex w-full items-center justify-center gap-2 rounded-2xl px-4 py-2 text-xs font-black transition-all cursor-pointer sm:w-auto sm:py-2.5 sm:justify-start sm:px-5 ${
              viewMode === 'store'
                ? 'bg-[#2AC3BB] text-[#04211f] shadow-lg shadow-[#2AC3BB]/25 scale-102 ring-2 ring-[#2AC3BB]/50'
                : 'bg-black/25 text-white/90 hover:bg-black/35 hover:text-white'
            }`}
          >
            <Store className="h-4 w-4 shrink-0 text-[#2AC3BB]" />
            <span className="min-w-0 truncate">{isAr ? 'متجر الإطارات والباقات' : 'Frames & Store Catalog'}</span>
          </button>
        </div>
      </header>
      </div>

      {/* Content Area */}
      {viewMode === 'games' ? (
        /* The daily box floats over this page too, so the arcade gets a strip of clearance at its
           end on phones: the last card (the levels board) can then rest above the box instead of
           under it. Desktop has no floating box over the content column, so no padding there. */
        <section className="space-y-6 pb-24 sm:pb-0">
          <ArcadeHub userId={userId} onOpenStore={() => setViewMode('store')} />
        </section>
      ) : (
        /* Same floating box, a different problem: measured at 390x844 the stars card's two
           convert buttons land at 732 and 784, inside the box's 770-834 band, so at rest a real
           purchase button sat under the box. The phone gets a strip of clearance above the card
           so both buttons start below that band. Desktop has no box over the content column. */
        <section className="space-y-6 pt-28 sm:pt-0">
          <StarsShelf userId={userId} onChanged={() => void refresh()} />
          <IndependentStore
            userId={userId}
            isPremium={isPremium}
            planName={planName}
            rewards={rewards}
            onRewardsChanged={() => void refresh()}
            lang={lang}
          />
        </section>
      )}
    </main>
  );
}
