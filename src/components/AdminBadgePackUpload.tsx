import React from 'react';
import { FileArchive, Loader2 } from 'lucide-react';
import { createVerificationBadge, uploadVerificationBadgeImage } from '../lib/db';
import { isDuplicateBadgeName, readBadgePacks, BADGE_PACK_MAX_IMAGES, type BadgePackItem, type BadgePackSkip } from '../lib/badgePack';
import type { VerificationBadgeData } from './VerificationBadge';
import { showToast } from './Toast';

type Props = {
  lang: 'ar' | 'en';
  adminId?: string;
  existingNames: string[];
  onAdded: (badge: VerificationBadgeData) => void;
};

type Row = BadgePackItem & { selected: boolean; previewUrl: string; state: 'ready' | 'done' | 'duplicate' | 'failed'; error?: string };

export default function AdminBadgePackUpload({ lang, adminId, existingNames, onAdded }: Props) {
  const isAr = lang === 'ar';
  const [rows, setRows] = React.useState<Row[]>([]);
  const [skipped, setSkipped] = React.useState<BadgePackSkip[]>([]);
  const [reading, setReading] = React.useState(false);
  const [progress, setProgress] = React.useState<{ done: number; total: number } | null>(null);
  const inputRef = React.useRef<HTMLInputElement>(null);

  const clearPreviews = (list: Row[]) => list.forEach(row => URL.revokeObjectURL(row.previewUrl));
  React.useEffect(() => () => clearPreviews(rows), []);

  const reasonText = (reason: BadgePackSkip['reason']) => ({
    unsupported: isAr ? 'نوع غير مدعوم' : 'unsupported type',
    'too-large': isAr ? 'أكبر من 10 ميجابايت' : 'larger than 10 MB',
    'over-limit': isAr ? `تجاوز ${BADGE_PACK_MAX_IMAGES} صورة` : `over the ${BADGE_PACK_MAX_IMAGES} image limit`,
    'bad-zip': isAr ? 'ملف zip غير صالح' : 'not a valid zip',
  }[reason]);

  const onPick = async (event: React.ChangeEvent<HTMLInputElement>) => {
    const files = Array.from(event.target.files || []);
    if (inputRef.current) inputRef.current.value = '';
    if (!files.length) return;
    setReading(true);
    try {
      const { items, skipped: skippedFiles } = await readBadgePacks(files);
      clearPreviews(rows);
      setRows(items.map(item => ({ ...item, selected: true, previewUrl: URL.createObjectURL(item.file), state: 'ready' as const })));
      setSkipped(skippedFiles);
      if (!items.length) showToast('error', isAr ? 'لا توجد صور صالحة داخل الملفات.' : 'No valid images found in the zip files.');
    } finally { setReading(false); }
  };

  const addAll = async () => {
    if (!adminId) return;
    const targets = rows.filter(row => row.selected && (row.state === 'ready' || row.state === 'failed'));
    if (!targets.length) return;
    const known = [...existingNames];
    setProgress({ done: 0, total: targets.length });
    let added = 0;
    for (let index = 0; index < targets.length; index += 1) {
      const row = targets[index];
      const name = row.name.trim();
      let patch: Partial<Row>;
      if (!name || isDuplicateBadgeName(name, known)) {
        patch = { state: 'duplicate' };
      } else {
        try {
          const url = await uploadVerificationBadgeImage(adminId, row.file);
          if (!url) throw new Error('upload');
          const badge = await createVerificationBadge({ name, nameAr: name, imageUrl: url });
          known.push(name);
          onAdded(badge);
          added += 1;
          patch = { state: 'done' };
        } catch (error: any) {
          patch = { state: 'failed', error: error?.message || 'failed' };
        }
      }
      setRows(current => current.map(item => (item.id === row.id ? { ...item, ...patch } : item)));
      setProgress({ done: index + 1, total: targets.length });
    }
    setProgress(null);
    showToast(added ? 'success' : 'error', isAr ? `تمت إضافة ${added} علامة.` : `${added} badges added.`);
  };

  const pending = rows.filter(row => row.selected && (row.state === 'ready' || row.state === 'failed')).length;
  const stateLabel = (row: Row) => row.state === 'done' ? (isAr ? 'تمت الإضافة' : 'Added')
    : row.state === 'duplicate' ? (isAr ? 'الاسم مكرر أو فارغ' : 'Duplicate or empty name')
    : row.state === 'failed' ? (isAr ? 'فشل الرفع' : 'Upload failed') : '';

  return (
    <div className="space-y-3 rounded-2xl border border-slate-200/90 bg-white/80 p-4 dark:border-slate-800 dark:bg-slate-900/60">
      <label className="flex cursor-pointer items-center gap-2 rounded-xl border border-dashed border-violet-300 bg-violet-50/70 px-3 py-2.5 text-xs font-black text-violet-700 dark:border-violet-800 dark:bg-violet-950/30 dark:text-violet-300">
        {reading ? <Loader2 className="h-4 w-4 animate-spin" /> : <FileArchive className="h-4 w-4" />}
        <span>{isAr ? 'رفع حزمة علامات (ملف zip أو أكثر)' : 'Upload badge pack (one or more zip files)'}</span>
        <input ref={inputRef} type="file" accept=".zip,application/zip,application/x-zip-compressed" multiple className="hidden" onChange={(e) => void onPick(e)} />
      </label>
      <p className="text-[11px] font-semibold text-slate-500">{isAr ? `يُقرأ كل zip على جهازك. صور PNG/JPG/WebP/GIF فقط، حتى 10 ميجابايت للصورة و${BADGE_PACK_MAX_IMAGES} صورة. الاسم يؤخذ من اسم الملف ويمكن تعديله، وهو نفسه بالعربية والإنجليزية.` : `Each zip is read in your browser. PNG/JPG/WebP/GIF only, up to 10 MB per image and ${BADGE_PACK_MAX_IMAGES} images. The name comes from the filename and can be edited; it is used for both languages.`}</p>
      {rows.length > 0 && (
        <>
          <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">
            {rows.map(row => (
              <div key={row.id} className="flex items-center gap-2 rounded-xl border border-slate-200 bg-white p-2 dark:border-slate-700 dark:bg-slate-900">
                <input type="checkbox" checked={row.selected} disabled={row.state === 'done' || !!progress} onChange={(e) => setRows(current => current.map(item => (item.id === row.id ? { ...item, selected: e.target.checked } : item)))} aria-label={row.fileName} />
                <img src={row.previewUrl} alt="" loading="lazy" decoding="async" className="h-10 w-10 shrink-0 rounded-lg object-contain" />
                <div className="min-w-0 flex-1">
                  <input value={row.name} disabled={row.state === 'done' || !!progress} onChange={(e) => setRows(current => current.map(item => (item.id === row.id ? { ...item, name: e.target.value, state: item.state === 'duplicate' ? 'ready' : item.state } : item)))} className="w-full rounded-lg border border-slate-200 bg-white px-2 py-1 text-xs font-bold dark:border-slate-700 dark:bg-slate-950" />
                  <p className="truncate text-[10px] text-slate-500">{row.pack}{stateLabel(row) ? ` · ${stateLabel(row)}` : ''}</p>
                </div>
              </div>
            ))}
          </div>
          <button type="button" onClick={() => void addAll()} disabled={!!progress || !pending} className="inline-flex min-h-11 w-full items-center justify-center gap-2 rounded-xl bg-violet-600 px-4 text-xs font-black text-white transition hover:bg-violet-500 disabled:cursor-not-allowed disabled:opacity-60">
            {progress ? <><Loader2 className="h-4 w-4 animate-spin" />{isAr ? `جاري الرفع ${progress.done}/${progress.total}` : `Uploading ${progress.done}/${progress.total}`}</> : (isAr ? `إضافة ${pending} علامة` : `Add ${pending} badges`)}
          </button>
        </>
      )}
      {skipped.length > 0 && (
        <details className="text-[11px] font-semibold text-amber-700 dark:text-amber-300">
          <summary>{isAr ? `تم تخطي ${skipped.length} ملف` : `${skipped.length} files skipped`}</summary>
          <ul className="mt-1 space-y-0.5">{skipped.slice(0, 50).map((item, i) => <li key={i} className="truncate">{item.name}: {reasonText(item.reason)}</li>)}</ul>
        </details>
      )}
    </div>
  );
}
