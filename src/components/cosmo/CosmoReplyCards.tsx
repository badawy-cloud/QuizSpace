import React, { useEffect, useState } from 'react';
import { Clock3, Download, ExternalLink, FileText, Loader2 } from 'lucide-react';
import { downloadUrlAsFile, openUrlAsBlob, safeFileName } from '../../lib/cosmoFile';
import type { CosmoPalette } from './CosmoPalette';

/** A PDF Cosmo linked to: a card the member can open/download, never the raw signed URL as text. */
export function isPdfUrl(href: string): boolean {
  try {
    const url = new URL(href, 'https://quiz-space.live');
    return /\.pdf$/i.test(url.pathname);
  } catch {
    return /\.pdf(?:[?#]|$)/i.test(href);
  }
}

function pdfTitle(href: string, label: string): string {
  const clean = label.trim();
  if (clean && !/^https?:\/\//i.test(clean)) return clean.replace(/\.pdf$/i, '');
  try {
    const name = decodeURIComponent(new URL(href, 'https://quiz-space.live').pathname.split('/').filter(Boolean).pop() || '');
    if (name) return name.replace(/\.pdf$/i, '').replace(/[-_]+/g, ' ');
  } catch { /* fall through */ }
  return 'ملخص كوزمو';
}

export function CosmoPdfCard({ href, label, theme }: { href: string; label: string; theme: CosmoPalette }) {
  const accent = theme.IS_DARK ? '#2AC3BB' : '#007472';
  const [busy, setBusy] = useState<'open' | 'download' | null>(null);
  const [failed, setFailed] = useState(false);
  const title = pdfTitle(href, label);
  // Open/download go through blob URLs: the signed link never appears in the address bar or the page.
  const act = async (kind: 'open' | 'download') => {
    if (busy) return;
    setBusy(kind);
    setFailed(false);
    const ok = kind === 'open' ? await openUrlAsBlob(href) : await downloadUrlAsFile(href, safeFileName(title, 'pdf'));
    if (!ok) setFailed(true);
    setBusy(null);
  };
  return (
    <span
      data-testid="cosmo-pdf-card"
      dir="rtl"
      className="my-2 flex items-center gap-3 rounded-2xl border px-3 py-3 sm:max-w-md"
      style={{ background: theme.CARD, borderColor: theme.BORDER_SOFT, color: theme.FG, width: 'calc(100% + 1.75rem)' }}
    >
      <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-white" style={{ background: '#C2410C' }}>
        <FileText size={20} aria-hidden />
      </span>
      <span className="min-w-0 flex-1">
        <span className="block truncate text-sm font-bold" dir="auto">{title}</span>
        <span className="block text-xs" style={{ color: theme.MUTED }}>{failed ? 'تعذر فتح الملف، جرّب تاني' : 'ملف PDF جاهز'}</span>
      </span>
      <span className="flex shrink-0 gap-1.5">
        <button type="button" onClick={() => void act('open')} disabled={busy !== null} aria-label="فتح ملف PDF"
          className="inline-flex min-h-11 items-center gap-1 rounded-full px-3 text-xs font-bold text-white focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] disabled:opacity-60"
          style={{ background: accent }}>
          {busy === 'open' ? <Loader2 size={14} className="animate-spin" aria-hidden /> : <ExternalLink size={14} aria-hidden />} فتح
        </button>
        <button type="button" onClick={() => void act('download')} disabled={busy !== null} aria-label="تنزيل ملف PDF"
          className="inline-flex min-h-11 items-center gap-1 rounded-full border px-3 text-xs font-bold focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#2AC3BB] disabled:opacity-60"
          style={{ borderColor: theme.BORDER_SOFT, color: theme.FG }}>
          {busy === 'download' ? <Loader2 size={14} className="animate-spin" aria-hidden /> : <Download size={14} aria-hidden />} تنزيل
        </button>
      </span>
    </span>
  );
}

const AR_DIGITS = '٠١٢٣٤٥٦٧٨٩';
const toLatinDigits = (s: string) => s.replace(/[٠-٩]/g, d => String(AR_DIGITS.indexOf(d)));

export interface DailyLimitInfo { limit?: number; renewalHours?: number }

export function parseDailyLimit(text: string): DailyLimitInfo | null {
  const t = toLatinDigits(text);
  if (!/(?:ال)?حد اليومي|daily limit/i.test(t)) return null;
  const limit = t.match(/\((\d+)\s*(?:طلب|request)/i)?.[1] ?? t.match(/(\d+)\s*(?:طلب في اليوم|requests? (?:a|per) day)/i)?.[1];
  const renewal = t.match(/(?:بعد|خلال|in)\s*(\d+(?:\.\d+)?)\s*(?:ساعة|ساعات|hours?|hrs?)/i)?.[1];
  return { limit: limit ? Number(limit) : undefined, renewalHours: renewal ? Number(renewal) : undefined };
}

export function hoursUntilMidnight(now = new Date()): number {
  const next = new Date(now); next.setHours(24, 0, 0, 0);
  return Math.max(1, Math.ceil((next.getTime() - now.getTime()) / 3_600_000));
}

export function CosmoDailyLimitState({ info, theme, now }: { info: DailyLimitInfo; theme: CosmoPalette; now?: Date }) {
  const [, tick] = useState(0);
  useEffect(() => { const id = window.setInterval(() => tick(n => n + 1), 60_000); return () => window.clearInterval(id); }, []);
  const hours = info.renewalHours ?? hoursUntilMidnight(now);
  const hourWord = hours === 1 ? 'ساعة واحدة' : hours === 2 ? 'ساعتين' : `${hours} ساعات`;
  return (
    <span data-testid="cosmo-daily-limit" dir="rtl" role="status"
      className="my-2 flex items-center gap-3 rounded-2xl border px-3 py-3 sm:max-w-md"
      style={{ background: theme.CARD, borderColor: '#F9731640', color: theme.FG, width: 'calc(100% + 1.75rem)' }}>
      <span className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl text-white" style={{ background: '#EA580C' }}>
        <Clock3 size={20} aria-hidden />
      </span>
      <span className="min-w-0 flex-1">
        <span className="block text-sm font-bold">وصلت للحد اليومي{info.limit ? ` (${info.limit} طلب في اليوم)` : ''}</span>
        <span className="block text-xs" style={{ color: theme.MUTED }}>بيتجدد بعد {hourWord} — ارجع وقتها وكمل على طول.</span>
      </span>
    </span>
  );
}
