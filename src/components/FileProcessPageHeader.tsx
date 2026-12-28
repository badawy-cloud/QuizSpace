import React from 'react';
import { Check, ChevronRight, Clock, FileText, Wand2, X } from 'lucide-react';
import {
  fileModeDescription,
  fileModeTitle,
  fileResultSummary,
  type FileProcessMode,
  type FileProcessSourceKind,
} from '../lib/fileProcessCopy';

export interface FileProcessResult {
  mode: FileProcessMode | null;
  count: number;
  fileName: string;
}

interface FileProcessPageHeaderProps {
  isAr: boolean;
  /** The picked file's name, shown first at the top of the page. */
  fileName: string;
  /** The one door this page runs, fixed by its route — never switchable here. */
  mode: FileProcessMode;
  sourceKind?: FileProcessSourceKind;
  /** Back to the source cards; the draft (file, name, settings, questions) is kept. */
  onBack: () => void;
  /** Leave the file page without losing the draft. */
  onCancel: () => void;
  isProcessing: boolean;
  result: FileProcessResult | null;
  /** Start another file operation, keeping the current questions until it lands. */
  onNewOperation: () => void;
  aiNameLocked: boolean;
  onUnlockAiName: () => void;
}

/**
 * The head of one dedicated file-process page: the file's name first, the
 * page's single door named plainly (extraction and generation are separate
 * routes, so there is no mode switch here), and the organised way out
 * (back / cancel, both preserving the draft). The upload,
 * settings, progress and review sections render below it in QuizCreator.
 */
