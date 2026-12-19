import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { renderToStaticMarkup } from 'react-dom/server';
import { CouponBar } from './CouponBar';
import { DiscountCard } from './DiscountCard';
import {
  formatCouponValidity,
  isCouponRedeemable,
  type DisplayCoupon,
} from '../../lib/couponDisplay';

const coupon: DisplayCoupon = {
  id: 'row-1',
  code: 'SAMPLE25',
  percent: 25,
  planLabel: 'الباقة الذهبية للمعلمين',
  vip: false,
  validTo: '2026-12-31T23:59:59+02:00',
};

const barSource = readFileSync(new URL('./CouponBar.tsx', import.meta.url), 'utf8');
const cardSource = readFileSync(new URL('./DiscountCard.tsx', import.meta.url), 'utf8');
const cssSource = readFileSync(new URL('../../index.css', import.meta.url), 'utf8');
const storeSource = readFileSync(new URL('../../pages/StorePage.tsx', import.meta.url), 'utf8');
const profileSource = readFileSync(new URL('../../pages/UserProfile.tsx', import.meta.url), 'utf8');

describe('the coupon bar exists only while a coupon can still be redeemed', () => {
  it('renders nothing when the database has no live coupon', () => {
    expect(renderToStaticMarkup(<CouponBar coupon={null} lang="ar" />)).toBe('');
  });

  it('renders nothing when the coupon section has switched it off', () => {
    expect(renderToStaticMarkup(<CouponBar coupon={coupon} lang="ar" visible={false} />)).toBe('');
  });

  it('renders a full-width button carrying the discount, the plan and the code', () => {
    const html = renderToStaticMarkup(<CouponBar coupon={coupon} lang="ar" />);
    expect(html).toContain('class="qs-coupon-bar"');
    expect(html).toContain('id="qs-coupon-bar"');
    expect(html).toContain('aria-haspopup="dialog"');
    expect(html).toContain('خصم 25%');
    expect(html).toContain('الباقة الذهبية للمعلمين');
    expect(html).toContain('SAMPLE25');
  });

  it('lays the ticker out left to right so an RTL page cannot push it out of the window', () => {
    const html = renderToStaticMarkup(<CouponBar coupon={coupon} lang="ar" />);
    // In an RTL page the track would otherwise pin to the right edge and the
    // animation would slide the whole band out of view, leaving it empty.
    expect(html).toMatch(/<button[^>]*dir="ltr"[^>]*class="qs-coupon-bar"/);
    expect(cssSource).toMatch(/\.qs-coupon-bar \{[^}]*direction: ltr;/);
  });

  it('keeps the moving copies away from a screen reader and labels the button once', () => {
    const html = renderToStaticMarkup(<CouponBar coupon={coupon} lang="ar" />);
    expect(html).toMatch(/<span class="qs-coupon-track" dir="ltr" aria-hidden="true">/);
    expect(html).toContain('aria-label="كوبون خصم 25% — اضغط لعرض الكارت"');
  });
});

describe('the discount card shows the row it was handed', () => {
  const html = renderToStaticMarkup(
    <DiscountCard coupon={coupon} lang="ar" onClose={() => {}} onOpenBilling={() => {}} />,
  );

  it('prints the percent, the plan, the code and the expiry', () => {
    expect(html).toContain('25%');
    expect(html).toContain('خصم على الباقة الذهبية للمعلمين');
    expect(html).toContain('SAMPLE25');
    expect(html).toContain('صالح حتى 31 ديسمبر 2026');
  });

  it('offers the copy button and the way to billing', () => {
    expect(html).toContain('انسخ الكود');
    expect(html).toContain('ابدأ في Quiz Space');
    expect(html).toContain('role="status"');
  });

  it('carries the VIP badge only when the coupon plan is the VIP one', () => {
    expect(html).not.toContain('qs-card-vip');
    const vipHtml = renderToStaticMarkup(
      <DiscountCard coupon={{ ...coupon, vip: true }} lang="ar" onClose={() => {}} />,
    );
    expect(vipHtml).toContain('qs-card-vip');
  });

  it('uses icons, not emoji or a gift box, as the spec asks', () => {
    expect(cardSource).not.toMatch(/[✓✕🎁]/);
    expect(cardSource).not.toMatch(/qs-card-gift/);
  });
});

describe('no coupon value is written into the components', () => {
  it('takes the code, percent, plan and expiry from props only', () => {
    for (const source of [barSource, cardSource]) {
      expect(source).not.toMatch(/QUIZ\d/);
      expect(source).not.toMatch(/discount_percent\s*=\s*\d/);
    }
    expect(barSource).toContain('coupon.code');
    expect(barSource).toContain('coupon.percent');
    expect(cardSource).toContain('formatCouponValidity(coupon');
  });
});

describe('a coupon counts only while the database would still redeem it', () => {
  const now = new Date('2026-12-10T12:00:00+02:00');

  it('accepts an active coupon inside its window with uses left', () => {
    expect(isCouponRedeemable(
      { is_active: true, expiry_date: '2026-12-31T23:59:59+02:00', used_count: 0, max_uses: 100 },
      now,
    )).toBe(true);
  });

  it('rejects a switched-off coupon', () => {
    expect(isCouponRedeemable(
      { is_active: false, expiry_date: '2026-12-31T23:59:59+02:00', used_count: 0, max_uses: 100 },
      now,
    )).toBe(false);
  });

  it('rejects an expired coupon and one that ran out of uses', () => {
    expect(isCouponRedeemable(
      { is_active: true, expiry_date: '2026-12-02T00:00:00+00:00', used_count: 0, max_uses: 100 },
      now,
    )).toBe(false);
    expect(isCouponRedeemable(
      { is_active: true, expiry_date: '2026-12-31T23:59:59+02:00', used_count: 100, max_uses: 100 },
      now,
    )).toBe(false);
  });

  it('accepts a coupon with no end date', () => {
    expect(isCouponRedeemable(
      { is_active: true, expiry_date: null, used_count: 1, max_uses: 5 },
      now,
    )).toBe(true);
  });
});

describe('the validity line is built from the row', () => {
  it('reads as a date the page already uses', () => {
    expect(formatCouponValidity({ validTo: '2026-12-31T23:59:59+02:00' }, 'ar')).toBe('صالح حتى 31 ديسمبر 2026');
    expect(formatCouponValidity({ validTo: '2026-12-31T23:59:59+02:00' }, 'en')).toBe('Valid until 31 December 2026');
  });

  it('says nothing when the coupon has no end date', () => {
    expect(formatCouponValidity({ validTo: null }, 'ar')).toBeNull();
  });
});

describe('the bar and the switch are wired into the pages', () => {
  it('puts the bar at the top of the games page, above the hero', () => {
    const bar = storeSource.indexOf('<CouponBar');
    const hero = storeSource.indexOf('qs-bleed-glow');
    expect(bar).toBeGreaterThan(-1);
    expect(hero).toBeGreaterThan(-1);
    expect(bar).toBeLessThan(hero);
    expect(storeSource).toContain("onOpenBilling={() => onNavigate('billing')}");
  });

  it('puts the show/hide switch in the coupon section, with its state visible', () => {
    const section = profileSource.indexOf('تفعيل كوبون ترقية');
    const toggle = profileSource.indexOf('qs-coupon-toggle');
    expect(section).toBeGreaterThan(-1);
    expect(toggle).toBeGreaterThan(section);
    expect(profileSource).toContain('aria-pressed={couponsVisible}');
    expect(profileSource).toContain("'إخفاء الكوبونات'");
    expect(profileSource).toContain("'إظهار الكوبونات'");
  });
});
