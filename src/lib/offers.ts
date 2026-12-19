import { supabase, isSupabaseConfigured } from './supabaseClient';

export const OFFERS_BUCKET = 'offers';
export const OFFER_MAX_IMAGE_BYTES = 10 * 1024 * 1024;
export const OFFER_IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'image/avif'];
export const PENDING_OFFER_COUPON_KEY = 'quizspace_pending_offer_coupon';

export type OfferSize = 'small' | 'medium' | 'large';
export type OfferStatus = 'draft' | 'published';
export const OFFER_SIZES: OfferSize[] = ['small', 'medium', 'large'];

/** Full row, as the admin sees it. */
export interface AdminOffer {
  id: string;
  slug: string;
  title_ar: string;
  title_en: string;
  body_ar: string;
  body_en: string;
  image_url: string | null;
  size: OfferSize;
  status: OfferStatus;
  coupon_id: string | null;
  sort_order: number;
  notified_at: string | null;
  created_at: string;
  updated_at: string;
}

/** What a visitor sees: no coupon code in the list. */
export interface PublicOffer {
  id: string;
  slug: string;
  title_ar: string;
  title_en: string;
  body_ar: string;
  body_en: string;
  image_url: string | null;
  size: OfferSize;
  sort_order?: number;
  has_coupon?: boolean;
  discount_percent?: number | null;
  coupon_code?: string | null;
}

export interface OfferDraft {
  id?: string;
  slug: string;
  title_ar: string;
  title_en: string;
  body_ar: string;
  body_en: string;
  image_url: string | null;
  size: OfferSize;
  status: OfferStatus;
  coupon_id: string | null;
}

export function slugifyOfferTitle(title: string, suffix = ''): string {
  const base = title
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 40)
    .replace(/-+$/g, '');
  const tail = suffix || Math.random().toString(36).slice(2, 8);
  return base ? `${base}-${tail}` : `offer-${tail}`;
}

export function isValidOfferSlug(slug: string): boolean {
  return /^[a-z0-9][a-z0-9-]{2,59}$/.test(slug);
}

export function pickOfferText(offer: Pick<PublicOffer, 'title_ar' | 'title_en' | 'body_ar' | 'body_en'>, lang: 'ar' | 'en') {
  const title = (lang === 'ar' ? offer.title_ar || offer.title_en : offer.title_en || offer.title_ar) || '';
  const body = (lang === 'ar' ? offer.body_ar || offer.body_en : offer.body_en || offer.body_ar) || '';
  return { title, body };
}

/** Moves one item and returns a new array (used by drag and drop and the arrow buttons). */
export function moveItem<T>(items: T[], from: number, to: number): T[] {
  if (from === to || from < 0 || to < 0 || from >= items.length || to >= items.length) return items.slice();
  const next = items.slice();
  const [item] = next.splice(from, 1);
  next.splice(to, 0, item);
  return next;
}

export function offerShareUrl(slug: string, origin: string): string {
  return `${origin.replace(/\/$/, '')}/#/offer/${slug}`;
}

export function validateOfferImage(file: { type: string; size: number }): string | null {
  if (!OFFER_IMAGE_TYPES.includes(file.type)) return 'type';
  if (file.size > OFFER_MAX_IMAGE_BYTES) return 'size';
  return null;
}

export async function getPublishedOffers(): Promise<PublicOffer[]> {
  if (!isSupabaseConfigured) return [];
  const { data, error } = await supabase.rpc('get_published_offers');
  if (error) throw error;
  return (data || []) as PublicOffer[];
}

export async function getOfferBySlug(slug: string): Promise<PublicOffer | null> {
  if (!isSupabaseConfigured) return null;
  const { data, error } = await supabase.rpc('get_offer_by_slug', { p_slug: slug });
  if (error) throw error;
  const row = Array.isArray(data) ? data[0] : data;
  return (row as PublicOffer) || null;
}

export async function adminListOffers(): Promise<AdminOffer[]> {
  const { data, error } = await supabase.rpc('admin_list_offers');
  if (error) throw error;
  return (data || []) as AdminOffer[];
}

export async function adminSaveOffer(offer: OfferDraft, notify: boolean): Promise<AdminOffer> {
  const { data, error } = await supabase.rpc('admin_save_offer', { p_offer: offer, p_notify: notify });
  if (error) throw error;
  return (Array.isArray(data) ? data[0] : data) as AdminOffer;
}

export async function adminDeleteOffer(id: string): Promise<void> {
  const { error } = await supabase.rpc('admin_delete_offer', { p_id: id });
  if (error) throw error;
}

export async function adminReorderOffers(ids: string[]): Promise<void> {
  const { error } = await supabase.rpc('admin_reorder_offers', { p_ids: ids });
  if (error) throw error;
}

export async function uploadOfferImage(file: File): Promise<string> {
  const problem = validateOfferImage(file);
  if (problem === 'type') throw new Error('invalid-type');
  if (problem === 'size') throw new Error('too-large');
  const ext = (file.type.split('/')[1] || 'jpg').replace('jpeg', 'jpg');
  const path = `images/${crypto.randomUUID()}.${ext}`;
  const { error } = await supabase.storage.from(OFFERS_BUCKET).upload(path, file, {
    contentType: file.type,
    cacheControl: '31536000',
    upsert: false,
  });
  if (error) throw error;
  const { data } = supabase.storage.from(OFFERS_BUCKET).getPublicUrl(path);
  if (!data?.publicUrl) throw new Error('no-url');
  return data.publicUrl;
}

export function stashPendingOfferCoupon(code: string): void {
  try {
    localStorage.setItem(PENDING_OFFER_COUPON_KEY, code.trim().toUpperCase());
  } catch { /* storage unavailable */ }
}

export function takePendingOfferCoupon(): string | null {
  try {
    const code = localStorage.getItem(PENDING_OFFER_COUPON_KEY);
    if (code) localStorage.removeItem(PENDING_OFFER_COUPON_KEY);
    return code || null;
  } catch {
    return null;
  }
}

/** localStorage key: offers whose popup this device has already seen (per device, like feature announcements). */
export const SEEN_OFFERS_KEY = 'quizspace_seen_offers';

type StorageLike = Pick<Storage, 'getItem' | 'setItem'> | null;

function defaultStorage(): StorageLike {
  try {
    return typeof localStorage !== 'undefined' ? localStorage : null;
  } catch {
    return null;
  }
}

/** Ids of offers already shown in the popup on this device. */
export function getSeenOfferIds(storage: StorageLike = defaultStorage()): string[] {
  if (!storage) return [];
  try {
    const parsed = JSON.parse(storage.getItem(SEEN_OFFERS_KEY) || '[]');
    return Array.isArray(parsed) ? parsed.filter((value): value is string => typeof value === 'string') : [];
  } catch {
    return [];
  }
}

/** Remembers an offer as seen on this device; returns the updated list. */
export function markOfferSeen(id: string, storage: StorageLike = defaultStorage()): string[] {
  if (!storage) return [];
  const seen = getSeenOfferIds(storage);
  if (!seen.includes(id)) seen.push(id);
  try {
    storage.setItem(SEEN_OFFERS_KEY, JSON.stringify(seen));
  } catch {
    // Private mode quota errors: the popup simply shows again next open.
  }
  return seen;
}

/** The first published offer (list order) this device has not seen yet, or null. */
export function pickUnseenOffer<T extends { id: string }>(offers: T[], seen: string[]): T | null {
  return offers.find((offer) => !seen.includes(offer.id)) || null;
}