export default function FileProcessPageHeader({
  isAr,
  fileName,
  mode,
  sourceKind = 'file',
  onBack,
  onCancel,
  isProcessing,
  result,
  onNewOperation,
  aiNameLocked,
  onUnlockAiName,
}: FileProcessPageHeaderProps) {
  const shownFileName = result?.fileName?.trim() || fileName.trim();
  return (
    <section
      data-testid="file-process-page"
      aria-label={isAr ? 'صفحة معالجة الملف' : 'File processing page'}
      dir={isAr ? 'rtl' : 'ltr'}
      className="order-1 space-y-5 rounded-[28px] border border-[#007472]/25 bg-white/80 p-5 text-start shadow-sm backdrop-blur-xl motion-safe:animate-fade-in dark:border-[#2AC3BB]/25 dark:bg-slate-900/60 sm:p-7"
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <button
          type="button"
          onClick={onBack}
          className="inline-flex min-h-11 items-center gap-1.5 rounded-xl border border-slate-200 px-4 text-xs font-black text-[#007472] transition-[background-color,transform] duration-200 hover:bg-[#007472]/5 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:border-slate-700 dark:text-[#2AC3BB]"
        >
          <ChevronRight className="h-4 w-4 rtl:rotate-0 ltr:rotate-180" aria-hidden="true" />
          <span>{isAr ? 'رجوع للمصادر' : 'Back to sources'}</span>
        </button>
        <button
          type="button"
          onClick={onCancel}
          className="inline-flex min-h-11 items-center gap-1.5 rounded-xl px-4 text-xs font-black text-slate-500 transition-[background-color,color,transform] duration-200 hover:bg-rose-50 hover:text-rose-600 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-rose-400/50 dark:text-slate-400 dark:hover:bg-rose-950/30"
        >
          <X className="h-4 w-4" aria-hidden="true" />
          <span>{isAr ? 'إلغاء — المسودة محفوظة' : 'Cancel — draft kept'}</span>
        </button>
      </div>

      <div className="flex items-start gap-3">
        <span className="flex h-12 w-12 shrink-0 items-center justify-center rounded-2xl bg-gradient-to-br from-[#007472] to-[#2AC3BB] text-white shadow-md shadow-[#007472]/20">
          <FileText className="h-6 w-6" aria-hidden="true" />
        </span>
        <div className="min-w-0 flex-1">
          <p className="text-[11px] font-black uppercase tracking-wide text-[#007472] dark:text-[#2AC3BB]">
            {sourceKind === 'image' ? (isAr ? 'اسم الصورة' : 'Image name') : (isAr ? 'اسم الملف' : 'File name')}
          </p>
          <h2
            className="truncate text-lg font-black text-slate-900 dark:text-slate-50 sm:text-xl"
            title={shownFileName || undefined}
          >
            {shownFileName || (sourceKind === 'image' ? (isAr ? 'لسه ما اخترتش صورة' : 'No image chosen yet') : (isAr ? 'لسه ما اخترتش ملف' : 'No file chosen yet'))}
          </h2>
          <p className="mt-1 flex items-start gap-1.5 text-[11px] font-semibold leading-5 text-slate-500 dark:text-slate-400">
            <Clock className="mt-0.5 h-3.5 w-3.5 shrink-0" aria-hidden="true" />
            <span>
              {isAr
                ? 'الملف محفوظ عندنا عشان العملية تكمل، وبيتمسح نهائيًا بعد 3 ساعات بالكتير.'
                : 'Your file is kept only so the process can finish, and is deleted completely within 3 hours.'}
            </span>
          </p>
        </div>
        {isProcessing && (
          <span
            role="status"
            className="inline-flex shrink-0 items-center gap-1.5 rounded-full border border-[#007472]/30 bg-[#007472]/5 px-3 py-1.5 text-[11px] font-black text-[#007472] dark:border-[#2AC3BB]/40 dark:text-[#2AC3BB]"
          >
            <span className="h-2 w-2 rounded-full bg-[#2AC3BB] motion-safe:animate-pulse" aria-hidden="true" />
            {isAr ? 'العملية شغّالة' : 'Working'}
          </span>
        )}
      </div>

      {result ? (
        <div className="space-y-3 rounded-2xl border border-emerald-500/30 bg-emerald-500/5 px-4 py-4 dark:border-emerald-400/30">
          <p className="flex items-start gap-2 text-sm font-black leading-7 text-emerald-800 dark:text-emerald-200">
            <Check className="mt-1 h-5 w-5 shrink-0" aria-hidden="true" />
            <span>{fileResultSummary(result.mode, result.count, result.fileName, isAr)}</span>
          </p>
          <div className="flex flex-wrap gap-2">
            <button
              type="button"
              onClick={onNewOperation}
              className="inline-flex min-h-11 items-center rounded-xl border border-[#007472]/30 bg-white px-4 text-xs font-black text-[#007472] transition-[background-color,transform] duration-200 hover:bg-[#007472]/5 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:bg-slate-900 dark:text-[#2AC3BB]"
            >
              {isAr ? 'عملية ملف جديدة' : 'New file operation'}
            </button>
            {aiNameLocked && (
              <button
                type="button"
                onClick={onUnlockAiName}
                className="inline-flex min-h-11 items-center gap-1.5 rounded-xl border border-[#007472]/30 bg-[#007472]/5 px-4 text-xs font-black text-[#007472] transition-[background-color,transform] duration-200 hover:bg-[#007472]/10 motion-safe:active:scale-[0.98] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[#007472]/50 dark:text-[#2AC3BB]"
              >
                <Wand2 className="h-4 w-4" aria-hidden="true" />
                <span>{isAr ? 'افتح حقل الاسم واكتبه بنفسك' : 'Unlock the name field'}</span>
              </button>
            )}
          </div>
          <p className="text-[11px] font-semibold text-slate-500 dark:text-slate-400">
            {isAr
              ? 'الأسئلة الحالية محفوظة لحد ما العملية الجديدة تخلص، والرجوع أو الإلغاء مش بيمسح المسودة.'
              : 'The current questions are kept until a new operation finishes; back and cancel never clear the draft.'}
          </p>
        </div>
      ) : (
        <div className="space-y-3">
          <div>
            <h3 className="text-base font-black text-slate-900 dark:text-slate-50 sm:text-lg">
              {fileModeTitle(mode, isAr, sourceKind)}
            </h3>
            <p className="mt-1 text-xs font-semibold leading-6 text-slate-500 dark:text-slate-400">
              {fileModeDescription(mode, isAr, sourceKind)}
            </p>
          </div>
          <p className="text-[11px] font-semibold text-slate-500 dark:text-slate-400">
            {mode === 'generate'
              ? (isAr
                ? 'الصفحة دي للتوليد بس: مفيهاش استخراج. ارفع المصدر، ظبّط العدد والإعدادات، وبعدين ابدأ من زر العملية تحت. الاستخراج ليه صفحته لوحده من قائمة طرق الإنشاء.'
                : 'This page only generates: there is no extraction here. Attach the source, set the count and settings, then start below. Extraction has its own page from the creation methods list.')
              : (isAr
                ? 'الصفحة دي للاستخراج بس: مفيهاش توليد. ارفع المصدر، ظبّط العدد والإعدادات، وبعدين ابدأ من زر العملية تحت. التوليد ليه صفحته لوحده من قائمة طرق الإنشاء.'
                : 'This page only extracts: there is no generation here. Attach the source, set the count and settings, then start below. Generation has its own page from the creation methods list.')}
          </p>
        </div>
      )}
    </section>
  );
}
