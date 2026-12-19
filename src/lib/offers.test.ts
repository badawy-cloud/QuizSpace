import { describe, expect, it } from 'vitest';
import { isValidOfferSlug, moveItem, offerShareUrl, pickOfferText, slugifyOfferTitle, validateOfferImage } from './offers';

describe('offers helpers', () => {
  it('builds valid slugs, with a fallback for Arabic-only titles', () => {
    expect(slugifyOfferTitle('Ramadan Sale!', 'abc123')).toBe('ramadan-sale-abc123');
    expect(slugifyOfferTitle('عرض رمضان', 'abc123')).toBe('offer-abc123');
    expect(isValidOfferSlug(slugifyOfferTitle('Big Deal'))).toBe(true);
    expect(isValidOfferSlug('a')).toBe(false);
    expect(isValidOfferSlug('Bad Slug')).toBe(false);
  });
  it('moves items without mutating', () => {
    const list = ['a', 'b', 'c'];
    expect(moveItem(list, 0, 2)).toEqual(['b', 'c', 'a']);
    expect(moveItem(list, 2, 0)).toEqual(['c', 'a', 'b']);
    expect(moveItem(list, 1, 9)).toEqual(['a', 'b', 'c']);
    expect(list).toEqual(['a', 'b', 'c']);
  });
  it('falls back to the other language when one is empty', () => {
    const o = { title_ar: '', title_en: 'Sale', body_ar: 'نص', body_en: '' };
    expect(pickOfferText(o, 'ar')).toEqual({ title: 'Sale', body: 'نص' });
    expect(pickOfferText(o, 'en')).toEqual({ title: 'Sale', body: 'نص' });
  });
  it('builds share links and checks images', () => {
    expect(offerShareUrl('x-1', 'https://www.quiz-space.live/')).toBe('https://www.quiz-space.live/#/offer/x-1');
    expect(validateOfferImage({ type: 'image/png', size: 100 })).toBeNull();
    expect(validateOfferImage({ type: 'application/pdf', size: 100 })).toBe('type');
    expect(validateOfferImage({ type: 'image/png', size: 11 * 1024 * 1024 })).toBe('size');
  });
});
