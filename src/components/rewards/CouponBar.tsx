import * as React from 'react';
import OverlayPortal from '../OverlayPortal';
import { DiscountCard } from './DiscountCard';
import type { CouponLang, DisplayCoupon } from '../../lib/couponDisplay';

export interface CouponBarProps {
  coupon: DisplayCoupon | null;
  lang: CouponLang;
  /** Set by the coupon section's show/hide switch; the bar obeys it. */
  visible?: boolean;
  onOpenBilling?: () => void;
  className?: string;
}

const markUrl = `${(import.meta.env.BASE_URL || '/').replace(/\/?$/, '/')}brand/marks/qs-trace-dark.svg`;

// Four segments per half, so the loop is wider than a phone screen and the seam
// never shows on the way round.
const SEGMENTS_PER_HALF = 4;

/**
 * The coupon ticker at the top of the games page. It exists only while the database
 * has a coupon that can still be redeemed, and tapping it opens the discount card
 * over the page.
 */
export function CouponBar({ coupon, lang, visible = true, onOpenBilling, className = '' }: CouponBarProps) {
  const isAr = lang === 'ar';
  const [open, setOpen] = React.useState(false);
  const barRef = React.useRef<HTMLButtonElement | null>(null);
  const closeRef = React.useRef<HTMLButtonElement | null>(null);

  const close = React.useCallback(() => {
    setOpen(false);
    barRef.current?.focus();
  }, []);

  React.useEffect(() => {
    if (!open) return;
    closeRef.current?.focus();
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        event.stopPropagation();
        close();
      }
    };
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [open, close]);

  // A coupon that stopped being redeemable must take the card down with it.
  React.useEffect(() => {
    if (!coupon) setOpen(false);
  }, [coupon]);

  if (!coupon || !visible) return null;

  const segment = (index: number) => (
    <span className="qs-coupon-seg" dir={isAr ? 'rtl' : 'ltr'} key={index}>
      <img src={markUrl} alt="" aria-hidden="true" className="qs-coupon-mark" draggable={false} />
      <span className="qs-coupon-strong">{isAr ? `خصم ${coupon.percent}%` : `${coupon.percent}% off`}</span>
      <span className="qs-coupon-dot" aria-hidden="true" />
      {coupon.planLabel && (
        <>
          <span className="qs-coupon-plan">{coupon.planLabel}</span>
          <span className="qs-coupon-dot" aria-hidden="true" />
        </>
      )}
      <span className="qs-coupon-code" dir="ltr">{coupon.code}</span>
    </span>
  );

  const segments = Array.from({ length: SEGMENTS_PER_HALF * 2 }, (_, index) => segment(index));
  const label = isAr
    ? `كوبون خصم ${coupon.percent}% — اضغط لعرض الكارت`
    : `${coupon.percent}% off coupon — open the card`;

  return (
    <div className={`qs-coupon-band ${className}`.trim()}>
      <button
        type="button"
        ref={barRef}
        id="qs-coupon-bar"
        dir="ltr"
        className="qs-coupon-bar"
        onClick={() => setOpen(true)}
        aria-haspopup="dialog"
        aria-expanded={open}
        aria-label={label}
      >
        <span className="qs-coupon-track" dir="ltr" aria-hidden="true">{segments}</span>
      </button>

      {open && (
        <OverlayPortal>
          <div className="qs-coupon-popover" onClick={close}>
            <div
              className="qs-coupon-popover-inner"
              onClick={(event) => event.stopPropagation()}
            >
              <DiscountCard
                coupon={coupon}
                lang={lang}
                onClose={close}
                onOpenBilling={onOpenBilling}
                closeButtonRef={closeRef}
              />
            </div>
          </div>
        </OverlayPortal>
      )}
    </div>
  );
}

export default CouponBar;
