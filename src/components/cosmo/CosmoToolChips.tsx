import React from 'react';
import { Download, FileText, Check, Loader2, AlertCircle, ArrowUpLeft } from 'lucide-react';
import type { CosmoPalette } from './CosmoPalette';
import { downloadCosmoFile, downloadFromLink, isLinkLive, safeFileName, uploadCosmoFile, type CosmoFileLink } from '../../lib/cosmoFile';
import type { CosmoChartSpec } from '../../lib/cosmoChart';
import { RUNNING_LABELS_AR } from './cosmoToolLabels';

export interface CosmoToolChip { name: string; status: 'running' | 'done' | 'error'; label?: string }
export type CosmoUiAction =
  | { type: 'navigate'; page: string }
  | { type: 'quiz'; id: string }
  | { type: 'whiteboard'; topic: string }
  | { type: 'generate_quiz'; topic: string; amount: number; difficulty: string; mode: 'generate' | 'extract' }
  | { type: 'file'; format: 'txt' | 'md' | 'pdf' | 'csv' | 'docx' | 'xlsx'; title: string; content?: string; link?: CosmoFileLink; building?: boolean; chart?: CosmoChartSpec; textPdf?: boolean; contentOmitted?: boolean };


export function actionLabel(action: CosmoUiAction, isAr: boolean): string {
  if (action.type === 'quiz') return isAr ? 'افتح الاختبار' : 'Open quiz';
  if (action.type === 'whiteboard') return isAr ? 'افتح السبورة' : 'Open whiteboard';
  return isAr ? 'افتح الصفحة' : 'Open page';
}

export function CosmoToolChips({
  chips,
  actions,
  onAction,
  theme,
  isAr,
}: {
  chips?: CosmoToolChip[];
  actions?: CosmoUiAction[];
  onAction?: (action: CosmoUiAction) => void;
  theme: CosmoPalette;
  isAr: boolean;
}) {
  if (!chips?.length && !actions?.length) return null;
  return (
    <div className="mb-5 flex flex-wrap items-center gap-2" dir={isAr ? 'rtl' : 'ltr'} aria-live="polite">
      {chips?.map((chip, i) => {
        const tone = chip.status === 'error' ? '#EF4444' : chip.status === 'done' ? '#10B981' : '#2AC3BB';
        return (
          <span
            key={`${chip.name}-${i}`}
            className="inline-flex min-h-8 items-center gap-1.5 rounded-full border px-3 py-1 text-xs font-semibold"
            style={{ borderColor: `${tone}40`, background: `${tone}14`, color: theme.FG }}
          >
            {chip.status === 'running' ? <Loader2 className="h-3.5 w-3.5 animate-spin" style={{ color: tone }} /> : chip.status === 'done' ? <Check className="h-3.5 w-3.5" style={{ color: tone }} /> : <AlertCircle className="h-3.5 w-3.5" style={{ color: tone }} />}
            {chip.status === 'running' ? (RUNNING_LABELS_AR[chip.name] ?? '...') : chip.label}
          </span>
        );
      })}
      {actions?.filter(action => action.type !== 'generate_quiz' && action.type !== 'file').map((action, i) => (
        <button
          key={`a-${i}`}
          type="button"
          onClick={() => onAction?.(action)}
          className="inline-flex min-h-11 cursor-pointer items-center gap-1.5 rounded-full px-4 py-2 text-xs font-bold text-white shadow-sm transition-transform active:scale-95"
          style={{ background: 'linear-gradient(135deg,#007472,#2AC3BB)' }}
        >
          {actionLabel(action, isAr)}
          <ArrowUpLeft className="h-3.5 w-3.5" aria-hidden="true" />
        </button>
      ))}
      {actions?.filter((a): a is Extract<CosmoUiAction, { type: 'file' }> => a.type === 'file').map((file, i) => (
        <CosmoFileCard key={`f-${i}`} file={file} theme={theme} isAr={isAr} />
      ))}
    </div>
  );
}

