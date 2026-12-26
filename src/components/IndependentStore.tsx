import * as React from 'react';
import { Check, Coins, Crown, Edit3, Loader2, Lock, Package, Star, Store, User, WalletCards, X } from 'lucide-react';
import { showToast } from '../components/Toast';
import OverlayPortal from '../components/OverlayPortal';
import { profileAssetUrl, uniqueProfileFrames } from '../constants/profileAssets';
import {
  activateRewardFrame,
  adminSaveRewardFrame,
  createRewardPointsOrder,
  getRewardInventory,
  getRewardPaymentSettings,
  getRewardStoreItems,
  isCurrentStoreAdmin,
  purchaseRewardItem,
} from '../lib/db';
import { getStoreBundleBenefitLabel, getStorePaymentMode, isStoreItemActionAvailable } from '../lib/storePricing';
import { CountUp, MagneticButton, ShinyText } from './reactbits';
import { SnowGlobeFrame } from './rewards/SnowGlobeFrame';
import { isSnowGlobeFrame } from '../lib/snowGlobeFrame';

export type StoreRewards = {
  points: number;
  coins: number;
  dailyStreak: number;
  /** True when the balance could not be read: the numbers are unknown, so the pill shows a dash. */
  failed?: boolean;
};

type StoreItem = {
  id: string;
  item_type: 'frame' | 'points_bundle' | 'cosmetic';
  name: string;
  name_ar: string;
  description: string;
  description_ar: string;
  price_points: number;
  price_coins?: number;
  price_egp: number;
  reward_points: number;
  reward_coins?: number;
  css_class?: string | null;
  min_plan: string;
  sort_order: number;
  image_url?: string | null;
  is_featured?: boolean;
  discount_percent?: number;
  badge_text?: string | null;
  subscriber_free?: boolean;
};

// A frame on its own is a transparent ring, so a tile that shows only the ring reads as an empty
// circle. Frames are always shown around a sample profile picture, which is what is being sold.
const SAMPLE_AVATAR = profileAssetUrl('clean-assets-replacement/avatar-boy-chess-strategist-v3.webp');
const storeImageUrl = (name: string) => `${(import.meta.env.BASE_URL || '/').replace(/\/$/, '')}/images/${name}`;
const fallbackStoreImage = (item: Pick<StoreItem, 'item_type'>) => item.item_type === 'points_bundle'
  ? storeImageUrl('mystery_box.webp')
  : item.item_type === 'cosmetic'
    ? storeImageUrl('weekly_achievement.webp')
    : profileAssetUrl('clean-assets-replacement/nature-leaf-transparent.webp');
// Real art the owner still has to upload. Until a file lands in public/images/, the store resolves
// these names to the closest existing asset so no tile shows a bare star, an empty frame or a
// broken image. Drop the real file into public/images/ and delete its line here to switch over.
const PENDING_STORE_ART: Record<string, string> = {
  'points-large.webp': 'mystery_box.webp',
  'points-small.webp': 'streak_fire.webp',
  'coins-bag.webp': 'weekly_achievement.webp',
  'coins-chest.webp': 'lucky_wheel.webp',
};
const resolveStoreImage = (path: string) => {
  const resolved = profileAssetUrl(path);
  const fileName = resolved.split('/').pop() || '';
  const replacement = PENDING_STORE_ART[fileName];
  return replacement ? storeImageUrl(replacement) : resolved;
};
// Some bundles and cosmetics carry a frame or ring as their art. Drawn alone on a tile, a ring with
// a transparent middle reads as an empty circle, so anything frame-shaped is laid over the sample
// profile picture, whether it is sold as a frame or bundled with something else.
const FRAME_ART = /(frame-|ring|orbit|trail|halo|comet|crown|glacier|emerald|dragon|eclipse|frost|inferno|thorn|moon|leaf|waves|sun|aurora|crystal)/i;
const isFrameArt = (item: Pick<StoreItem, 'item_type'>, image: string) =>
  item.item_type === 'frame' || FRAME_ART.test(image.split('/').pop() || '');

function StoreArt({ item, image, imgClassName }: { item: Pick<StoreItem, 'item_type' | 'id'>; image: string; imgClassName: string }) {
  // The snow globe is not a picture of a frame: it is the frame, drawn around the same
  // sample photo every other tile is sold on. A still image of it would undersell it.
  if (isSnowGlobeFrame(item.id)) {
    return (
      <div className="relative flex h-full w-full items-center justify-center">
        <SnowGlobeFrame variant="tile" photoUrl={SAMPLE_AVATAR} className="h-full w-full" />
      </div>
    );
  }
  if (!isFrameArt(item, image)) {
    return <img src={image} alt="" loading="lazy" className={imgClassName} onError={(event) => { event.currentTarget.style.opacity = '0'; }} />;
  }
  return (
    <div className="relative flex h-full w-full items-center justify-center">
      <div className="aspect-square h-2/3 overflow-hidden rounded-full">
        <img src={SAMPLE_AVATAR} alt="" aria-hidden="true" loading="lazy" className="h-full w-full object-cover" />
      </div>
      <img src={image} alt="" loading="lazy" className={`absolute inset-0 scale-110 ${imgClassName.replace(/\brelative\b/g, '').trim()}`} onError={(event) => { event.currentTarget.style.opacity = '0'; }} />
    </div>
  );
}
function getStoreItemImage(item: Pick<StoreItem, 'id' | 'item_type' | 'image_url'>): string {
  if (item.image_url) return resolveStoreImage(item.image_url);
  const id = item.id.toLowerCase();
  if (item.item_type === 'frame') {
    if (id.includes('waves')) return profileAssetUrl('clean-assets-replacement/frame-waves-quizspace-transparent.svg');
    if (id.includes('sun')) return profileAssetUrl('clean-assets-replacement/frame-sun-quizspace-transparent.svg');
    if (id.includes('aurora')) return profileAssetUrl('clean-assets-replacement/svg-avatars/frame-aurora-neon.svg');
    if (id.includes('ember') || id.includes('royal')) return profileAssetUrl('clean-assets-replacement/svg-avatars/frame-royal-ember.svg');
    if (id.includes('pulse') || id.includes('cosmic')) return profileAssetUrl('clean-assets-replacement/svg-avatars/frame-cosmic-pulse.svg');
    return profileAssetUrl('clean-assets-replacement/nature-leaf-transparent.webp');
  }
  if (item.item_type === 'points_bundle') {
    return storeImageUrl(id.includes('diamond') ? 'pass-diamond.webp' : id.includes('gold') ? 'pass-gold.webp' : 'mystery_box.webp');
  }
  return storeImageUrl('weekly_achievement.webp');
}

