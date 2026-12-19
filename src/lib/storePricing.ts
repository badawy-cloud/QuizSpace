export type StorePriceInput = {
  price_egp?: number | string | null;
  price_points?: number | null;
  price_coins?: number | null;
  min_plan?: string | null;
  subscriber_free?: boolean | null;
  subscription_free?: boolean | null;
  is_free?: boolean | null;
  is_active?: boolean | null;
};

export type StorePaymentMode = 'cash' | 'points' | 'coins' | 'free' | 'unavailable';

export type StoreActionAvailabilityInput = {
  isOwned: boolean;
  isLocked: boolean;
  paymentMode: StorePaymentMode;
};

export type StoreBundleBenefitInput = {
  id: string;
  reward_points?: number | null;
};

export function getStorePaymentMode(item: StorePriceInput): {
  mode: StorePaymentMode;
  amount: number;
} {
  const cash = Number(item.price_egp) || 0;
  const coins = Number(item.price_coins) || 0;
  const points = Number(item.price_points) || 0;

  if (cash > 0) return { mode: 'cash', amount: cash };
  if (coins > 0) return { mode: 'coins', amount: coins };
  if (points > 0) return { mode: 'points', amount: points };

  if (
    item.is_free ||
    item.subscriber_free ||
    item.subscription_free ||
    item.is_active === true ||
    (item.min_plan && item.min_plan !== 'none')
  ) {
    return { mode: 'free', amount: 0 };
  }

  return { mode: 'unavailable', amount: 0 };
}

export function isStoreItemActionAvailable({
  isOwned,
  isLocked,
  paymentMode,
}: StoreActionAvailabilityInput): boolean {
  if (isLocked) return false;
  return isOwned || paymentMode !== 'unavailable';
}

export function getStoreBundleBenefitLabel(item: StoreBundleBenefitInput, lang: 'ar' | 'en'): string {
  const rewardPoints = Number(item.reward_points) || 0;
  if (rewardPoints > 0) {
    return lang === 'ar'
      ? `+${rewardPoints.toLocaleString('en-US')} نقطة`
      : `+${rewardPoints.toLocaleString('en-US')} points`;
  }

  if (item.id === 'pass_gold_30d') {
    return lang === 'ar' ? 'عضوية ذهبية لمدة شهر' : 'One-month Gold membership';
  }
  if (item.id === 'pass_diamond_30d') {
    return lang === 'ar' ? 'عضوية ماسية لمدة شهر' : 'One-month Diamond membership';
  }

  return lang === 'ar' ? 'ميزة مميزة' : 'Premium benefit';
}
