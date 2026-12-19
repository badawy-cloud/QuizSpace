import { useCallback, useEffect, useState } from 'react';
import {
  COUPON_BAR_VISIBILITY_EVENT,
  readCouponBarVisible,
  writeCouponBarVisible,
} from './couponDisplay';

/**
 * One switch, two screens: the coupon section flips it, the games page obeys it.
 * The value is kept per browser so it holds across pages and reloads.
 */
export function useCouponBarVisibility(): [boolean, (visible: boolean) => void, () => void] {
  const [visible, setVisible] = useState<boolean>(() => readCouponBarVisible());

  useEffect(() => {
    const sync = () => setVisible(readCouponBarVisible());
    window.addEventListener(COUPON_BAR_VISIBILITY_EVENT, sync);
    window.addEventListener('storage', sync);
    return () => {
      window.removeEventListener(COUPON_BAR_VISIBILITY_EVENT, sync);
      window.removeEventListener('storage', sync);
    };
  }, []);

  const set = useCallback((next: boolean) => {
    writeCouponBarVisible(next);
    setVisible(next);
  }, []);

  const toggle = useCallback(() => {
    setVisible((current) => {
      const next = !current;
      writeCouponBarVisible(next);
      return next;
    });
  }, []);

  return [visible, set, toggle];
}
