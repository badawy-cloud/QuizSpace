import React, { useCallback, useEffect, useRef, useState } from 'react';
import { ArrowDown, ArrowUp, Copy, Edit2, Eye, GripVertical, ImagePlus, Loader2, Plus, Trash2, X } from 'lucide-react';
import { getCoupons } from '../lib/db';
import {
  AdminOffer, OFFER_SIZES, OfferDraft, OfferSize, OfferStatus, adminDeleteOffer, adminListOffers, adminReorderOffers,
  adminSaveOffer, isValidOfferSlug, moveItem, offerShareUrl, slugifyOfferTitle, uploadOfferImage,
} from '../lib/offers';
import { OfferCard, OFFER_SIZE_CLASS } from './OfferCard';
import OverlayPortal from './OverlayPortal';
import { showToast } from './Toast';

const emptyDraft = (): OfferDraft => ({
  slug: slugifyOfferTitle(''), title_ar: '', title_en: '', body_ar: '', body_en: '',
  image_url: null, size: 'medium', status: 'draft', coupon_id: null,
});

const toDraft = (o: AdminOffer): OfferDraft => ({
  id: o.id, slug: o.slug, title_ar: o.title_ar, title_en: o.title_en, body_ar: o.body_ar, body_en: o.body_en,
  image_url: o.image_url, size: o.size, status: o.status, coupon_id: o.coupon_id,
});

const inputClass = 'w-full rounded-xl border border-slate-200 bg-white px-3 py-2 text-sm font-semibold text-slate-900 outline-none focus:border-[#2AC3BB] dark:border-slate-700 dark:bg-slate-900 dark:text-white';

