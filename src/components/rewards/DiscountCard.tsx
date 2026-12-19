import * as React from 'react';
import { ArrowLeft, Check, Copy, X } from 'lucide-react';
import { formatCouponValidity, type CouponLang, type DisplayCoupon } from '../../lib/couponDisplay';

export interface DiscountCardProps {
  coupon: DisplayCoupon;
  lang: CouponLang;
  onClose: () => void;
  onOpenBilling?: () => void;
  /** The card focuses this on open so a keyboard lands inside it. */
  closeButtonRef?: React.Ref<HTMLButtonElement>;
}

const markUrl = `${(import.meta.env.BASE_URL || '/').replace(/\/?$/, '/')}brand/marks/qs-trace-dark.svg`;

/**
 * The discount card from the owner's reference: a dark striped ticket top with the
 * brand, the discount and the expiry, and a light bottom with the plan, the code and
 * the copy button. Every value is passed in from the database row.
 */
export function DiscountCard({ coupon, lang, onClose, onOpenBilling, closeButtonRef }: DiscountCardProps) {
  const isAr = lang === 'ar';
  const [copied, setCopied] = React.useState(false);
  const copiedTimer = React.useRef<number | null>(null);

  React.useEffect(() => () => {
    if (copiedTimer.current !== null) window.clearTimeout(copiedTimer.current);
  }, []);

  const copyCode = async () => {
    try {
      await navigator.clipboard.writeText(coupon.code);
    } catch {
      // Older browsers refuse the clipboard API; the textarea route still copies.
      const area = document.createElement('textarea');
      area.value = coupon.code;
      area.setAttribute('readonly', '');
      area.style.position = 'fixed';
      area.style.opacity = '0';
      document.body.appendChild(area);
      area.select();
      try {
        document.execCommand('copy');
      } catch {
        // Nothing else to try: the code stays readable on the card.
      }
      document.body.removeChild(area);
    }
    setCopied(true);
    if (copiedTimer.current !== null) window.clearTimeout(copiedTimer.current);
    copiedTimer.current = window.setTimeout(() => setCopied(false), 2000);
  };

  const validity = formatCouponValidity(coupon, lang);
  const planLine = coupon.planLabel
    ? (isAr ? `خصم على ${coupon.planLabel}` : `${coupon.percent}% off ${coupon.planLabel}`)
    : (isAr ? 'خصم على باقات الموقع' : 'Discount on site plans');
  const title = isAr
    ? `كوبون خصم ${coupon.percent}% — ${coupon.code}`
    : `${coupon.percent}% off coupon — ${coupon.code}`;

  return (
    <div className="qs-discount-card" dir={isAr ? 'rtl' : 'ltr'}>
      <button
        type="button"
        className="qs-card-close"
        onClick={onClose}
        aria-label={isAr ? 'إغلاق الكارت' : 'Close the card'}
        ref={closeButtonRef}
      >
        <X className="h-4 w-4" aria-hidden="true" />
      </button>

      <div className="qs-card-top">
        <div className="qs-card-brand">
          <img src={markUrl} alt="" aria-hidden="true" className="qs-card-mark" draggable={false} />
          <span className="qs-card-wordmark">QuizSpace</span>
          {coupon.vip && <span className="qs-card-vip">VIP</span>}
        </div>

        <h2 className="qs-card-title">{title}</h2>
        <p className="qs-card-percent" aria-hidden="true">{coupon.percent}%</p>

        <div className="qs-card-validity">
          <span>{validity || (isAr ? 'كوبون فعّال الآن' : 'Active now')}</span>
          <span className="qs-barcode" aria-hidden="true" />
        </div>
      </div>

      <div className="qs-card-bottom">
        <p className="qs-card-plan">{planLine}</p>
        <p className="qs-card-code" dir="ltr">{coupon.code}</p>

        <button
          type="button"
          className={`qs-copy-btn${copied ? ' qs-copied' : ''}`}
          onClick={copyCode}
        >
          {copied ? <Check className="h-4 w-4" aria-hidden="true" /> : <Copy className="h-4 w-4" aria-hidden="true" />}
          <span>{copied ? (isAr ? 'اتنسخ!' : 'Copied!') : (isAr ? 'انسخ الكود' : 'Copy the code')}</span>
        </button>
        <span className="qs-copy-status" role="status" aria-live="polite">
          {copied ? (isAr ? 'اتنسخ الكود' : 'Code copied') : ''}
        </span>

        {onOpenBilling && (
          <button type="button" className="qs-cta-btn" onClick={onOpenBilling}>
            <span>{isAr ? 'ابدأ في Quiz Space' : 'Start on Quiz Space'}</span>
            <ArrowLeft className="h-4 w-4 rtl:rotate-180" aria-hidden="true" />
          </button>
        )}
      </div>
    </div>
  );
}

export default DiscountCard;
