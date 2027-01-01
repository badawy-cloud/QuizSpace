import React from 'react';
import { Download, FileText, Check, Loader2, AlertCircle, ArrowUpLeft } from 'lucide-react';
import type { CosmoPalette } from './CosmoPalette';
import { downloadCosmoFile, downloadFromLink, downloadUrlAsFile, fileExtension, isLinkLive, makeImagePreview, safeFileName, uploadCosmoFile, uploadCosmoPreview, type CosmoFileLink } from '../../lib/cosmoFile';
import type { CosmoChartSpec } from '../../lib/cosmoChart';
import { RUNNING_LABELS_AR } from './cosmoToolLabels';

export interface CosmoToolChip { name: string; status: 'running' | 'done' | 'error'; label?: string }
export type CosmoUiAction =
  | { type: 'navigate'; page: string }
  | { type: 'quiz'; id: string }
  | { type: 'whiteboard'; topic: string }
  | { type: 'generate_quiz'; topic: string; amount: number; difficulty: string; mode: 'generate' | 'extract' }
  | { type: 'file'; format: 'txt' | 'md' | 'pdf' | 'csv' | 'docx' | 'xlsx'; title: string; content?: string; link?: CosmoFileLink; building?: boolean; chart?: CosmoChartSpec; textPdf?: boolean; contentOmitted?: boolean }
  | { type: 'image'; jobId: string; keyIndex: number; prompt: string; caption: string; link?: CosmoFileLink; url?: string; noStore?: boolean }
  | { type: 'question_pages'; title: string; questions: Array<{ text: string; options?: string[]; answer?: string }>; includeAnswers: boolean };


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
      {actions?.filter(action => action.type !== 'generate_quiz' && action.type !== 'file' && action.type !== 'image' && action.type !== 'question_pages').map((action, i) => (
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
      {actions?.filter((a): a is Extract<CosmoUiAction, { type: 'image' }> => a.type === 'image').map((image, i) => (
        <CosmoImageCard key={`img-${i}`} image={image} theme={theme} isAr={isAr} />
      ))}
      {actions?.filter((a): a is Extract<CosmoUiAction, { type: 'question_pages' }> => a.type === 'question_pages').map((spec, i) => (
        <CosmoQuestionPagesCard key={`qp-${i}`} spec={spec} theme={theme} isAr={isAr} />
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


/** Generated image card: polls the job, shows a compressed preview, downloads the original. */
function CosmoImageCard({ image, theme, isAr }: { image: Extract<CosmoUiAction, { type: 'image' }>; theme: CosmoPalette; isAr: boolean }) {
  const cacheKey = `cosmo-image-preview:${image.jobId}`;
  const cached = React.useMemo(() => {
    try {
      const raw = window.localStorage.getItem(cacheKey);
      const parsed = raw ? JSON.parse(raw) as { preview?: CosmoFileLink; original?: CosmoFileLink } : null;
      return parsed && isLinkLive(parsed.preview) && isLinkLive(parsed.original) ? parsed : null;
    } catch { return null; }
  }, [cacheKey]);
  const [state, setState] = React.useState<'processing' | 'succeeded' | 'failed' | 'blocked'>(image.link || image.url || cached ? 'succeeded' : 'processing');
  // The chat shows the compressed preview; the untouched original is only fetched by the download button.
  const [previewSrc, setPreviewSrc] = React.useState<string | undefined>(cached?.preview?.url);
  const [originalUrl, setOriginalUrl] = React.useState<string | undefined>(cached?.original?.url || image.link?.url || image.url);
  const [error, setError] = React.useState('');
  const [downloading, setDownloading] = React.useState(false);
  const [downloadFailed, setDownloadFailed] = React.useState(false);
  const previewStarted = React.useRef(false);

  // First sight of the finished image: fetch the original once, derive the small preview, store it
  // beside the original for the same 3-day window, and show the preview from then on.
  React.useEffect(() => {
    if (state !== 'succeeded' || !originalUrl || previewSrc || previewStarted.current) return;
    previewStarted.current = true;
    let alive = true;
    let objectUrl = '';
    (async () => {
      try {
        const res = await fetch(originalUrl);
        if (!res.ok) throw new Error('original fetch failed');
        const original = await res.blob();
        const preview = await makeImagePreview(original);
        if (!alive) return;
        if (!preview) { setPreviewSrc(originalUrl); return; }
        objectUrl = URL.createObjectURL(preview);
        setPreviewSrc(objectUrl);
        // Incognito: the preview stays in memory for this turn; nothing is
        // uploaded or cached.
        if (image.noStore) return;
        const stored = await uploadCosmoPreview(preview);
        if (stored) {
          try {
            window.localStorage.setItem(cacheKey, JSON.stringify({
              preview: stored,
              original: { url: originalUrl, path: image.link?.path || '', expiresAt: stored.expiresAt },
            }));
          } catch { /* preview still shows this session */ }
        }
      } catch {
        if (alive) setPreviewSrc(originalUrl);
      }
    })();
    return () => { alive = false; if (objectUrl) URL.revokeObjectURL(objectUrl); };
  }, [state, originalUrl, previewSrc, cacheKey, image.link?.path]);

  React.useEffect(() => {
    if (state !== 'processing') return undefined;
    let alive = true;
    let tries = 0;
    const poll = async () => {
      tries += 1;
      try {
        const [{ fetchWithAuth }, { getApiUrl }] = await Promise.all([import('../../lib/authFetch'), import('../../lib/origin')]);
        const res = await fetchWithAuth(getApiUrl('/api/ai/image/job'), {
          method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ jobId: image.jobId, keyIndex: image.keyIndex, ...(image.noStore ? { noStore: true } : {}) }),
        });
        const data = await res.json().catch(() => ({})) as { status?: string; url?: string; link?: CosmoFileLink; error?: string };
        if (!alive) return;
        if (data.status === 'succeeded' && (data.link?.url || data.url)) {
          setOriginalUrl(data.link?.url || data.url); setState('succeeded'); return;
        }
        if (data.status === 'failed' || data.status === 'blocked') {
          setError(data.error || ''); setState(data.status); return;
        }
      } catch { /* keep polling */ }
      if (alive && tries < 40) timer = window.setTimeout(poll, 5000);
      else if (alive) setState('failed');
    };
    let timer = window.setTimeout(poll, 3000);
    return () => { alive = false; window.clearTimeout(timer); };
  }, [state, image.jobId, image.keyIndex]);

  const onDownload = async () => {
    if (!originalUrl || downloading) return;
    setDownloading(true);
    setDownloadFailed(false);
    const ok = await downloadUrlAsFile(originalUrl, safeFileName(image.caption || 'cosmo-image', fileExtension(originalUrl, 'png')));
    if (!ok) setDownloadFailed(true);
    setDownloading(false);
  };

  return (
    <figure className="w-full max-w-md overflow-hidden rounded-2xl border" style={{ borderColor: '#2AC3BB40', background: '#2AC3BB12', color: theme.FG }} data-testid="cosmo-image-card">
      {state === 'processing' && (
        <div className="flex min-h-48 flex-col items-center justify-center gap-2 p-6 text-sm font-semibold" aria-busy="true">
          <Loader2 className="h-6 w-6 animate-spin" aria-hidden="true" />
          {isAr ? 'بجهّز الصورة دلوقتي... ممكن تاخد دقيقة' : 'Generating your image...'}
        </div>
      )}
      {state === 'succeeded' && previewSrc && <img src={previewSrc} alt={image.caption} className="block w-full" loading="lazy" />}
      {state === 'succeeded' && !previewSrc && (
        <div className="flex min-h-48 items-center justify-center p-6" aria-busy="true">
          <Loader2 className="h-6 w-6 animate-spin" aria-hidden="true" />
        </div>
      )}
      {(state === 'failed' || state === 'blocked') && (
        <div className="flex min-h-32 items-center justify-center gap-2 p-6 text-sm font-semibold">
          <AlertCircle className="h-5 w-5" aria-hidden="true" />
          {state === 'blocked'
            ? (isAr ? 'الصورة اترفضت لأسباب أمان، جرّب وصفًا مختلفًا' : 'Image blocked by safety filters')
            : (isAr ? 'ما قدرتش أولّد الصورة، جرّب تاني' : 'Image generation failed, try again')}
          {error ? <span className="sr-only">{error}</span> : null}
        </div>
      )}
      <figcaption className="flex items-center gap-2 p-3">
        <span className="min-w-0 flex-1 truncate text-sm font-bold" dir="auto">{image.caption}</span>
        {downloadFailed && <span className="text-xs font-semibold text-red-500">{isAr ? 'تعذر التنزيل، جرّب تاني' : 'Download failed'}</span>}
        {state === 'succeeded' && originalUrl && (
          <button type="button" onClick={() => void onDownload()} disabled={downloading} className="inline-flex min-h-11 items-center gap-1.5 rounded-full px-4 py-2 text-xs font-bold text-white disabled:opacity-60" style={{ background: '#f97316' }}>
            {downloading ? <Loader2 className="h-3.5 w-3.5 animate-spin" aria-hidden="true" /> : <Download className="h-3.5 w-3.5" aria-hidden="true" />}{isAr ? 'تنزيل' : 'Download'}
          </button>
        )}
      </figcaption>
    </figure>
  );
}


/** Designed question pages: page images in chat + one PDF with all pages (3-day stored link). */
function CosmoQuestionPagesCard({ spec, theme, isAr }: { spec: Extract<CosmoUiAction, { type: 'question_pages' }>; theme: CosmoPalette; isAr: boolean }) {
  const [images, setImages] = React.useState<string[]>([]);
  const [busy, setBusy] = React.useState(false);
  React.useEffect(() => {
    let alive = true;
    import('../../lib/cosmoQuestionPages').then(m => { if (alive) setImages(m.renderQuestionPageImages(spec)); }).catch(() => undefined);
    return () => { alive = false; };
  }, [spec]);
  const onPdf = async () => {
    setBusy(true);
    try {
      const m = await import('../../lib/cosmoQuestionPages');
      const blob = await m.buildQuestionPagesPdf(spec);
      // Store for the 3-day chat window, then download the same bytes.
      try {
        const [{ fetchWithAuth }, { getApiUrl }] = await Promise.all([import('../../lib/authFetch'), import('../../lib/origin')]);
        await fetchWithAuth(getApiUrl('/api/ai/cosmo-file?format=pdf'), { method: 'POST', headers: { 'Content-Type': 'application/octet-stream' }, body: blob });
      } catch { /* download still works */ }
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a'); a.href = url; a.download = `${spec.title || 'questions'}.pdf`; a.click();
      window.setTimeout(() => URL.revokeObjectURL(url), 4000);
    } finally { setBusy(false); }
  };
  return (
    <figure className="w-full max-w-md overflow-hidden rounded-2xl border" style={{ borderColor: '#2AC3BB40', background: '#2AC3BB12', color: theme.FG }} data-testid="cosmo-question-pages-card">
      <div className="flex gap-2 overflow-x-auto p-3">
        {images.length ? images.map((src, i) => (
          <img key={i} src={src} alt={`${spec.title} — ${isAr ? 'صفحة' : 'page'} ${i + 1}`} className="w-40 shrink-0 rounded-xl border" loading="lazy" />
        )) : <span className="flex min-h-32 items-center gap-2 text-sm font-semibold"><Loader2 className="h-5 w-5 animate-spin" aria-hidden="true" />{isAr ? 'بصمّم الصفحات...' : 'Designing pages...'}</span>}
      </div>
      <figcaption className="flex items-center gap-2 p-3 pt-0">
        <span className="min-w-0 flex-1 truncate text-sm font-bold" dir="auto">
          {spec.title} · {spec.questions.length} {isAr ? 'سؤال' : 'questions'}{spec.includeAnswers ? (isAr ? ' · الإجابات في آخر صفحة' : ' · answers on last page') : (isAr ? ' · أسئلة بس' : ' · questions only')}
        </span>
        <button type="button" onClick={onPdf} disabled={busy || !images.length} className="inline-flex min-h-11 items-center gap-1.5 rounded-full px-4 py-2 text-xs font-bold text-white disabled:opacity-60" style={{ background: '#f97316' }}>
          <Download className="h-3.5 w-3.5" aria-hidden="true" />PDF
        </button>
      </figcaption>
    </figure>
  );
}
