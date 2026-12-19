import React from 'react';
import { Check, ImagePlus, Loader2, ShieldCheck, Trash2 } from 'lucide-react';
import { adminSetUserVerificationBadge, createVerificationBadge, deleteVerificationBadge, getPublicVerificationBadge, getVerificationBadges, uploadVerificationBadgeImage } from '../lib/db';
import { VerificationBadge } from './VerificationBadge';
import type { VerificationBadgeData } from './VerificationBadge';
import { showToast } from './Toast';
import AdminBadgePackUpload from './AdminBadgePackUpload';

export default function AdminVerificationBadgesPanel({ lang, adminId }: { lang: 'ar' | 'en'; adminId?: string }) {
  const isAr = lang === 'ar';
  const [badges, setBadges] = React.useState<VerificationBadgeData[]>([]);
  const [name, setName] = React.useState('');
  const [nameAr, setNameAr] = React.useState('');
  const [description, setDescription] = React.useState('');
  const [descriptionAr, setDescriptionAr] = React.useState('');
  const [imageFile, setImageFile] = React.useState<File | null>(null);
  const [imageUrl, setImageUrl] = React.useState('');
  const [busy, setBusy] = React.useState(false);
  const [supportUid, setSupportUid] = React.useState('');
  const [supportBadgeId, setSupportBadgeId] = React.useState('');
  const [supportCurrent, setSupportCurrent] = React.useState<VerificationBadgeData | null>(null);
  const [supportChecked, setSupportChecked] = React.useState(false);
  const [supportBusy, setSupportBusy] = React.useState(false);

  const load = React.useCallback(() => { void getVerificationBadges(true).then(setBadges).catch(() => setBadges([])); }, []);
  React.useEffect(load, [load]);

  const addBadge = async (event: React.FormEvent) => {
    event.preventDefault();
    if (!name.trim()) { showToast('error', isAr ? 'اكتب اسم العلامة بالإنجليزية.' : 'Add the badge name in English.'); return; }
    if (!nameAr.trim()) { showToast('error', isAr ? 'اكتب اسم العلامة بالعربية.' : 'Add the badge name in Arabic.'); return; }
    if (!imageFile && !imageUrl.trim()) { showToast('error', isAr ? 'أضف صورة العلامة أو رابطها.' : 'Add the badge image or its URL.'); return; }
    setBusy(true);
    try {
      const uploadedUrl = imageFile && adminId ? await uploadVerificationBadgeImage(adminId, imageFile) : null;
      const badge = await createVerificationBadge({ name, nameAr, imageUrl: uploadedUrl || imageUrl.trim(), description, descriptionAr });
      setBadges((current) => [...current, badge]);
      setName(''); setNameAr(''); setDescription(''); setDescriptionAr(''); setImageFile(null); setImageUrl('');
      showToast('success', isAr ? 'تمت إضافة علامة التوثيق.' : 'Verification badge added.');
    } catch (error: any) {
      const message = error?.message === 'invalid-type'
        ? (isAr ? 'نوع الصورة غير مدعوم. استخدم PNG أو JPG أو WebP أو GIF.' : 'Unsupported image type. Use PNG, JPG, WebP or GIF.')
        : error?.message === 'too-large'
          ? (isAr ? 'الصورة أكبر من 10 ميجابايت.' : 'The image is larger than 10 MB.')
          : (error?.message || (isAr ? 'تعذر إضافة العلامة.' : 'Could not add badge.'));
      showToast('error', message);
    } finally { setBusy(false); }
  };

  const removeBadge = async (id: string) => {
    if (!window.confirm(isAr ? 'حذف علامة التوثيق؟' : 'Delete this verification badge?')) return;
    try { await deleteVerificationBadge(id); setBadges((current) => current.filter((badge) => badge.id !== id)); } catch (error: any) { showToast('error', error?.message || 'Delete failed'); }
  };

  const badgeLabel = (badge: VerificationBadgeData | null) =>
    badge ? (isAr ? badge.nameAr : badge.name) : (isAr ? 'بدون علامة' : 'no badge');

  const lookupSupportAccount = async () => {
    const uid = supportUid.trim();
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(uid)) {
      showToast('error', isAr ? 'اكتب معرّف الحساب (UUID) بشكل صحيح.' : 'Enter a valid account id (UUID).');
      return;
    }
    setSupportBusy(true);
    try {
      const current = await getPublicVerificationBadge(uid);
      setSupportCurrent(current);
      setSupportBadgeId(current?.id || '');
      setSupportChecked(true);
    } catch {
      showToast('error', isAr ? 'تعذر قراءة هذا الحساب.' : 'Could not read that account.');
    } finally { setSupportBusy(false); }
  };

  const applySupportBadge = async () => {
    if (!supportChecked) {
      showToast('error', isAr ? 'اعرض الحساب الأول عشان تشوف علامته الحالية.' : 'Look the account up first so you can see its current badge.');
      return;
    }
    const next = badges.find((badge) => badge.id === supportBadgeId) || null;
    const confirmText = isAr
      ? `تغيير علامة هذا الحساب من "${badgeLabel(supportCurrent)}" إلى "${badgeLabel(next)}"؟`
      : `Change this account's badge from "${badgeLabel(supportCurrent)}" to "${badgeLabel(next)}"?`;
    if (!window.confirm(confirmText)) return;
    setSupportBusy(true);
    try {
      const result = await adminSetUserVerificationBadge(supportUid.trim(), supportBadgeId || null);
      if (!result.ok) {
        showToast('error', isAr ? 'مفيش حساب بالمعرّف ده.' : 'No account with that id.');
        return;
      }
      setSupportCurrent(next);
      showToast('success', isAr ? 'تم تحديث علامة الحساب واتسجل في سجل الإدارة.' : 'Account badge updated and recorded in the admin log.');
    } catch (error: any) {
      showToast('error', error?.message || (isAr ? 'تعذر تحديث العلامة.' : 'Could not update the badge.'));
    } finally { setSupportBusy(false); }
  };

  return (
    <section className="space-y-6 rounded-3xl border border-sky-200/80 bg-gradient-to-br from-sky-50/80 via-white to-violet-50/60 p-5 dark:border-sky-900/50 dark:from-slate-950 dark:via-slate-950/90 dark:to-sky-950/20 sm:p-6">
      <div className="flex items-start gap-3">
        <div className="rounded-2xl bg-sky-500/15 p-3 text-sky-600 dark:text-sky-300"><ShieldCheck className="h-6 w-6" /></div>
        <div><h3 className="text-lg font-black text-slate-900 dark:text-white">{isAr ? 'علامات التوثيق' : 'Verification Badges'}</h3><p className="mt-1 text-xs font-semibold text-slate-600 dark:text-slate-400">{isAr ? 'أضف علامات PNG/GIF متحركة ليختار منها المستخدمون ما يظهر بجوار أسمائهم. الحد الأقصى لحجم الصورة 10 ميجابايت.' : 'Add PNG/animated GIF marks that users can choose to display beside their names. Max image size 10 MB.'}</p></div>
      </div>
      <form onSubmit={addBadge} className="grid gap-3 rounded-2xl border border-slate-200/90 bg-white/80 p-4 dark:border-slate-800 dark:bg-slate-900/60 sm:grid-cols-2">
        <input value={name} onChange={(e) => setName(e.target.value)} placeholder={isAr ? 'اسم العلامة بالإنجليزية' : 'Badge name'} className="rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white" />
        <input value={nameAr} onChange={(e) => setNameAr(e.target.value)} placeholder={isAr ? 'اسم العلامة بالعربية' : 'Arabic badge name'} className="rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white" />
        <input value={description} onChange={(e) => setDescription(e.target.value)} placeholder={isAr ? 'الوصف بالإنجليزية (اختياري)' : 'English description (optional)'} className="rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white" />
        <input value={descriptionAr} onChange={(e) => setDescriptionAr(e.target.value)} placeholder={isAr ? 'الوصف بالعربية (اختياري)' : 'Arabic description (optional)'} className="rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white" />
        <label className="flex cursor-pointer items-center gap-2 rounded-xl border border-dashed border-sky-300 bg-sky-50/70 px-3 py-2.5 text-xs font-black text-sky-700 dark:border-sky-800 dark:bg-sky-950/30 dark:text-sky-300"><ImagePlus className="h-4 w-4" /><span>{imageFile?.name || (isAr ? 'رفع صورة العلامة' : 'Upload badge image')}</span><input type="file" accept="image/png,image/jpeg,image/webp,image/gif" className="hidden" onChange={(e) => setImageFile(e.target.files?.[0] || null)} /></label>
        <input value={imageUrl} onChange={(e) => setImageUrl(e.target.value)} placeholder={isAr ? 'أو ضع رابط الصورة' : 'Or paste image URL'} className="rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white" />
        <button disabled={busy} className="inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-sky-600 px-4 text-xs font-black text-white transition hover:bg-sky-500 disabled:cursor-wait disabled:opacity-60 sm:col-span-2">{busy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}{isAr ? 'إضافة علامة التوثيق' : 'Add verification badge'}</button>
      </form>
      <AdminBadgePackUpload lang={lang} adminId={adminId} existingNames={badges.flatMap((badge) => [badge.name, badge.nameAr])} onAdded={(badge) => setBadges((current) => [...current, badge])} />
      <div className="space-y-3 rounded-2xl border border-violet-200/80 bg-white/80 p-4 dark:border-violet-900/50 dark:bg-slate-900/60">
        <div>
          <p className="text-xs font-black text-slate-900 dark:text-white">{isAr ? 'منح علامة لحساب (دعم فني)' : 'Grant a badge to an account (support)'}</p>
          <p className="mt-1 text-xs font-semibold text-slate-500 dark:text-slate-400">{isAr ? 'ده مسار الدعم: بيدي علامة لحساب مش مشترك. كل تغيير بيتسجل في سجل الإدارة باسمك ووقته.' : 'Support path: give a badge to an account that is not a subscriber. Every change is recorded in the admin log with your name and the time.'}</p>
        </div>
        <div className="flex flex-col gap-2 sm:flex-row">
          <input
            value={supportUid}
            onChange={(e) => { setSupportUid(e.target.value); setSupportChecked(false); setSupportCurrent(null); setSupportBadgeId(''); }}
            placeholder={isAr ? 'معرّف الحساب (UUID)' : 'Account id (UUID)'}
            className="min-w-0 flex-1 rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white"
          />
          <button type="button" onClick={() => void lookupSupportAccount()} disabled={supportBusy} className="inline-flex min-h-11 items-center justify-center gap-2 rounded-xl border border-violet-300 px-4 text-xs font-black text-violet-700 transition hover:bg-violet-50 disabled:cursor-wait disabled:opacity-60 dark:border-violet-800 dark:text-violet-300 dark:hover:bg-violet-950/40">
            {supportBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <ShieldCheck className="h-4 w-4" />}{isAr ? 'اعرض الحساب' : 'Look up account'}
          </button>
        </div>
        {supportChecked && (
          <div className="space-y-2">
            <div className="flex items-center gap-2 rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 dark:border-slate-700 dark:bg-slate-950/60">
              <span className="text-xs font-bold text-slate-500">{isAr ? 'العلامة الحالية:' : 'Current badge:'}</span>
              {supportCurrent ? (
                <>
                  <VerificationBadge badge={supportCurrent} size="sm" lang={lang} />
                  <span className="truncate text-xs font-black text-slate-900 dark:text-white">{isAr ? supportCurrent.nameAr : supportCurrent.name}</span>
                </>
              ) : (
                <span className="text-xs font-black text-slate-900 dark:text-white">{isAr ? 'بدون علامة' : 'No badge'}</span>
              )}
            </div>
            <div className="flex flex-col gap-2 sm:flex-row">
              <select
                value={supportBadgeId}
                onChange={(e) => setSupportBadgeId(e.target.value)}
                className="min-w-0 flex-1 rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-xs font-bold dark:border-slate-700 dark:bg-slate-950 dark:text-white"
              >
                <option value="">{isAr ? 'بدون علامة (إزالة)' : 'No badge (clear)'}</option>
                {badges.map((badge) => <option key={badge.id} value={badge.id}>{isAr ? badge.nameAr : badge.name}</option>)}
              </select>
              <button type="button" onClick={() => void applySupportBadge()} disabled={supportBusy} className="inline-flex min-h-11 items-center justify-center gap-2 rounded-xl bg-violet-600 px-4 text-xs font-black text-white transition hover:bg-violet-500 disabled:cursor-wait disabled:opacity-60">
                {supportBusy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Check className="h-4 w-4" />}{isAr ? 'تطبيق العلامة' : 'Apply badge'}
              </button>
            </div>
          </div>
        )}
      </div>
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {badges.map((badge) => <article key={badge.id} className="flex items-center gap-3 rounded-2xl border border-slate-200/90 bg-white p-3 dark:border-slate-800 dark:bg-slate-900"><VerificationBadge badge={badge} size="md" lang={lang} /><div className="min-w-0 flex-1"><p className="truncate text-xs font-black text-slate-900 dark:text-white">{isAr ? badge.nameAr : badge.name}</p><p className="truncate text-xs text-slate-500">{badge.descriptionAr || badge.description}</p></div><button type="button" onClick={() => void removeBadge(badge.id)} className="rounded-lg p-2 text-rose-500 hover:bg-rose-50 dark:hover:bg-rose-950/30" aria-label={isAr ? 'حذف العلامة' : 'Delete badge'}><Trash2 className="h-4 w-4" /></button></article>)}
      </div>
    </section>
  );
}
