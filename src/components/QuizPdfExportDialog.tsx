import { useState } from 'react';
import { createPortal } from 'react-dom';
import { CheckCircle2, Download, FileText, Loader2, X } from 'lucide-react';
import type { Quiz } from '../types';
import { quizQuestionCount } from '../lib/quizQuestionCount';
import { showAppMessage } from './Toast';
import { downloadQuizPdfBytes } from '../lib/quizPdf';
import {
  createQuizPdfPro,
  getQuizPdfProFileName,
  type QuizPdfProBranding,
  type QuizPdfVariant,
} from '../lib/quizPdfPro';

interface QuizPdfExportDialogProps {
  open: boolean;
  quiz: Quiz;
  isAr: boolean;
  branding?: QuizPdfProBranding;
  onClose: () => void;
  /** Called after a file was downloaded, e.g. to store it in the export history. */
  onExported?: (variant: QuizPdfVariant, bytes: Uint8Array, fileName: string) => void | Promise<void>;
  /** Keeps the previous jsPDF export reachable while the new layouts settle in. */
  onLegacyExport?: () => void | Promise<void>;
  legacyLabel?: string;
}

export function QuizPdfExportDialog({
  open,
  quiz,
  isAr,
  branding,
  onClose,
  onExported,
  onLegacyExport,
  legacyLabel,
}: QuizPdfExportDialogProps) {
  const [busy, setBusy] = useState<QuizPdfVariant | 'legacy' | null>(null);

  if (!open || typeof document === 'undefined') return null;

  const failure = isAr ? 'تعذر إنشاء ملف PDF حالياً. حاول مرة أخرى.' : 'Could not create the PDF right now. Please try again.';

  const run = async (variant: QuizPdfVariant) => {
    if (busy) return;
    setBusy(variant);
    try {
      const bytes = await createQuizPdfPro(quiz, { variant, branding });
      const fileName = getQuizPdfProFileName(quiz, variant);
      downloadQuizPdfBytes(bytes, fileName);
      try {
        await onExported?.(variant, bytes, fileName);
      } catch (error) {
        console.warn('PDF was generated but export bookkeeping failed:', error);
      }
      onClose();
    } catch (error) {
      console.error('Quiz PDF export failed:', error);
      showAppMessage(failure);
    } finally {
      setBusy(null);
    }
  };

  const runLegacy = async () => {
    if (busy || !onLegacyExport) return;
    setBusy('legacy');
    try {
      await onLegacyExport();
      onClose();
    } catch (error) {
      console.error('Legacy quiz PDF export failed:', error);
      showAppMessage(failure);
    } finally {
      setBusy(null);
    }
  };

  const options = [
    {
      variant: 'paper' as const,
      Icon: FileText,
      title: isAr ? 'ورقة أسئلة' : 'Question paper',
      body: isAr
        ? 'صفحات الأسئلة بدون أي إجابات، مع خانات الاسم ورقم الجلوس والدرجة، وفي آخرها مفتاح الإجابات والتعليلات.'
        : 'Answer-free question pages with name, seat and score boxes, plus the answer key and explanations at the end.',
    },
    {
      variant: 'answers' as const,
      Icon: CheckCircle2,
      title: isAr ? 'نسخة بالإجابات' : 'Answer copy',
      body: isAr
        ? 'الإجابة الصحيحة معلَّمة في كل سؤال، وتحتها الشرح إن وُجد. للمراجعة والمدرّس.'
        : 'The correct option is marked on every question, with the explanation underneath when it exists. For review and teachers.',
    },
  ];

  return createPortal(
    <div
      className="fixed inset-0 z-[10000] flex items-end justify-center bg-slate-950/70 p-3 backdrop-blur-md sm:items-center"
      onClick={onClose}
      role="dialog"
      aria-modal="true"
      aria-labelledby="quiz-pdf-export-title"
    >
      <div
        className="uipro-glass-surface w-full max-w-lg overflow-hidden rounded-[28px] border border-[#007472]/20 shadow-2xl dark:border-[#2AC3BB]/20"
        onClick={(event) => event.stopPropagation()}
        dir={isAr ? 'rtl' : 'ltr'}
      >
        <div className="flex items-start justify-between gap-3 border-b border-slate-200/80 bg-gradient-to-r from-[#007472]/10 via-[#2AC3BB]/5 to-transparent px-5 py-4 dark:border-slate-800/80">
          <div>
            <h3 id="quiz-pdf-export-title" className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white">
              <Download className="h-5 w-5 text-[#007472] dark:text-[#2AC3BB]" />
              {isAr ? 'تصدير الاختبار PDF' : 'Export quiz as PDF'}
            </h3>
            <p className="mt-1 line-clamp-2 text-xs font-bold text-slate-500 dark:text-slate-400">
              {quiz.title} · {isAr ? `${quizQuestionCount(quiz)} سؤالًا` : `${quizQuestionCount(quiz)} questions`}
            </p>
          </div>
          <button
            type="button"
            onClick={onClose}
            className="rounded-xl p-2 text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800"
            aria-label={isAr ? 'إغلاق' : 'Close'}
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="space-y-2.5 p-4 sm:p-5">
          {options.map(({ variant, Icon, title, body }) => {
            const active = busy === variant;
            return (
              <button
                key={variant}
                type="button"
                onClick={() => run(variant)}
                disabled={busy !== null}
                className="flex w-full items-start gap-3 rounded-2xl border border-slate-200 bg-white/80 p-3.5 text-start transition hover:border-[#007472]/40 hover:bg-[#007472]/5 disabled:opacity-60 dark:border-slate-700 dark:bg-slate-900/70 dark:hover:border-[#2AC3BB]/40 dark:hover:bg-[#007472]/20"
              >
                <span className="mt-0.5 flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-[#007472]/10 text-[#007472] dark:bg-[#2AC3BB]/15 dark:text-[#2AC3BB]">
                  {active ? <Loader2 className="h-4 w-4 animate-spin" /> : <Icon className="h-4 w-4" />}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block text-sm font-black text-slate-900 dark:text-white">{title}</span>
                  <span className="mt-0.5 block text-xs font-medium leading-5 text-slate-500 dark:text-slate-400">{body}</span>
                </span>
                <Download className="mt-1 h-4 w-4 shrink-0 text-slate-400" />
              </button>
            );
          })}
        </div>

        {onLegacyExport && (
          <div className="border-t border-slate-200/80 px-4 py-3 dark:border-slate-800/80">
            <button
              type="button"
              onClick={runLegacy}
              disabled={busy !== null}
              className="text-xs font-bold text-slate-500 underline-offset-4 hover:text-slate-700 hover:underline disabled:opacity-60 dark:text-slate-400 dark:hover:text-slate-200"
            >
              {busy === 'legacy'
                ? (isAr ? 'جاري تجهيز التصدير القديم...' : 'Preparing the previous export...')
                : legacyLabel || (isAr ? 'التصدير القديم (نسخة احتياطية)' : 'Previous export (backup)')}
            </button>
          </div>
        )}
      </div>
    </div>,
    document.body,
  );
}