const labels = {
  ar: { store: 'متجر النقاط', points: 'نقطة', coins: 'عملة', frames: 'إطارات الصورة', bundles: 'باقات النقاط', owned: 'مملوك', buy: 'شراء بالنقاط', diamond: 'متاح للماسي فقط', paymentTitle: 'إتمام شراء النقاط', paymentHint: 'حوّل المبلغ ثم أرسل رقم العملية أو صورة الإيصال للمراجعة.', vodafone: 'Vodafone Cash', instapay: 'InstaPay', reference: 'رقم العملية', receipt: 'صورة الإيصال', sendOrder: 'إرسال الطلب', sending: 'جاري الإرسال...', cancel: 'إلغاء', orderSent: 'تم إرسال طلبك للمراجعة. ستضاف النقاط بعد التأكيد.', purchased: 'تمت الإضافة إلى مخزونك.', notEnough: 'رصيد النقاط غير كافٍ.' },
  en: { store: 'Points Store', points: 'points', coins: 'coins', frames: 'Profile frames', bundles: 'Points bundles', owned: 'Owned', buy: 'Buy with points', diamond: 'Diamond members only', paymentTitle: 'Buy points', paymentHint: 'Transfer the amount, then send the transaction reference or receipt for review.', vodafone: 'Vodafone Cash', instapay: 'InstaPay', reference: 'Transaction reference', receipt: 'Receipt image', sendOrder: 'Send order', sending: 'Sending...', cancel: 'Cancel', orderSent: 'Your order was sent for review. Points will be added after confirmation.', purchased: 'Added to your inventory.', notEnough: 'Not enough points.' },
} as const;
function RewardPill({ rewards, lang }: { rewards: StoreRewards; lang: 'ar' | 'en' }) {
  const t = labels[lang];
  // A balance that could not be read is not a zero balance. Showing 0 here next to a real
  // number on the games header is how one person ended up with two different wallets.
  if (rewards.failed) {
    return (
      <div className="flex flex-wrap items-center gap-2.5">
        <div className="flex min-h-10 items-center gap-2 rounded-2xl border border-amber-300/80 bg-amber-50/90 dark:border-amber-900/60 dark:bg-amber-950/40 px-3.5 py-2 text-xs font-black text-amber-900 dark:text-amber-200 shadow-xs">
          <Coins className="h-4 w-4 text-amber-600 dark:text-amber-400" />
          <span>— {t.points}</span>
        </div>
      </div>
    );
  }
  return (
    <div className="flex flex-wrap items-center gap-2.5">
      <div className="flex min-h-10 items-center gap-2 rounded-2xl border border-amber-300/80 bg-amber-50/90 dark:border-amber-900/60 dark:bg-amber-950/40 px-3.5 py-2 text-xs font-black text-amber-900 dark:text-amber-200 shadow-xs">
        <Coins className="h-4 w-4 text-amber-600 dark:text-amber-400" />
        <span><CountUp to={rewards.points} duration={1.2} separator="," /> {t.points}</span>
      </div>
      {rewards.coins > 0 && (
        <div className="flex min-h-10 items-center gap-2 rounded-2xl border border-sky-300/80 bg-sky-50/90 dark:border-sky-900/60 dark:bg-sky-950/40 px-3.5 py-2 text-xs font-black text-sky-900 dark:text-sky-200 shadow-xs">
          <WalletCards className="h-4 w-4 text-sky-600 dark:text-sky-400" />
          <span><CountUp to={rewards.coins} duration={1.2} separator="," /> {t.coins}</span>
        </div>
      )}
    </div>
  );
}

/** The catalog RPC answers with a message instead of throwing; the panel shows that message. */
function saveFailureMessage(message: string | undefined, lang: 'ar' | 'en'): string {
  const isAr = lang === 'ar';
  if (message && /super-admin permission/i.test(message)) {
    return isAr ? 'التعديل متاح لحساب الأدمن بس.' : 'Only the admin account can edit products.';
  }
  return message || (isAr ? 'تعذر حفظ تعديلات المنتج.' : 'Failed to save product edits.');
}