export default function AdminOffersPanel({ lang }: { lang: 'ar' | 'en' }) {
  const isAr = lang === 'ar';
  const [offers, setOffers] = useState<AdminOffer[]>([]);
  const [coupons, setCoupons] = useState<any[]>([]);
  const [loading, setLoading] = useState(true);
  const [draft, setDraft] = useState<OfferDraft | null>(null);
  const [notify, setNotify] = useState(true);
  const [saving, setSaving] = useState(false);
  const [uploading, setUploading] = useState(false);
  const [preview, setPreview] = useState<OfferDraft | null>(null);
  const [dragIndex, setDragIndex] = useState<number | null>(null);
  const fileRef = useRef<HTMLInputElement>(null);

  const t = (ar: string, en: string) => (isAr ? ar : en);

  const load = useCallback(async () => {
    setLoading(true);
    try {
      const [rows, couponRows] = await Promise.all([adminListOffers(), getCoupons().catch(() => [])]);
      setOffers(rows);
      setCoupons(couponRows);
    } catch (error) {
      console.error('Offers load failed', error);
      showToast('error', t('تعذر تحميل العروض. تأكد من تطبيق ملف الـ migration.', 'Could not load offers. Make sure the offers migration is applied.'));
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => { void load(); }, [load]);

  const persistOrder = async (next: AdminOffer[]) => {
    const previous = offers;
    setOffers(next);
    try {
      await adminReorderOffers(next.map((o) => o.id));
    } catch (error) {
      console.error('Reorder failed', error);
      setOffers(previous);
      showToast('error', t('تعذر حفظ الترتيب.', 'Could not save the order.'));
    }
  };

  const handleImage = async (file: File | undefined) => {
    if (!file || !draft) return;
    setUploading(true);
    try {
      const url = await uploadOfferImage(file);
      setDraft((d) => (d ? { ...d, image_url: url } : d));
    } catch (error: any) {
      const message = error?.message === 'invalid-type'
        ? t('نوع الصورة غير مدعوم. استخدم JPG أو PNG أو WebP أو GIF أو AVIF.', 'Unsupported image type. Use JPG, PNG, WebP, GIF or AVIF.')
        : error?.message === 'too-large'
          ? t('الصورة أكبر من 10 ميجابايت.', 'The image is larger than 10 MB.')
          : t('تعذر رفع الصورة.', 'Image upload failed.');
      showToast('error', message);
    } finally {
      setUploading(false);
      if (fileRef.current) fileRef.current.value = '';
    }
  };

  const handleSave = async () => {
    if (!draft) return;
    if (!isValidOfferSlug(draft.slug)) {
      showToast('error', t('الرابط المختصر يجب أن يكون حروفاً إنجليزية صغيرة وأرقاماً وشرطات (3 أحرف على الأقل).', 'The link name must be lowercase letters, numbers and dashes (3+ characters).'));
      return;
    }
    if (!draft.title_ar.trim() && !draft.title_en.trim()) {
      showToast('error', t('اكتب عنواناً للعرض.', 'Add a title for the offer.'));
      return;
    }
    setSaving(true);
    try {
      const saved = await adminSaveOffer(draft, notify);
      const wasNotified = Boolean(saved.notified_at);
      showToast('success', draft.status === 'published' && notify && wasNotified && !draft.id
        ? t('تم نشر العرض وإرسال الإشعار.', 'Offer published and notification sent.')
        : t('تم حفظ العرض.', 'Offer saved.'));
      setDraft(null);
      await load();
    } catch (error: any) {
      console.error('Offer save failed', error);
      const duplicate = String(error?.message || '').includes('offers_slug_key');
      showToast('error', duplicate ? t('هذا الرابط المختصر مستخدم بالفعل.', 'That link name is already used.') : t('تعذر حفظ العرض.', 'Could not save the offer.'));
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async (offer: AdminOffer) => {
    if (!window.confirm(t(`حذف العرض «${offer.title_ar || offer.title_en}» نهائياً؟`, `Delete "${offer.title_en || offer.title_ar}" permanently?`))) return;
    try {
      await adminDeleteOffer(offer.id);
      setOffers((prev) => prev.filter((o) => o.id !== offer.id));
    } catch (error) {
      console.error('Offer delete failed', error);
      showToast('error', t('تعذر حذف العرض.', 'Could not delete the offer.'));
    }
  };

  const copyLink = async (offer: AdminOffer) => {
    try {
      await navigator.clipboard.writeText(offerShareUrl(offer.slug, window.location.origin));
      showToast('success', t('تم نسخ رابط العرض.', 'Offer link copied.'));
    } catch {
      showToast('error', t('تعذر نسخ الرابط.', 'Could not copy the link.'));
    }
  };

  const coupon = (id: string | null) => coupons.find((c) => c.id === id);
  const previewData = (d: OfferDraft) => {
    const c = coupon(d.coupon_id);
    return { ...d, image_url: d.image_url, discount_percent: c?.discount_percent ?? null, has_coupon: Boolean(c) };
  };
  const field = <K extends keyof OfferDraft>(key: K, value: OfferDraft[K]) => setDraft((d) => (d ? { ...d, [key]: value } : d));
  const sizeLabel: Record<OfferSize, string> = { small: t('صغير', 'Small'), medium: t('متوسط', 'Medium'), large: t('كبير', 'Large') };
  const alreadyNotified = Boolean(draft?.id && offers.find((o) => o.id === draft.id)?.notified_at);

  return (
    <div className="space-y-5" dir={isAr ? 'rtl' : 'ltr'}>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h3 className="text-xl font-black text-slate-900 dark:text-white">{t('العروض', 'Offers')}</h3>
          <p className="mt-1 text-xs font-semibold text-slate-600 dark:text-slate-400">
            {t('أضف العروض، رتّبها بالسحب، واربط كل عرض بكوبون اختياري.', 'Create offers, drag to reorder, and link each to an optional coupon.')}
          </p>
        </div>
        <button type="button" onClick={() => { setNotify(true); setDraft(emptyDraft()); }} className="inline-flex items-center gap-2 rounded-2xl bg-[#007472] px-4 py-2.5 text-sm font-black text-white shadow">
          <Plus className="h-4 w-4" />{t('عرض جديد', 'New offer')}
        </button>
      </div>

      {loading ? (
        <div className="flex justify-center py-12"><Loader2 className="h-7 w-7 animate-spin text-[#007472]" /></div>
      ) : offers.length === 0 ? (
        <p className="rounded-2xl border border-dashed border-slate-300 p-8 text-center text-sm font-bold text-slate-500 dark:border-slate-700">{t('لا توجد عروض بعد.', 'No offers yet.')}</p>
      ) : (
        <ul className="space-y-2">
          {offers.map((offer, index) => (
            <li
              key={offer.id}
              draggable
              onDragStart={() => setDragIndex(index)}
              onDragOver={(e) => e.preventDefault()}
              onDrop={() => { if (dragIndex !== null) void persistOrder(moveItem(offers, dragIndex, index)); setDragIndex(null); }}
              onDragEnd={() => setDragIndex(null)}
              className={`flex items-center gap-3 rounded-2xl border border-slate-200 bg-white p-3 dark:border-slate-800 dark:bg-slate-900 ${dragIndex === index ? 'opacity-50' : ''}`}
            >
              <GripVertical className="h-5 w-5 shrink-0 cursor-grab text-slate-400" aria-hidden />
              <div className="h-14 w-20 shrink-0 overflow-hidden rounded-xl bg-slate-100 dark:bg-slate-800">
                {offer.image_url && <img src={offer.image_url} alt="" loading="lazy" decoding="async" className="h-full w-full object-cover" />}
              </div>
              <div className="min-w-0 flex-1">
                <p className="truncate text-sm font-black text-slate-900 dark:text-white">{offer.title_ar || offer.title_en}</p>
                <p className="truncate text-xs font-semibold text-slate-500">
                  {offer.status === 'published' ? t('منشور', 'Published') : t('مسودة', 'Draft')} · {sizeLabel[offer.size]}
                  {offer.coupon_id ? ` · ${coupon(offer.coupon_id)?.code || offer.coupon_id}` : ''}
                </p>
              </div>
              <div className="flex shrink-0 items-center gap-1">
                <button type="button" aria-label={t('أعلى', 'Move up')} disabled={index === 0} onClick={() => void persistOrder(moveItem(offers, index, index - 1))} className="rounded-lg p-2 text-slate-500 hover:bg-slate-100 disabled:opacity-30 dark:hover:bg-slate-800"><ArrowUp className="h-4 w-4" /></button>
                <button type="button" aria-label={t('أسفل', 'Move down')} disabled={index === offers.length - 1} onClick={() => void persistOrder(moveItem(offers, index, index + 1))} className="rounded-lg p-2 text-slate-500 hover:bg-slate-100 disabled:opacity-30 dark:hover:bg-slate-800"><ArrowDown className="h-4 w-4" /></button>
                <button type="button" aria-label={t('معاينة', 'Preview')} onClick={() => setPreview(toDraft(offer))} className="rounded-lg p-2 text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"><Eye className="h-4 w-4" /></button>
                <button type="button" aria-label={t('نسخ الرابط', 'Copy link')} onClick={() => void copyLink(offer)} className="rounded-lg p-2 text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800"><Copy className="h-4 w-4" /></button>
                <button type="button" aria-label={t('تعديل', 'Edit')} onClick={() => { setNotify(true); setDraft(toDraft(offer)); }} className="rounded-lg p-2 text-[#007472] hover:bg-slate-100 dark:hover:bg-slate-800"><Edit2 className="h-4 w-4" /></button>
                <button type="button" aria-label={t('حذف', 'Delete')} onClick={() => void handleDelete(offer)} className="rounded-lg p-2 text-red-500 hover:bg-red-50 dark:hover:bg-red-950/40"><Trash2 className="h-4 w-4" /></button>
              </div>
            </li>
          ))}
        </ul>
      )}

      {draft && (
        <OverlayPortal>
          <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-black/70 p-4 backdrop-blur-md" dir={isAr ? 'rtl' : 'ltr'}>
            <div className="my-auto max-h-[92dvh] w-full max-w-2xl space-y-4 overflow-y-auto rounded-[28px] border border-slate-200 bg-white p-5 shadow-2xl dark:border-[#2AC3BB]/30 dark:bg-[#090D10] sm:p-7">
              <div className="flex items-center justify-between">
                <h4 className="text-lg font-black text-slate-900 dark:text-white">{draft.id ? t('تعديل العرض', 'Edit offer') : t('عرض جديد', 'New offer')}</h4>
                <button type="button" aria-label={t('إغلاق', 'Close')} onClick={() => setDraft(null)} className="rounded-lg p-2 text-slate-500"><X className="h-5 w-5" /></button>
              </div>

              <div>
                <div className="relative h-40 overflow-hidden rounded-2xl border border-dashed border-slate-300 bg-slate-50 dark:border-slate-700 dark:bg-slate-900">
                  {draft.image_url && <img src={draft.image_url} alt="" className="h-full w-full object-cover" />}
                  <button type="button" onClick={() => fileRef.current?.click()} disabled={uploading} className="absolute inset-0 flex items-center justify-center gap-2 text-sm font-black text-slate-600 hover:bg-black/10 dark:text-slate-300">
                    {uploading ? <Loader2 className="h-5 w-5 animate-spin" /> : <ImagePlus className="h-5 w-5" />}
                    <span className="rounded-full bg-white/90 px-3 py-1 text-slate-800 shadow">{draft.image_url ? t('تغيير الصورة', 'Change image') : t('رفع صورة', 'Upload image')}</span>
                  </button>
                </div>
                <input ref={fileRef} type="file" accept="image/jpeg,image/png,image/webp,image/gif,image/avif" className="hidden" onChange={(e) => void handleImage(e.target.files?.[0])} />
              </div>

              <div className="grid gap-3 sm:grid-cols-2">
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('العنوان (عربي)', 'Title (Arabic)')}
                  <input dir="rtl" className={inputClass} value={draft.title_ar} onChange={(e) => field('title_ar', e.target.value)} maxLength={120} />
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('العنوان (إنجليزي)', 'Title (English)')}
                  <input dir="ltr" className={inputClass} value={draft.title_en} onChange={(e) => field('title_en', e.target.value)} maxLength={120} />
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('النص (عربي)', 'Text (Arabic)')}
                  <textarea dir="rtl" rows={3} className={inputClass} value={draft.body_ar} onChange={(e) => field('body_ar', e.target.value)} maxLength={800} />
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('النص (إنجليزي)', 'Text (English)')}
                  <textarea dir="ltr" rows={3} className={inputClass} value={draft.body_en} onChange={(e) => field('body_en', e.target.value)} maxLength={800} />
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('الحجم', 'Size')}
                  <select className={inputClass} value={draft.size} onChange={(e) => field('size', e.target.value as OfferSize)}>
                    {OFFER_SIZES.map((s) => <option key={s} value={s}>{sizeLabel[s]}</option>)}
                  </select>
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('الحالة', 'Status')}
                  <select className={inputClass} value={draft.status} onChange={(e) => field('status', e.target.value as OfferStatus)}>
                    <option value="draft">{t('مسودة', 'Draft')}</option>
                    <option value="published">{t('منشور', 'Published')}</option>
                  </select>
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('كوبون مرتبط (اختياري)', 'Linked coupon (optional)')}
                  <select className={inputClass} value={draft.coupon_id || ''} onChange={(e) => field('coupon_id', e.target.value || null)}>
                    <option value="">{t('بدون كوبون', 'No coupon')}</option>
                    {coupons.map((c) => <option key={c.id} value={c.id}>{c.code} ({c.discount_percent}%)</option>)}
                  </select>
                </label>
                <label className="space-y-1 text-xs font-black text-slate-600 dark:text-slate-300">{t('اسم الرابط', 'Link name')}
                  <input dir="ltr" className={inputClass} value={draft.slug} onChange={(e) => field('slug', e.target.value.toLowerCase())} maxLength={60} />
                  <span dir="ltr" className="block text-start text-[11px] font-semibold text-slate-500">{`/#/offer/${draft.slug}`}</span>
                </label>
              </div>

              {draft.status === 'published' && !alreadyNotified && (
                <label className="flex items-center gap-2 text-sm font-bold text-slate-700 dark:text-slate-200">
                  <input type="checkbox" checked={notify} onChange={(e) => setNotify(e.target.checked)} className="h-4 w-4 accent-[#007472]" />
                  {t('أرسل إشعاراً لكل المستخدمين عند النشر', 'Notify all users when published')}
                </label>
              )}
              {alreadyNotified && <p className="text-xs font-bold text-slate-500">{t('تم إرسال إشعار لهذا العرض من قبل ولن يُرسل مرة أخرى.', 'This offer was already announced; no second notification will be sent.')}</p>}

              <div className="flex flex-wrap justify-end gap-2 pt-2">
                <button type="button" onClick={() => setPreview(draft)} className="rounded-2xl border border-slate-300 px-4 py-2.5 text-sm font-black text-slate-700 dark:border-slate-700 dark:text-slate-200">{t('معاينة', 'Preview')}</button>
                <button type="button" onClick={() => void handleSave()} disabled={saving || uploading} className="inline-flex items-center gap-2 rounded-2xl bg-[#007472] px-5 py-2.5 text-sm font-black text-white disabled:opacity-60">
                  {saving && <Loader2 className="h-4 w-4 animate-spin" />}{t('حفظ', 'Save')}
                </button>
              </div>
            </div>
          </div>
        </OverlayPortal>
      )}

      {preview && (
        <OverlayPortal>
          <div className="fixed inset-0 z-[60] flex items-center justify-center overflow-y-auto bg-black/80 p-4" onClick={() => setPreview(null)} dir={isAr ? 'rtl' : 'ltr'}>
            <div className="my-auto w-full max-w-3xl space-y-3" onClick={(e) => e.stopPropagation()}>
              <div className="flex items-center justify-between text-white">
                <span className="text-sm font-black">{t('معاينة كما يراها المستخدم', 'Preview as visitors see it')}</span>
                <button type="button" aria-label={t('إغلاق', 'Close')} onClick={() => setPreview(null)}><X className="h-5 w-5" /></button>
              </div>
              <div className="grid grid-cols-1 gap-4 rounded-3xl bg-slate-100 p-4 dark:bg-slate-950 md:grid-cols-6">
                <div className={OFFER_SIZE_CLASS[preview.size]}><OfferCard offer={previewData(preview) as any} lang={lang} /></div>
              </div>
            </div>
          </div>
        </OverlayPortal>
      )}
    </div>
  );
}