function CosmoFileCard({ file, theme, isAr }: { file: Extract<CosmoUiAction, { type: 'file' }>; theme: CosmoPalette; isAr: boolean }) {
  const [busy, setBusy] = React.useState(false);
  const [failed, setFailed] = React.useState(false);
  const [link, setLink] = React.useState<CosmoFileLink | undefined>(file.link);
  const [, tick] = React.useState(0);
  React.useEffect(() => { setLink(file.link); }, [file.link]);
  // Re-check when the hour runs out so a dead download button never stays on screen.
  React.useEffect(() => {
    if (!link) return;
    const ms = Date.parse(link.expiresAt) - Date.now();
    if (ms <= 0) return;
    const id = window.setTimeout(() => tick(n => n + 1), Math.min(ms + 1000, 2_000_000_000));
    return () => window.clearTimeout(id);
  }, [link]);
  const name = safeFileName(file.title, file.format);
  // The card exists before the bytes do: the browser draws the PDF and uploads it after the reply lands. While that
  // runs the card says so, and the flag is cleared on success, on the honest-warning path and on the expired path.
  const building = Boolean(file.building) && !link;
  const liveLink = Boolean(link && isLinkLive(link));
  const expired = Boolean(link) && !liveLink;
  // The text was too large to keep, so this card cannot be redrawn and only a live link can produce it.
  const omitted = file.contentOmitted === true;
  const spec = { ...file, link };
  // Word/Excel edits are built on the server and have no saved text, so an expired one cannot be rebuilt here.
  const rebuildable = (typeof file.content === 'string' || Boolean(file.chart)) && file.format !== 'docx' && file.format !== 'xlsx';
  const fileSpec = rebuildable ? ({ ...file, content: file.content as string, format: file.format as 'pdf' | 'txt' | 'md' | 'csv' }) : null;
  // A download button is only drawn when something can actually produce the file: a live link, or text/chart to
  // redraw. A restored card with neither says why instead of offering a button that cannot work.
  const canProduce = liveLink || rebuildable;
  const onDownload = async () => {
    setBusy(true);
    setFailed(false);
    try {
      if (link && isLinkLive(link)) {
        if (!(await downloadFromLink(spec))) setLink({ ...link, expiresAt: new Date(0).toISOString() });
      } else if (expired) {
        // Regenerate: build again from the saved text, store it for another hour, then download.
        let next: CosmoFileLink | undefined;
        try { next = fileSpec ? await uploadCosmoFile(fileSpec) : undefined; } catch (e) { console.warn('Cosmo file re-store failed', e); }
        if (next) { setLink(next); await downloadFromLink({ ...file, link: next }) || await downloadCosmoFile(fileSpec as never); } else if (fileSpec) { await downloadCosmoFile(fileSpec); }
      } else if (fileSpec) {
        await downloadCosmoFile(fileSpec);
      }
    } catch (e) { console.error('Cosmo file download failed', e); setFailed(true); } finally { setBusy(false); }
  };
  const status = failed
    ? (isAr ? 'تعذر إنشاء الملف، حاول مرة أخرى' : 'Could not create the file, try again')
    : building
      ? (isAr ? 'بجهّز الملف دلوقتي...' : 'Building the file now...')
      : omitted && !liveLink
      ? (isAr
        ? 'الملف ده كبير ومحتفظناش بنصه. اطلب من كوزمو يجدده'
        : 'This file was too large to keep. Ask Cosmo to remake it')
      : expired
      ? (isAr
        ? (rebuildable
          ? 'انتهى الرابط بعد ساعة، والملف بيتمسح بعدها بحد أقصى ربع ساعة'
          : 'انتهى الرابط بعد ساعة، والملف بيتمسح بعدها بحد أقصى ربع ساعة. اطلب التعديل من كوزمو مرة تانية.')
        : 'The link expired after one hour; the file is deleted within 15 minutes after that')
      : link
        ? `${file.format.toUpperCase()} · ${isAr ? 'الرابط صالح لمدة ساعة' : 'link valid for one hour'}`
        : file.format.toUpperCase();
  return (
    <div className="flex w-full max-w-md items-center gap-3 rounded-2xl border p-3" style={{ borderColor: expired ? '#f9731640' : '#2AC3BB40', background: expired ? '#f9731612' : '#2AC3BB12', color: theme.FG }} data-testid="cosmo-file-card" data-expired={expired ? 'true' : undefined} data-building={building ? 'true' : undefined} aria-busy={building || undefined}>
      <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl" style={{ background: expired ? '#78716c' : '#0f766e', color: '#fff' }}>{building ? <Loader2 className="h-5 w-5 animate-spin" aria-hidden="true" /> : <FileText className="h-5 w-5" aria-hidden="true" />}</span>
      <span className="min-w-0 flex-1">
        <span className="block truncate text-sm font-bold" dir="auto">{name}</span>
        <span className="block text-xs opacity-70">{status}</span>
      </span>
      {!building && canProduce && <button type="button" onClick={onDownload} disabled={busy} className="inline-flex min-h-11 cursor-pointer items-center gap-1.5 rounded-full px-4 py-2 text-xs font-bold text-white shadow-sm transition-transform active:scale-95 disabled:opacity-60" style={{ background: '#f97316' }}>
        {busy ? <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" /> : <Download className="h-4 w-4" aria-hidden="true" />}
        {expired ? (isAr ? 'إنشاء الملف من جديد' : 'Create it again') : (isAr ? 'تنزيل' : 'Download')}
      </button>}
    </div>
  );
}