export function IndependentStore({ userId, isPremium, planName, rewards, onRewardsChanged, lang }: { userId: string; isPremium?: boolean; planName?: string; rewards: StoreRewards; onRewardsChanged: () => void; lang: 'ar' | 'en' }) {
  const t = labels[lang];
  const [items, setItems] = React.useState<StoreItem[]>([]);
  const [inventory, setInventory] = React.useState<any[]>([]);
  const [activeFrameId, setActiveFrameId] = React.useState(() => localStorage.getItem('quizspace_active_frame') || '');
  const [settings, setSettings] = React.useState<any>(null);
  const [loading, setLoading] = React.useState(true);
  const [busy, setBusy] = React.useState<string | null>(null);
  const [paymentItem, setPaymentItem] = React.useState<StoreItem | null>(null);
  const [detailsItem, setDetailsItem] = React.useState<StoreItem | null>(null);
  const [editingItem, setEditingItem] = React.useState<StoreItem | null>(null);
  const [editItemName, setEditItemName] = React.useState('');
  const [editItemNameAr, setEditItemNameAr] = React.useState('');
  const [editItemDesc, setEditItemDesc] = React.useState('');
  const [editItemDescAr, setEditItemDescAr] = React.useState('');
  const [editItemPricePoints, setEditItemPricePoints] = React.useState(0);
  const [editItemPriceCoins, setEditItemPriceCoins] = React.useState(0);
  const [editItemPriceEgp, setEditItemPriceEgp] = React.useState(0);
  const [editItemMinPlan, setEditItemMinPlan] = React.useState<'free' | 'silver' | 'gold' | 'diamond'>('free');
  const [isSavingItem, setIsSavingItem] = React.useState(false);
  // The catalog RPCs refuse non-admin accounts server-side, so the edit control is only offered
  // when the server says this session can write. It is re-read on every load.
  const [canEditCatalog, setCanEditCatalog] = React.useState(false);
  const [category, setCategory] = React.useState<'all' | 'offers' | 'frames' | 'bundles' | 'cosmetics' | 'owned'>('all');

  const [paymentMethod, setPaymentMethod] = React.useState<'vodafone_cash' | 'instapay'>('vodafone_cash');
  const [reference, setReference] = React.useState('');
  const [receipt, setReceipt] = React.useState('');

  const load = React.useCallback(async () => {
    setLoading(true);
    try {
      const [storeItems, owned, paymentSettings] = await Promise.all([
        getRewardStoreItems(),
        getRewardInventory(userId),
        getRewardPaymentSettings(),
      ]);
      setItems(storeItems as StoreItem[]);
      setInventory(owned);
      setSettings(paymentSettings);
      void isCurrentStoreAdmin().then(setCanEditCatalog);
    } catch (error: any) {
      showToast('error', error?.message || 'Store unavailable');
    } finally {
      setLoading(false);
    }
  }, [userId]);

  const handleOpenEditItem = (item: StoreItem) => {
    setEditingItem(item);
    setEditItemName(item.name || '');
    setEditItemNameAr(item.name_ar || '');
    setEditItemDesc(item.description || '');
    setEditItemDescAr(item.description_ar || '');
    setEditItemPricePoints(item.price_points || 0);
    setEditItemPriceCoins(item.price_coins || 0);
    setEditItemPriceEgp(item.price_egp || 0);
    setEditItemMinPlan(((item.min_plan as any) || 'free').toLowerCase());
  };

  const handleSaveItemChanges = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingItem) return;
    setIsSavingItem(true);
    try {
      const updatedData: Partial<StoreItem> = {
        name: editItemName,
        name_ar: editItemNameAr,
        description: editItemDesc,
        description_ar: editItemDescAr,
        price_points: Number(editItemPricePoints),
        price_coins: Number(editItemPriceCoins),
        price_egp: Number(editItemPriceEgp),
        min_plan: editItemMinPlan,
      };

      // The row is the only truth. A save that did not reach it is reported as a failure and the
      // dialog stays open with the typed values, so a failed write can never look saved.
      const result = await adminSaveRewardFrame({
        id: editingItem.id,
        name: editItemName,
        nameAr: editItemNameAr,
        description: editItemDesc,
        descriptionAr: editItemDescAr,
        pricePoints: Number(editItemPricePoints),
        priceCoins: Number(editItemPriceCoins),
        priceEgp: Number(editItemPriceEgp),
        imageUrl: (editingItem as any).image_url || '',
        cssClass: editingItem.css_class || undefined,
        minPlan: editItemMinPlan,
        sortOrder: (editingItem as any).sort_order || 0,
        isActive: true,
      }) as { success?: boolean; message?: string } | null;

      if (!result?.success) {
        showToast('error', saveFailureMessage(result?.message, lang));
        return;
      }

      setItems((prev) =>
        prev.map((it) => (it.id === editingItem.id ? { ...it, ...updatedData } : it))
      );

      showToast('success', lang === 'ar' ? 'تم حفظ تعديلات المنتج بنجاح.' : 'Product updated successfully.');
      setEditingItem(null);
    } catch (err: any) {
      showToast('error', err?.message || (lang === 'ar' ? 'تعذر حفظ تعديلات المنتج.' : 'Failed to save product edits.'));
    } finally {
      setIsSavingItem(false);
    }
  };
  React.useEffect(() => { load(); }, [load]);
  const owned = (itemId: string) => inventory.some((item) => item.item_id === itemId);
  const useFrame = async (item: StoreItem) => {
    if (busy || activeFrameId === item.id) return;
    setBusy(item.id);
    try {
      const response = await activateRewardFrame(item.id);
      if (!response?.success) throw new Error(response?.message || 'Frame activation failed');
      setActiveFrameId(item.id);
      localStorage.setItem('quizspace_active_frame', item.id);
      window.dispatchEvent(new CustomEvent('quizspace-frame-updated'));
      showToast('success', lang === 'ar' ? 'تم تفعيل الإطار على ملفك الشخصي.' : 'Frame activated on your profile.');
    } catch (error: any) {
      showToast('error', error?.message || (lang === 'ar' ? 'تعذر تفعيل الإطار.' : 'The frame could not be activated.'));
    } finally {
      setBusy(null);
    }
  };
  const buyFrame = async (item: StoreItem) => {
    if (busy) return;
    const subscriberFree = Boolean(item.subscriber_free && isPremium);
    const priceCoins = item.price_coins || 0;
    if (subscriberFree) {
      // The server is authoritative; subscribers do not need a points balance.
    } else if (priceCoins > 0) {
      if (priceCoins > rewards.coins) { showToast('error', lang === 'ar' ? 'رصيد العملات غير كافٍ.' : 'Not enough coins.'); return; }
    } else if (item.price_points > rewards.points) {
      showToast('error', t.notEnough); return;
    }
    setBusy(item.id);
    const response = await purchaseRewardItem(item.id);
    setBusy(null);
    if (response?.success) {
      showToast('success', t.purchased);
      if (item.item_type === 'frame') {
        const activation = await activateRewardFrame(item.id);
        if (activation?.success) {
          setActiveFrameId(item.id);
          localStorage.setItem('quizspace_active_frame', item.id);
          window.dispatchEvent(new CustomEvent('quizspace-frame-updated'));
        }
      } else if (item.id.startsWith('pass_')) {
        showToast('success', lang === 'ar' ? 'تم تفعيل العضوية الجديدة بنجاح! يرجى تحديث الصفحة.' : 'Membership activated successfully! Please refresh.');
      }
      await load();
      onRewardsChanged();
    } else if (response?.already_owned) {
      showToast('info', t.owned);
    } else if (response?.message?.toLowerCase().includes('payment order')) {
      setPaymentItem(item);
    } else {
      showToast('error', response?.message || (lang === 'ar' ? 'فشلت عملية الشراء' : 'Purchase failed'));
    }
  };
  const sendOrder = async () => { if (!paymentItem || busy) return; setBusy(paymentItem.id); const response = await createRewardPointsOrder(paymentItem.id, paymentMethod, reference, receipt); setBusy(null); if (response?.success) { setPaymentItem(null); setReference(''); setReceipt(''); showToast('success', t.orderSent); } else showToast('error', response?.message || 'Could not create order'); };
  const handleStoreAction = async (item: StoreItem) => {
    const payment = getStorePaymentMode(item);
    if (payment.mode === 'cash') {
      setPaymentItem(item);
      return;
    }
    if (payment.mode === 'unavailable') {
      showToast('info', lang === 'ar' ? 'هذا العنصر غير متاح للشراء حالياً.' : 'This item is not available for purchase right now.');
      return;
    }
    await buyFrame(item);
  };
  const uploadReceipt = (file?: File) => { if (!file) return; const reader = new FileReader(); reader.onload = () => setReceipt(String(reader.result || '')); reader.readAsDataURL(file); };
  const offers = items.filter((item: any) => item.is_featured);
  const frames = uniqueProfileFrames(items.filter((item) => item.item_type === 'frame' && !item.is_featured));
  const bundles = items.filter((item) => item.item_type === 'points_bundle' && !item.is_featured);
  const cosmetics = items.filter((item) => item.item_type === 'cosmetic' && !item.is_featured);
  const ownedItems = items.filter((item) => owned(item.id));
  const categories = [
    { id: 'all' as const, label: lang === 'ar' ? 'الكل' : 'All', count: items.length },
    { id: 'offers' as const, label: lang === 'ar' ? 'العروض' : 'Offers', count: offers.length },
    { id: 'frames' as const, label: t.frames, count: frames.length },
    { id: 'bundles' as const, label: t.bundles, count: bundles.length },
    { id: 'cosmetics' as const, label: lang === 'ar' ? 'الكوزمتكس' : 'Cosmetics', count: cosmetics.length },
    { id: 'owned' as const, label: lang === 'ar' ? 'مملوكاتي' : 'My items', count: ownedItems.length },
  ].filter((entry) => entry.id === 'all' || entry.count > 0);
  const show = (id: typeof category) => category === 'all' || category === id;
  const rankFor = (plan: string) => plan === 'diamond' ? 4 : plan === 'gold' ? 3 : plan === 'silver' ? 2 : 1;
  // The same rank the server applies (reward_plan_rank), and only while the plan is live. The old
  // ladder read a lapsed Gold as rank 2 and a live Gold as 2 as well, so Gold members were shown
  // Gold-only items as locked while purchase_reward_item would have accepted them.
  const planKey = (planName || '').trim().toLowerCase();
  const planRank = !isPremium
    ? 1
    : planKey.includes('diamond') || planKey.includes('الماس')
      ? 4
      : planKey.includes('gold') || planKey.includes('الذهب')
        ? 3
        : planKey.includes('silver') || planKey.includes('الفض')
          ? 2
          : 3;
  const renderCard = (item: StoreItem) => {
    const locked = planRank < rankFor(item.min_plan);
    const isOwned = owned(item.id);
    const payment = getStorePaymentMode(item);
    const subscriberFree = Boolean(item.subscriber_free && isPremium);
    const isActionAvailable = isStoreItemActionAvailable({ isOwned, isLocked: locked, paymentMode: payment.mode });
    const itemImageUrl = getStoreItemImage(item);

    return (
      <div key={item.id} data-testid="store-item-card" className="group flex flex-col overflow-hidden rounded-[26px] border border-slate-200/90 bg-white p-5 shadow-[0_8px_30px_rgba(15,23,42,0.06)] backdrop-blur-xl transition duration-300 hover:-translate-y-1 hover:border-[#2AC3BB]/60 hover:shadow-[0_16px_36px_rgba(0,116,114,0.12)] dark:border-slate-800 dark:bg-slate-900/85 dark:hover:border-[#2AC3BB]/50">
        <div className={`relative mb-4 flex h-36 items-center justify-center overflow-hidden rounded-[22px] bg-gradient-to-br ${item.css_class === 'frame-fire' ? 'from-[#EE8361] to-rose-600' : item.css_class === 'frame-crystal-luxe' ? 'from-[#2AC3BB] to-[#007472]' : item.css_class === 'frame-star-crown' ? 'from-amber-400 to-[#EE8361]' : item.css_class === 'frame-diamond-comet' || item.css_class === 'frame-diamond-crown' ? 'from-[#2AC3BB] to-[#007472]' : 'from-[#007472] to-[#2AC3BB]'} shadow-inner`}>
          <div className="absolute inset-0 bg-[radial-gradient(circle_at_30%_20%,rgba(255,255,255,.42),transparent_35%)] opacity-80 transition duration-500 group-hover:scale-125" />
          {/* Avatar demo: the frame is always shown around the sample photo it is sold with */}
          {isSnowGlobeFrame(item.id) ? (
            <div className="relative z-10 h-36 w-36">
              <SnowGlobeFrame variant="tile" photoUrl={SAMPLE_AVATAR} className="h-full w-full" />
            </div>
          ) : (
          <div className="relative z-10 flex h-20 w-20 items-center justify-center">
            <div className="h-16 w-16 rounded-full overflow-hidden bg-white/20 backdrop-blur-sm border-2 border-white/40 flex items-center justify-center shadow-md">
              <img src={SAMPLE_AVATAR} alt="" aria-hidden="true" loading="lazy" className="h-full w-full object-cover" />
            </div>
            {itemImageUrl && (
              <img
                src={itemImageUrl}
                alt=""
                loading="lazy"
                decoding="async"
                onError={(event) => {
                  const image = event.currentTarget;
                  if (image.dataset.fallbackApplied === 'true') return;
                  image.dataset.fallbackApplied = 'true';
                  image.src = fallbackStoreImage(item);
                }}
                className="absolute inset-0 h-full w-full object-contain pointer-events-none scale-110 drop-shadow-[0_4px_12px_rgba(0,0,0,0.35)]"
              />
            )}
          </div>
          )}
          {locked && <div className="absolute inset-0 z-20 flex items-center justify-center bg-slate-950/60 text-white backdrop-blur-[2px]"><Lock className="h-7 w-7 text-amber-400" /></div>}
        </div>
        <div className="flex-1">
          <h3 className="text-base font-black tracking-tight text-slate-900 dark:text-white">{lang === 'ar' ? item.name_ar : item.name}</h3>
          <p className="mt-1.5 line-clamp-2 text-xs font-semibold leading-5 text-slate-700 dark:text-slate-300">{lang === 'ar' ? item.description_ar : item.description}</p>
        </div>
        <div className="mt-4 flex items-center gap-2">
          <button type="button" onClick={() => setDetailsItem(item)} className="flex-1 inline-flex min-h-10 items-center justify-center rounded-xl border border-[#007472]/30 bg-[#007472]/10 px-3 text-xs font-black text-[#007472] dark:border-[#2AC3BB]/30 dark:bg-[#2AC3BB]/15 dark:text-[#2AC3BB] hover:bg-[#007472]/20 dark:hover:bg-[#2AC3BB]/25 transition cursor-pointer">
            {lang === 'ar' ? 'عرض التفاصيل' : 'Details'}
          </button>
          {canEditCatalog && (
            <button
              type="button"
              onClick={() => handleOpenEditItem(item)}
              className="inline-flex min-h-10 items-center justify-center gap-1.5 rounded-xl border border-[#EE8361]/35 bg-[#EE8361]/10 px-3 text-xs font-black text-[#EE8361] hover:bg-[#EE8361]/20 transition cursor-pointer"
              title={lang === 'ar' ? 'تعديل المنتج وقيمته' : 'Edit item'}
            >
              <Edit3 className="h-3.5 w-3.5" />
              <span>{lang === 'ar' ? 'تعديل' : 'Edit'}</span>
            </button>
          )}
        </div>
        <div className="mt-4 flex items-center justify-between gap-2 border-t border-slate-200/90 pt-4 dark:border-slate-800">
          <span className="text-xs font-black">
            {locked ? (
              <span className="text-amber-700 dark:text-amber-400">
                {item.min_plan === 'diamond' ? t.diamond : `باقة ${item.min_plan}`}
              </span>
            ) : isOwned ? (
              <span className="text-emerald-700 dark:text-emerald-400">{t.owned}</span>
            ) : subscriberFree ? (
              <span className="text-emerald-700 dark:text-emerald-400">{lang === 'ar' ? 'مجاني للمشتركين' : 'Free for subscribers'}</span>
            ) : payment.mode === 'free' ? (
              <span className="flex items-center gap-1 text-emerald-700 dark:text-emerald-400 font-black">
                <Star className="h-3.5 w-3.5 text-emerald-500" />
                {item.min_plan && item.min_plan !== 'free'
                  ? (lang === 'ar' ? `هدية باقة ${item.min_plan === 'silver' ? 'الفضية' : item.min_plan === 'gold' ? 'الذهبية' : 'الماسية'}` : `Free for ${item.min_plan}`)
                  : (lang === 'ar' ? 'مجانًا' : 'Free')}
              </span>
            ) : payment.mode === 'coins' ? (
              <span className="flex items-center gap-1.5 text-sky-700 dark:text-sky-300">
                <Coins className="h-3.5 w-3.5 text-sky-600 dark:text-sky-400" />
                {payment.amount.toLocaleString('en-US')}
              </span>
            ) : payment.mode === 'points' ? (
              <span className="flex items-center gap-1.5 text-amber-700 dark:text-amber-300">
                <Star className="h-3.5 w-3.5 text-amber-500" />
                {payment.amount.toLocaleString('en-US')}
              </span>
            ) : (
              <span className="text-slate-600 dark:text-slate-400">{lang === 'ar' ? 'غير متاح' : 'Unavailable'}</span>
            )}
          </span>
          <button
            type="button"
            disabled={!isActionAvailable || busy === item.id}
            onClick={() => isOwned ? useFrame(item) : buyFrame(item)}
            className="min-h-10 rounded-xl bg-[#EE8361] hover:brightness-110 px-4 py-2 text-xs font-black text-[#14100c] shadow-sm shadow-[#EE8361]/25 transition hover:-translate-y-0.5 cursor-pointer disabled:cursor-not-allowed disabled:opacity-45"
          >
            {busy === item.id ? (
              <Loader2 className="h-4 w-4 animate-spin" />
            ) : isOwned ? (
              activeFrameId === item.id ? (lang === 'ar' ? 'مفعل' : 'Active') : (lang === 'ar' ? 'استخدام' : 'Use')
            ) : payment.mode === 'free' || subscriberFree ? (
              lang === 'ar' ? 'احصل عليه مجانًا' : 'Get free'
            ) : payment.mode === 'cash' ? (
              lang === 'ar' ? 'شراء بالمال' : 'Buy'
            ) : payment.mode === 'unavailable' ? (
              lang === 'ar' ? 'غير متاح' : 'Unavailable'
            ) : (
              t.buy
            )}
          </button>
        </div>
      </div>
    );
  };
  return <div className="space-y-8">
    <div className="relative flex flex-col gap-5 overflow-hidden rounded-[28px] border border-slate-200/80 bg-white dark:border-[#2AC3BB]/30 dark:bg-[#072424] dark:bg-gradient-to-br dark:from-[#031717] dark:via-[#007472]/25 dark:to-[#072424] p-5 shadow-sm dark:shadow-[0_14px_38px_rgba(0,116,114,0.15)] sm:flex-row sm:items-center sm:justify-between sm:p-6"><div className="absolute -end-8 -top-12 h-32 w-32 rounded-full bg-[#2AC3BB]/15 blur-3xl pointer-events-none" /><div className="relative"><div className="flex items-center gap-2 text-xl font-black text-slate-900 dark:text-[#FCF6EE]"><span className="flex h-10 w-10 items-center justify-center rounded-2xl bg-[#007472]/10 dark:bg-[#007472]/20 text-[#007472] dark:text-[#2AC3BB]"><Store className="h-5 w-5" /></span><ShinyText text={t.store} speed={3.5} /></div><p className="mt-2 max-w-xl text-xs font-semibold leading-6 text-slate-600 dark:text-[#8BAEAD]">{lang === 'ar' ? 'اجمع النقاط من الألعاب ثم استبدلها بإطاراتك المفضلة.' : 'Collect points from games and exchange them for your favorite frames.'}</p></div><div className="relative"><RewardPill rewards={rewards} lang={lang} /></div></div>
    {loading ? <div className="flex justify-center py-16"><Loader2 className="h-8 w-8 animate-spin text-[#007472] dark:text-[#2AC3BB]" /></div> : <div className="space-y-10">
      <div className="flex gap-2 overflow-x-auto pb-1" role="tablist" aria-label={lang === 'ar' ? 'أصناف المتجر' : 'Store categories'}>
        {categories.map((entry) => (
          <button key={entry.id} type="button" role="tab" aria-selected={category === entry.id} onClick={() => setCategory(entry.id)} className={`inline-flex min-h-10 shrink-0 items-center gap-2 rounded-full border px-4 text-xs font-black transition cursor-pointer ${category === entry.id ? 'border-[#007472] bg-[#007472] text-white dark:border-[#2AC3BB] dark:bg-[#2AC3BB] dark:text-slate-950' : 'border-slate-200 bg-white text-slate-700 hover:border-[#007472]/50 dark:border-slate-800 dark:bg-slate-900 dark:text-slate-200'}`}>
            {entry.label}
            <span className={`rounded-full px-2 py-0.5 text-[11px] ${category === entry.id ? 'bg-white/20' : 'bg-slate-100 dark:bg-slate-800'}`}>{entry.count}</span>
          </button>
        ))}
      </div>
      {category === 'owned' && (
        <section>
          <h2 className="mb-4 flex items-center gap-2 text-lg font-black text-slate-900 dark:text-white"><Package className="h-5 w-5 text-emerald-500" />{lang === 'ar' ? 'مملوكاتي' : 'My items'}</h2>
          {ownedItems.length > 0
            ? <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">{ownedItems.map(renderCard)}</div>
            : <p className="rounded-3xl border border-dashed border-slate-300 p-8 text-center text-sm font-bold text-slate-500 dark:border-slate-700 dark:text-slate-400">{lang === 'ar' ? 'لسه ما اشتريتش حاجة من المتجر.' : 'You have not bought anything yet.'}</p>}
        </section>
      )}
      {show('offers') && offers.length > 0 && (
        <section>
          <h2 className="mb-4 flex items-center gap-2 text-lg font-black text-slate-900 dark:text-white">
            <Star className="h-5 w-5 text-rose-500" />
            {lang === 'ar' ? ' عروض وتخفيضات حصرية' : ' Exclusive Flash Offers'}
          </h2>
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {offers.map((item: any) => {
              const offerImage = getStoreItemImage(item);
              return <div key={item.id} data-testid="store-item-card" className="relative flex flex-col rounded-3xl border border-rose-200 bg-gradient-to-br from-rose-50 via-white to-amber-50 p-5 shadow-md dark:border-rose-900/50 dark:from-rose-950/30 dark:via-slate-900 dark:to-amber-950/20">
                {offerImage && <div className="relative mb-4 flex h-28 items-center justify-center overflow-hidden rounded-2xl bg-white/70 p-3 dark:bg-slate-950/30">
                  <StoreArt item={item} image={offerImage} imgClassName="relative h-full w-full object-contain drop-shadow-[0_4px_12px_rgba(0,0,0,0.25)]" />
                </div>}
                {item.badge_text && (
                  <span className="absolute top-4 start-4 rounded-full bg-rose-600 px-3 py-1 text-xs font-black text-white shadow-sm">
                    {item.badge_text}
                  </span>
                )}
                <div className="mt-4 flex-1">
                  <h3 className="text-base font-black text-slate-900 dark:text-white">{lang === 'ar' ? item.name_ar : item.name}</h3>
                  <p className="mt-1 text-xs leading-6 text-slate-500 dark:text-slate-400">{lang === 'ar' ? item.description_ar : item.description}</p>
                </div>
                <div className="mt-6 flex items-center justify-between gap-2 border-t border-rose-100 pt-4 dark:border-rose-900/30">
                  <div>
                    {item.price_egp > 0 ? (
                      <span className="text-sm font-black text-rose-600 dark:text-rose-400">{item.price_egp} EGP</span>
                    ) : (
                      <span className="text-xs font-black text-amber-600 dark:text-amber-300">{item.price_points.toLocaleString('en-US')} {t.points}</span>
                    )}
                  </div>
                  <button type="button" onClick={() => void handleStoreAction(item)} className="rounded-xl bg-gradient-to-r from-rose-600 to-amber-600 px-4 py-2 text-xs font-black text-white shadow-md transition hover:opacity-90 active:scale-[0.98]">
                    {item.price_egp > 0 ? (lang === 'ar' ? 'اطلب العرض' : 'Claim Offer') : t.buy}
                  </button>
                </div>
              </div>;
            })}
          </div>
        </section>
      )}

      {show('frames') && <section>
        <h2 className="mb-4 flex items-center gap-2 text-lg font-black text-slate-900 dark:text-white">
          <Crown className="h-5 w-5 text-amber-500" />
          {t.frames}
        </h2>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {frames.map(renderCard)}
        </div>
      </section>}

      {show('bundles') && <section>
        <h2 className="mb-4 flex items-center gap-2 text-lg font-black text-slate-900 dark:text-white">
          <WalletCards className="h-5 w-5 text-emerald-500" />
          {t.bundles}
        </h2>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {bundles.map((item) => {
            const payment = getStorePaymentMode(item);
            const isPurchasable = payment.mode === 'cash' || payment.mode === 'points' || payment.mode === 'coins' || payment.mode === 'free';
            const bundleImage = getStoreItemImage(item);
            const paymentLabel = payment.mode === 'cash'
              ? `${payment.amount.toLocaleString('en-US')} EGP · ${lang === 'ar' ? 'اطلب الآن' : 'Order now'}`
              : payment.mode === 'coins'
                ? `${payment.amount.toLocaleString('en-US')} ${t.coins} · ${t.buy}`
                : payment.mode === 'points'
                  ? `${payment.amount.toLocaleString('en-US')} ${t.points} · ${t.buy}`
                  : payment.mode === 'free'
                    ? (lang === 'ar' ? 'احصل عليه مجانًا' : 'Get free')
                    : (lang === 'ar' ? 'غير متاح' : 'Unavailable');
            return <div key={item.id} data-testid="store-item-card" className="rounded-3xl border border-slate-200/90 bg-white p-5 shadow-sm dark:border-slate-800 dark:bg-slate-900">
              <div className="relative flex h-20 items-center justify-center overflow-hidden rounded-2xl bg-teal-50/80 p-2 text-[#007472] dark:bg-[#007472]/20 dark:text-[#2AC3BB]">{bundleImage && <StoreArt item={item} image={bundleImage} imgClassName="relative h-full w-full object-contain" />}</div>
              <div className="flex items-center justify-between gap-2 mt-4">
                <h3 className="text-base font-black text-slate-900 dark:text-white">{lang === 'ar' ? item.name_ar : item.name}</h3>
                {canEditCatalog && <button type="button" onClick={() => handleOpenEditItem(item)} className="p-1 text-slate-400 hover:text-[#EE8361]" title={lang === 'ar' ? 'تعديل المنتج' : 'Edit item'}><Edit3 className="h-4 w-4" /></button>}
              </div>
              <p className="mt-1 text-xs font-semibold text-slate-700 dark:text-slate-300">{getStoreBundleBenefitLabel(item, lang)}</p>
              <button type="button" disabled={!isPurchasable || busy === item.id} onClick={() => void handleStoreAction(item)} className="mt-5 w-full rounded-2xl bg-[#EE8361] hover:brightness-110 px-3 py-2.5 text-xs font-black text-[#14100c] shadow-sm shadow-[#EE8361]/25 transition active:scale-[0.98] disabled:cursor-not-allowed disabled:opacity-45 cursor-pointer">
                {paymentLabel}
              </button>
            </div>;
          })}
        </div>
      </section>}

      {show('cosmetics') && cosmetics.length > 0 && <section>
        <h2 className="mb-4 flex items-center gap-2 text-lg font-black text-slate-900 dark:text-white"><Star className="h-5 w-5 text-[#2AC3BB]" />{lang === 'ar' ? 'الكوزمتكس والإضافات' : 'Cosmetics & extras'}</h2>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">{cosmetics.map((item) => {
          const payment = getStorePaymentMode(item);
          const itemImage = getStoreItemImage(item);
          const locked = planRank < rankFor(item.min_plan);
          const isOwned = owned(item.id);
          const usable = !locked && (payment.mode === 'points' || payment.mode === 'coins' || payment.mode === 'free' || isOwned);
          return <article key={item.id} data-testid="store-item-card" className="flex min-h-48 flex-col rounded-3xl border border-slate-200/90 bg-white p-5 shadow-sm dark:border-slate-800 dark:bg-slate-900">
            <div className="flex items-start gap-4">
              <div className="flex h-16 w-16 shrink-0 items-center justify-center overflow-hidden rounded-2xl bg-[#007472]/10 p-2 shadow-sm dark:bg-[#007472]/25">
                {itemImage ? <img src={itemImage} alt="" loading="lazy" className="h-full w-full object-contain" onError={(event) => { event.currentTarget.style.opacity = '0'; }} /> : <Package className="h-7 w-7 text-[#007472]/60 dark:text-[#2AC3BB]/60" />}
              </div>
              <div className="min-w-0 flex-1">
                <div className="flex items-center justify-between gap-2">
                  <h3 className="text-base font-black text-slate-900 dark:text-white">{lang === 'ar' ? item.name_ar : item.name}</h3>
                  {canEditCatalog && <button type="button" onClick={() => handleOpenEditItem(item)} className="p-1 text-slate-400 hover:text-[#EE8361]" title={lang === 'ar' ? 'تعديل المنتج' : 'Edit item'}><Edit3 className="h-4 w-4" /></button>}
                </div>
                <p className="mt-1 text-xs font-semibold leading-6 text-slate-700 dark:text-slate-300">{lang === 'ar' ? item.description_ar : item.description}</p>
              </div>
            </div>
            <div className="mt-auto flex items-center justify-between gap-3 pt-5">
              <span className="text-xs font-black text-[#007472] dark:text-[#2AC3BB]">
                {locked ? (item.min_plan === 'diamond' ? t.diamond : `باقة ${item.min_plan}`) : isOwned ? t.owned : payment.mode === 'free' ? (lang === 'ar' ? 'مجانًا' : 'Free') : payment.mode === 'coins' ? `${payment.amount.toLocaleString('en-US')} ${t.coins}` : payment.mode === 'points' ? `${payment.amount.toLocaleString('en-US')} ${t.points}` : (lang === 'ar' ? 'غير متاح' : 'Unavailable')}
              </span>
              <button type="button" disabled={!usable || busy === item.id} onClick={() => void handleStoreAction(item)} className="rounded-xl bg-[#007472] hover:bg-[#005e5c] dark:bg-[#2AC3BB] dark:hover:bg-[#22aba3] px-4 py-2 text-xs font-black text-white dark:text-slate-950 transition active:scale-[0.98] disabled:cursor-not-allowed disabled:opacity-45 cursor-pointer">
                {busy === item.id ? <Loader2 className="h-4 w-4 animate-spin" /> : isOwned ? (lang === 'ar' ? 'مملوك' : 'Owned') : payment.mode === 'free' ? (lang === 'ar' ? 'احصل عليه مجانًا' : 'Get free') : (lang === 'ar' ? 'شراء' : 'Buy')}
              </button>
            </div>
          </article>;
        })}</div>
      </section>}
    </div>}
    {detailsItem && <OverlayPortal><div className="fixed inset-0 z-[115] flex items-center justify-center overflow-y-auto overscroll-contain bg-slate-950/65 p-4 backdrop-blur-md" onClick={() => setDetailsItem(null)}><div className="my-auto w-full max-w-xl overflow-hidden rounded-[30px] border border-white/20 bg-white shadow-2xl dark:bg-slate-900" onClick={(event) => event.stopPropagation()}><div className="relative h-44 overflow-hidden bg-gradient-to-br from-[#007472] via-[#005e5c] to-[#2AC3BB]"><div className="absolute inset-0 bg-[radial-gradient(circle_at_25%_15%,rgba(255,255,255,.38),transparent_34%)]" /><button type="button" data-testid="details-modal-close" onClick={() => setDetailsItem(null)} className="absolute end-4 top-4 z-10 flex h-10 w-10 items-center justify-center rounded-2xl bg-slate-950/25 text-white backdrop-blur transition hover:bg-slate-950/45 cursor-pointer" aria-label={lang === 'ar' ? 'إغلاق' : 'Close'}><X className="h-5 w-5" /></button>        <div className="absolute inset-0 flex items-center justify-center">
          {detailsItem.item_type === 'frame' ? (
            <div className="relative flex h-24 w-24 items-center justify-center overflow-hidden rounded-[28px] border-4 border-white/80 bg-slate-950/30 shadow-[0_0_0_8px_rgba(255,255,255,.14)]">
              {isSnowGlobeFrame(detailsItem.id) ? (
                <SnowGlobeFrame variant="tile" photoUrl={SAMPLE_AVATAR} className="h-full w-full" />
              ) : (
                <>
              <div className="flex h-16 w-16 items-center justify-center rounded-full bg-slate-800/80 text-white/60 text-2xl font-bold shadow-inner">
                <User className="h-10 w-10 text-[#8BAEAD]" aria-hidden="true" />
              </div>
              <img src={getStoreItemImage(detailsItem)} alt="" className="absolute inset-0 h-full w-full object-contain scale-110 drop-shadow-md" onError={(event) => { const img = event.currentTarget; if (img.dataset.fallback) return; img.dataset.fallback = '1'; img.src = fallbackStoreImage(detailsItem); }} />
                </>
              )}
            </div>
          ) : (
            <div className="flex h-24 w-24 items-center justify-center overflow-hidden rounded-[28px] border-4 border-white/80 bg-slate-950/25 shadow-[0_0_0_8px_rgba(255,255,255,.14)]">
              <img src={getStoreItemImage(detailsItem)} alt="" className="h-full w-full object-contain" onError={(event) => { const img = event.currentTarget; if (img.dataset.fallback) return; img.dataset.fallback = '1'; img.src = fallbackStoreImage(detailsItem); }} />
            </div>
          )}
 </div></div><div className="p-5 sm:p-7"><div className="flex items-start justify-between gap-4"><div><p className="text-xs font-black uppercase text-[#007472] dark:text-[#2AC3BB]">{detailsItem.item_type === 'frame' ? (lang === 'ar' ? 'إطار ملف شخصي' : 'Profile frame') : detailsItem.item_type === 'points_bundle' ? (lang === 'ar' ? 'باقة نقاط' : 'Points bundle') : (lang === 'ar' ? 'إضافة مميزة' : 'Premium extra')}</p><h3 className="mt-1 text-2xl font-black tracking-tight text-slate-950 dark:text-white">{lang === 'ar' ? detailsItem.name_ar : detailsItem.name}</h3><p className="mt-2 text-xs font-semibold leading-6 text-slate-700 dark:text-slate-300">{lang === 'ar' ? detailsItem.description_ar : detailsItem.description}</p></div><span className="shrink-0 rounded-full bg-amber-100 px-3 py-1.5 text-xs font-black text-amber-800 dark:bg-amber-950/40 dark:text-amber-300">{detailsItem.min_plan === 'diamond' ? t.diamond : detailsItem.is_featured ? (lang === 'ar' ? 'مميز' : 'Featured') : (lang === 'ar' ? 'متاح الآن' : 'Available')}</span></div><div className="mt-6 grid grid-cols-1 gap-2 sm:grid-cols-3"><div className="rounded-2xl border border-[#007472]/20 bg-[#007472]/5 p-3 dark:border-[#2AC3BB]/25 dark:bg-[#007472]/20"><p className="text-xs font-bold text-[#007472] dark:text-[#2AC3BB]">{lang === 'ar' ? 'المظهر' : 'Experience'}</p><p className="mt-1 text-xs font-black text-slate-800 dark:text-white">{detailsItem.item_type === 'frame' ? (lang === 'ar' ? 'يظهر على ملفك' : 'Shown on your profile') : (lang === 'ar' ? 'مكافأة فورية' : 'Instant reward')}</p></div><div className="rounded-2xl border border-sky-200/80 bg-sky-50/70 p-3 dark:border-sky-900/50 dark:bg-sky-950/25"><p className="text-xs font-bold text-sky-700 dark:text-sky-300">{lang === 'ar' ? 'السعر' : 'Price'}</p><p className="mt-1 text-xs font-black text-slate-800 dark:text-white">{getStorePaymentMode(detailsItem).mode === 'cash' ? `${getStorePaymentMode(detailsItem).amount.toLocaleString('en-US')} EGP` : getStorePaymentMode(detailsItem).mode === 'free' ? (lang === 'ar' ? 'مجانًا' : 'Free') : `${getStorePaymentMode(detailsItem).amount.toLocaleString('en-US')} ${getStorePaymentMode(detailsItem).mode === 'coins' ? t.coins : t.points}`}</p></div><div className="rounded-2xl border border-emerald-200/80 bg-emerald-50/70 p-3 dark:border-emerald-900/50 dark:bg-emerald-950/25"><p className="text-xs font-bold text-emerald-700 dark:text-emerald-300">{lang === 'ar' ? 'الحالة' : 'Status'}</p><p className="mt-1 text-xs font-black text-slate-800 dark:text-white">{owned(detailsItem.id) ? t.owned : (lang === 'ar' ? 'غير مملوك' : 'Not owned')}</p></div></div><div className="mt-5 rounded-2xl bg-slate-50 dark:bg-slate-950/45 p-4 border border-slate-200/80 dark:border-slate-800"><p className="mb-2 text-xs font-black text-slate-900 dark:text-white">{lang === 'ar' ? 'مميزات العنصر' : 'Item benefits'}</p><ul className="grid gap-2 text-xs font-semibold text-slate-700 dark:text-slate-300 sm:grid-cols-2"><li className="flex items-center gap-2"><Check className="h-4 w-4 text-emerald-500" />{lang === 'ar' ? 'تصميم مميز داخل ملفك' : 'Distinctive profile styling'}</li><li className="flex items-center gap-2"><Check className="h-4 w-4 text-emerald-500" />{lang === 'ar' ? 'يُضاف إلى مخزونك فوراً' : 'Added to your inventory'}</li><li className="flex items-center gap-2"><Check className="h-4 w-4 text-emerald-500" />{lang === 'ar' ? 'تجربة آمنة وسهلة' : 'Simple and secure experience'}</li><li className="flex items-center gap-2"><Check className="h-4 w-4 text-emerald-500" />{lang === 'ar' ? 'يمكن استخدامه لاحقاً' : 'Reusable whenever you want'}</li></ul></div><button type="button" disabled={busy === detailsItem.id} onClick={() => void handleStoreAction(detailsItem)} className="mt-5 flex min-h-12 w-full items-center justify-center gap-2 rounded-2xl bg-[#007472] hover:bg-[#005e5c] dark:bg-[#2AC3BB] dark:hover:bg-[#22aba3] px-4 py-3 text-sm font-black text-white dark:text-slate-950 shadow-lg shadow-[#007472]/20 transition hover:-translate-y-0.5 disabled:opacity-60 cursor-pointer">{busy === detailsItem.id ? <Loader2 className="h-4 w-4 animate-spin" /> : <Store className="h-4 w-4" />}{owned(detailsItem.id) ? (lang === 'ar' ? 'استخدام العنصر' : 'Use item') : getStorePaymentMode(detailsItem).mode === 'free' ? (lang === 'ar' ? 'احصل عليه مجانًا' : 'Get free') : (lang === 'ar' ? 'شراء الآن' : 'Buy now')}</button></div></div></div></OverlayPortal>}
    {paymentItem && (
      <OverlayPortal>
        <div className="fixed inset-0 z-[120] flex items-center justify-center overflow-y-auto overscroll-contain bg-slate-950/70 p-4 backdrop-blur-md" onClick={() => setPaymentItem(null)}>
          <div className="my-auto max-h-[min(720px,90dvh)] w-full max-w-lg overflow-y-auto rounded-[30px] border border-slate-200/80 bg-white p-6 sm:p-7 shadow-2xl dark:border-slate-800 dark:bg-slate-900" onClick={(event) => event.stopPropagation()}>
            <div className="flex items-start justify-between gap-4">
              <div className="flex items-center gap-3">
                <div className="flex h-12 w-12 items-center justify-center rounded-2xl bg-[#007472]/15 text-[#007472] dark:bg-[#2AC3BB]/20 dark:text-[#2AC3BB]">
                  <WalletCards className="h-6 w-6" />
                </div>
                <div>
                  <h3 className="text-xl font-black text-slate-950 dark:text-white">{t.paymentTitle}</h3>
                  <p className="mt-0.5 text-xs font-semibold text-slate-600 dark:text-slate-300">{t.paymentHint}</p>
                </div>
              </div>
              <button type="button" onClick={() => setPaymentItem(null)} className="flex h-9 w-9 items-center justify-center rounded-xl bg-slate-100 text-slate-600 hover:bg-slate-200 dark:bg-slate-800 dark:text-slate-300 dark:hover:bg-slate-700 cursor-pointer" aria-label="Close">
                <X className="h-5 w-5" />
              </button>
            </div>

            <div className="mt-5 grid grid-cols-2 gap-3">
              <button type="button" onClick={() => setPaymentMethod('vodafone_cash')} className={`rounded-2xl border-2 p-3 text-xs font-black transition cursor-pointer ${paymentMethod === 'vodafone_cash' ? 'border-red-500 bg-red-50/80 text-red-700 dark:bg-red-950/40 dark:text-red-300 dark:border-red-500' : 'border-slate-200 bg-slate-50 text-slate-700 hover:border-slate-300 dark:border-slate-800 dark:bg-slate-950/50 dark:text-slate-300'}`}>
                {t.vodafone}
                <span className="mt-1 block text-xs font-bold text-slate-900 dark:text-white">{settings?.vodafone_number || '—'}</span>
              </button>
              <button type="button" onClick={() => setPaymentMethod('instapay')} className={`rounded-2xl border-2 p-3 text-xs font-black transition cursor-pointer ${paymentMethod === 'instapay' ? 'border-indigo-500 bg-indigo-50/80 text-indigo-700 dark:bg-indigo-950/40 dark:text-indigo-300 dark:border-indigo-500' : 'border-slate-200 bg-slate-50 text-slate-700 hover:border-slate-300 dark:border-slate-800 dark:bg-slate-950/50 dark:text-slate-300'}`}>
                {t.instapay}
                <span className="mt-1 block text-xs font-bold text-slate-900 dark:text-white">{settings?.instapay_handle || '—'}</span>
              </button>
            </div>

            <div className="mt-4">
              <label className="block mb-1.5 text-xs font-black text-slate-900 dark:text-white">{t.reference}</label>
              <input value={reference} onChange={(event) => setReference(event.target.value)} placeholder="010... / InstaPay Ref" className="w-full rounded-2xl border border-slate-200 bg-slate-50 px-4 py-3 text-sm font-bold text-slate-900 placeholder:text-slate-400 outline-none focus:border-[#007472] dark:border-slate-700 dark:bg-slate-950 dark:text-white dark:focus:border-[#2AC3BB]" />
            </div>

            <label className="mt-3 block cursor-pointer rounded-2xl border-2 border-dashed border-slate-300 bg-slate-50/50 p-4 text-center text-xs font-bold text-slate-700 transition hover:bg-slate-100/60 dark:border-slate-700 dark:bg-slate-950/30 dark:text-slate-300">
              {receipt ? 'تم إرفاق الإيصال' : t.receipt}
              <input type="file" accept="image/*" className="hidden" onChange={(event) => uploadReceipt(event.target.files?.[0])} />
            </label>

            <button type="button" onClick={sendOrder} disabled={busy === paymentItem.id} className="mt-5 flex w-full items-center justify-center gap-2 rounded-2xl bg-[#EE8361] hover:brightness-110 px-4 py-3.5 text-sm font-black text-[#14100c] shadow-lg shadow-[#EE8361]/25 transition disabled:opacity-60 cursor-pointer">
              {busy === paymentItem.id ? <Loader2 className="h-4 w-4 animate-spin" /> : <WalletCards className="h-4 w-4" />}
              {busy === paymentItem.id ? t.sending : t.sendOrder}
            </button>
            <button type="button" onClick={() => setPaymentItem(null)} className="mt-2.5 w-full rounded-2xl px-4 py-2 text-xs font-bold text-slate-500 hover:bg-slate-100 hover:text-slate-800 dark:text-slate-400 dark:hover:bg-slate-800 dark:hover:text-white cursor-pointer">
              {t.cancel}
            </button>
          </div>
        </div>
      </OverlayPortal>
    )}
    {editingItem && (
      <OverlayPortal>
        <div
          className="fixed inset-0 z-[125] flex items-center justify-center overflow-y-auto overscroll-contain bg-slate-950/70 p-4 backdrop-blur-md"
          onClick={() => setEditingItem(null)}
        >
          <div
            className="my-auto w-full max-w-lg overflow-hidden rounded-[28px] border border-[#2AC3BB]/30 bg-white p-6 shadow-2xl dark:border-[#2AC3BB]/20 dark:bg-slate-900"
            dir={lang === 'ar' ? 'rtl' : 'ltr'}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between border-b border-slate-100 pb-4 dark:border-slate-800">
              <div className="flex items-center gap-2 text-slate-900 dark:text-white">
                <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-[#007472]/15 text-[#007472] dark:text-[#2AC3BB]">
                  <Edit3 className="h-4 w-4" />
                </div>
                <div>
                  <h3 className="text-base font-black">{lang === 'ar' ? 'تعديل بيانات وسعر المنتج' : 'Edit Product Details & Price'}</h3>
                  <p className="text-xs text-slate-400">{editingItem.id}</p>
                </div>
              </div>
              <button
                type="button"
                onClick={() => setEditingItem(null)}
                className="rounded-xl p-2 text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <form onSubmit={handleSaveItemChanges} className="mt-5 space-y-4">
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                    {lang === 'ar' ? 'الاسم (عربي)' : 'Name (Arabic)'}
                  </label>
                  <input
                    type="text"
                    value={editItemNameAr}
                    onChange={(e) => setEditItemNameAr(e.target.value)}
                    required
                    className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-bold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                    {lang === 'ar' ? 'الاسم (إنجليزي)' : 'Name (English)'}
                  </label>
                  <input
                    type="text"
                    value={editItemName}
                    onChange={(e) => setEditItemName(e.target.value)}
                    required
                    className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-bold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                  />
                </div>
              </div>

              <div className="grid grid-cols-3 gap-3">
                <div>
                  <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                    {lang === 'ar' ? 'السعر (نقاط)' : 'Points Price'}
                  </label>
                  <input
                    type="number"
                    min="0"
                    value={editItemPricePoints}
                    onChange={(e) => setEditItemPricePoints(Number(e.target.value))}
                    className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-bold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                    {lang === 'ar' ? 'السعر (عملات)' : 'Coins Price'}
                  </label>
                  <input
                    type="number"
                    min="0"
                    value={editItemPriceCoins}
                    onChange={(e) => setEditItemPriceCoins(Number(e.target.value))}
                    className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-bold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                  />
                </div>
                <div>
                  <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                    {lang === 'ar' ? 'السعر (EGP)' : 'EGP Price'}
                  </label>
                  <input
                    type="number"
                    min="0"
                    value={editItemPriceEgp}
                    onChange={(e) => setEditItemPriceEgp(Number(e.target.value))}
                    className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-bold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                  />
                </div>
              </div>

              <div>
                <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                  {lang === 'ar' ? 'الحد الأدنى للباقة' : 'Minimum Plan'}
                </label>
                <select
                  value={editItemMinPlan}
                  onChange={(e) => setEditItemMinPlan(e.target.value as any)}
                  className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-bold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                >
                  <option value="free">{lang === 'ar' ? 'مجاني (الكل)' : 'Free (All)'}</option>
                  <option value="silver">{lang === 'ar' ? 'فضي (Silver)' : 'Silver'}</option>
                  <option value="gold">{lang === 'ar' ? 'ذهبي (Gold)' : 'Gold'}</option>
                  <option value="diamond">{lang === 'ar' ? 'ماسي (Diamond)' : 'Diamond'}</option>
                </select>
              </div>

              <div>
                <label className="mb-1 block text-xs font-bold text-slate-600 dark:text-slate-400">
                  {lang === 'ar' ? 'الوصف (عربي)' : 'Description (Arabic)'}
                </label>
                <textarea
                  rows={2}
                  value={editItemDescAr}
                  onChange={(e) => setEditItemDescAr(e.target.value)}
                  className="w-full rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-semibold outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-950 dark:text-white"
                />
              </div>

              <div className="mt-5 flex items-center justify-end gap-2 pt-2">
                <button
                  type="button"
                  onClick={() => setEditingItem(null)}
                  className="rounded-xl px-4 py-2 text-xs font-bold text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"
                >
                  {t.cancel}
                </button>
                <button
                  type="submit"
                  disabled={isSavingItem}
                  className="inline-flex min-h-10 items-center justify-center gap-2 rounded-xl bg-[#EE8361] px-5 py-2 text-xs font-black text-[#14100c] shadow-md shadow-[#007472]/20 transition hover:brightness-110 active:scale-98 disabled:opacity-50 cursor-pointer"
                >
                  {isSavingItem ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}
                  <span>{lang === 'ar' ? 'حفظ التعديلات' : 'Save Changes'}</span>
                </button>
              </div>
            </form>
          </div>
        </div>
      </OverlayPortal>
    )}
  </div>;
}
