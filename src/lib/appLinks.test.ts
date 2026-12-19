import { describe, expect, it, vi } from 'vitest';
import { isOfferLink, openAppLink } from './appLinks';

describe('isOfferLink', () => {
  it('matches single-offer hash links', () => {
    expect(isOfferLink('/#/offer/winter-sale')).toBe(true);
    expect(isOfferLink('#/offer/winter-sale')).toBe(true);
  });
  it('rejects other links', () => {
    expect(isOfferLink('/#/dashboard/offers')).toBe(false);
    expect(isOfferLink(null)).toBe(false);
    expect(isOfferLink('https://evil.example/#/offer/x')).toBe(false);
  });
});

describe('openAppLink', () => {
  it('navigates to internal hash routes', () => {
    const pushState = vi.fn();
    (globalThis as any).window = { location: { pathname: '/' }, history: { pushState } };
    expect(openAppLink('/#/offer/winter-sale')).toBe(true);
    expect(pushState).toHaveBeenCalledWith(null, '', '/#/offer/winter-sale');
    expect(openAppLink('#/dashboard/offers')).toBe(true);
    expect(pushState).toHaveBeenLastCalledWith(null, '', '/#/dashboard/offers');
  });
  it('refuses external and malformed links', () => {
    const pushState = vi.fn();
    (globalThis as any).window = { location: { pathname: '/' }, history: { pushState } };
    expect(openAppLink('https://evil.example/#/offer/x')).toBe(false);
    expect(openAppLink('javascript:alert(1)')).toBe(false);
    expect(openAppLink('')).toBe(false);
    expect(openAppLink(null)).toBe(false);
    expect(pushState).not.toHaveBeenCalled();
  });
});
