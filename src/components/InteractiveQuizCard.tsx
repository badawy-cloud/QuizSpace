import { showAppMessage } from './Toast';
import React, { useEffect, useRef, useState } from 'react';
import gsap from 'gsap';
import { useGSAP } from '@gsap/react';
import { Quiz, Question } from '../types';
import { Star, Play, Share2, Trash2, Tag, Gem, Users, X, Loader2, Download, FileSpreadsheet, Printer, ChevronDown, Eye, CheckCircle2, Settings2, PenTool, Bookmark } from 'lucide-react';
import { UserBadge } from './UserBadge';
import { PremiumNameTag } from './PremiumNameTag';
import ParallaxTiltCard from './ParallaxTiltCard';
import { getQuizSolvers, getQuizTakersUnique, getCompletionsByQuizId, getBookmarkedQuizIds, addBookmark, removeBookmark, getQuizQuestions } from '../lib/db';
import { isGuestIdentity } from '../lib/guestIdentity';
import { QuizCompletion } from '../types';
import { createPortal } from 'react-dom';
import { downloadQuizPdfBytes } from '../lib/quizPdf';
import type { QuizPdfVariant } from '../lib/quizPdfPro';
import { lazyWithChunkRecovery } from '../lib/lazyChunk';
import { quizQuestionCount } from '../lib/quizQuestionCount';
import BidiText from './BidiText';

// The PDF builder and the essay-review modal are only needed once someone asks for them, but they were
// imported statically, so every Explore visitor downloaded both before the first card could paint.
// They load on intent: the fetch starts when the panel that offers them opens (see openPdfSettings and
// openAttempts), which is seconds before the button is pressed, and the press waits only if the
// connection is slower than that.
const loadQuizPdfPro = () => import('../lib/quizPdfPro');
const loadEssayReviewModal = () => import('./EssayReviewModal').then((module) => ({ default: module.EssayReviewModal }));
const LazyEssayReviewModal = lazyWithChunkRecovery(loadEssayReviewModal, 'essay-review-modal');
const prefetch = (load: () => Promise<unknown>) => { void load().catch(() => undefined); };

gsap.registerPlugin(useGSAP);

// The read is shared in db.ts, which is where every card can reach the same in-flight request: this
// module used to keep its own cache and fill it only after its own request came back, so the cards
// that mounted together all missed it and all fired the same request.
async function loadBookmarkIds(userId: string): Promise<string[]> {
  return getBookmarkedQuizIds(userId);
}
// Keep the modal and print window independent from transformed/overflow-hidden card ancestors.

const QUIZ_FRAME_CLASSES: Record<string, string> = {
  quiz_frame_electric: 'quiz-frame-electric',
  quiz_frame_aurora: 'quiz-frame-aurora',
  quiz_frame_cyber: 'quiz-frame-cyber',
  quiz_frame_crystal: 'quiz-frame-crystal',
  quiz_frame_solar: 'quiz-frame-solar',
};

interface InteractiveQuizCardProps {
  quiz: Quiz;
  idx?: number;
  isAr?: boolean;
  lang?: 'ar' | 'en';
  t?: any;
  currentUserEmail?: string | null | undefined;
  currentUserId?: string | null | undefined;
  onStartQuiz: (quizId: string) => void;
  onShareQuiz?: (quizId: string, quizTitle: string, quizDescription?: string) => void;
  onEditQuiz?: (quiz: Quiz) => void;
  onViewProfile?: (creatorId: string) => void;
  creatorTier?: 'free' | 'premium' | 'enterprise';
  onDeleteClick?: (quizId: string) => void;
  view?: 'grid' | 'list';
  isAdmin?: boolean;
}

export function InteractiveQuizCard({
  quiz,
  idx = 0,
  isAr: isArProp,
  lang,
  t,
  currentUserEmail,
  currentUserId,
  onStartQuiz,
  onShareQuiz,
  onEditQuiz,
  onViewProfile,
  creatorTier = 'free',
  onDeleteClick,
  view = 'grid',
  isAdmin: isAdminProp = false
}: InteractiveQuizCardProps) {
  const isAr = isArProp !== undefined ? isArProp : lang === 'ar';
  const quizFrameClass = quiz.creatorIsPremium ? (QUIZ_FRAME_CLASSES[quiz.creatorQuizFrameId || ''] || '') : '';
  const isGuest = !currentUserId || currentUserId.startsWith('user-');
  const canEdit = !isGuest && (isAdminProp || quiz.creatorId === currentUserId);

  const [isSaved, setIsSaved] = useState(false);
  const [isSavingBookmark, setIsSavingBookmark] = useState(false);
  useEffect(() => {
    let alive = true;
    if (!currentUserId || isGuest) { setIsSaved(false); return; }
    loadBookmarkIds(currentUserId)
      .then(ids => { if (alive) setIsSaved(ids.includes(quiz.id)); })
      .catch(() => {});
    return () => { alive = false; };
  }, [currentUserId, quiz.id, isGuest]);

  const toggleBookmark = async (event: React.MouseEvent) => {
    event.stopPropagation();
    if (!currentUserId || isGuest || isSavingBookmark) return;
    const next = !isSaved;
    setIsSaved(next);
    setIsSavingBookmark(true);
    try {
      if (next) await addBookmark(currentUserId, quiz.id);
      else await removeBookmark(currentUserId, quiz.id);
    } catch (err) {
      console.error('Failed to sync bookmark:', err);
      setIsSaved(!next);
    } finally {
      setIsSavingBookmark(false);
    }
  };
  // Attempt details are available to the quiz creator and the super-admin;
  // the database RPC applies the same authorization rule server-side.
  const canManageQuizAttempts = canEdit;
  const canViewAttempts = canManageQuizAttempts;
  const [attempts, setAttempts] = useState<QuizCompletion[]>([]);
  const [attemptsOpen, setAttemptsOpen] = useState(false);
  const [attemptsLoading, setAttemptsLoading] = useState(false);
  const [essayReviewOpen, setEssayReviewOpen] = useState(false);

  const refreshAttempts = async () => {
    try {
      const res = await getQuizTakersUnique(quiz.id);
      if (res && res.length > 0) setAttempts(res);
    } catch (error) { console.debug('Handled non-fatal exception:', error); }
  };
  const [exportMenuOpen, setExportMenuOpen] = useState(false);
  // True while a PDF or print copy is being prepared, so the buttons say so instead of looking dead.
  const [pdfBusy, setPdfBusy] = useState(false);
  const [pdfSettingsOpen, setPdfSettingsOpen] = useState(false);
  const [quizPreviewOpen, setQuizPreviewOpen] = useState(false);
  const [quizPreviewLoading, setQuizPreviewLoading] = useState(false);

  // The catalog list no longer ships the questions array (it is the whole
  // payload), so a card loads its own questions the moment a panel needs them:
  // the attempts list, the PDF export and print. One request per card, shared.
  const [questions, setQuestions] = useState<Question[]>(quiz.questions || []);
  const questionsRequest = useRef<Promise<Question[]> | null>(null);
  const ensureQuestions = React.useCallback(async (): Promise<Question[]> => {
    if (quiz.questions && quiz.questions.length > 0) return quiz.questions;
    if (questions.length > 0) return questions;
    if (!questionsRequest.current) {
      // The owner is served their own key by an owner-checked RPC; a guest, and anyone
      // else who is not this quiz's owner, is served a payload without one.
      const viewerOwnsQuiz = !!currentUserId && quiz.creatorId === currentUserId;
      questionsRequest.current = getQuizQuestions(quiz.id, { play: !viewerOwnsQuiz })
        .then((loaded) => { setQuestions(loaded); return loaded; })
        .catch((error) => {
          console.debug('Handled non-fatal quiz question load error:', error);
          questionsRequest.current = null;
          return [] as Question[];
        });
    }
    return questionsRequest.current;
  }, [quiz.id, quiz.questions, quiz.creatorId, currentUserId, questions]);
  const [essayAnswerHeight, setEssayAnswerHeight] = useState(120);
  const [pdfTitle, setPdfTitle] = useState(quiz.title);
  const [pdfDescription, setPdfDescription] = useState(quiz.description || '');
  const [pdfStudentName, setPdfStudentName] = useState('');
  const [pdfExamDate, setPdfExamDate] = useState('');
  const [pdfScore, setPdfScore] = useState('');
  const exportMenuRef = useRef<HTMLDivElement>(null);

  useGSAP(() => {
    if (!exportMenuOpen || !exportMenuRef.current) return;
    gsap.fromTo(exportMenuRef.current, { opacity: 0, y: 8, scale: 0.96, transformOrigin: '100% 100%' }, { opacity: 1, y: 0, scale: 1, duration: 0.24, ease: 'back.out(1.6)' });
    gsap.fromTo(exportMenuRef.current.querySelectorAll('button'), { opacity: 0, x: isAr ? 8 : -8 }, { opacity: 1, x: 0, duration: 0.18, stagger: 0.045, ease: 'power2.out' });
  }, { dependencies: [exportMenuOpen, isAr], scope: exportMenuRef });

  const openPdfSettings = () => {
    void ensureQuestions();
    prefetch(loadQuizPdfPro);
    setExportMenuOpen(false);
    setPdfTitle(quiz.title);
    setPdfDescription(quiz.description || '');
    setPdfStudentName('');
    setPdfExamDate(new Date().toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US'));
    setPdfScore('');
    setPdfSettingsOpen(true);
  };

  // Preview means looking at the quiz itself. It used to open the export
  // setup, so the button promised one thing and delivered another; PDF and
  // print keep their own buttons and their own dialog.
  const openQuizPreview = (event?: React.MouseEvent) => {
    event?.stopPropagation();
    setExportMenuOpen(false);
    setQuizPreviewOpen(true);
    setQuizPreviewLoading(true);
    void ensureQuestions().finally(() => setQuizPreviewLoading(false));
  };

  const downloadPdf = async (variant: QuizPdfVariant) => {
    if (pdfBusy) return;
    setPdfBusy(true);
    try {
      const parsedScore = pdfScore.trim() === '' ? null : Number(pdfScore);
      const branding = {
        institutionName: quiz.creatorName || '',
        pdfTitle,
        pdfDescription,
        studentName: pdfStudentName,
        examDate: pdfExamDate,
        score: Number.isFinite(parsedScore) ? parsedScore : null,
        essayAnswerHeight,
      };
      const fullQuestions = await ensureQuestions();
      const quizForPdf = { ...quiz, questions: fullQuestions };
      const { createQuizPdfPro, getQuizPdfProFileName } = await loadQuizPdfPro();
      const bytes = await createQuizPdfPro(quizForPdf, { variant, branding });
      downloadQuizPdfBytes(bytes, getQuizPdfProFileName(quizForPdf, variant));
    } catch (error) {
      console.error('Quiz PDF export failed:', error);
      showAppMessage(isAr ? 'تعذر إنشاء ملف PDF حالياً. حاول مرة أخرى.' : 'Could not create the PDF right now. Please try again.');
    } finally {
      setPdfBusy(false);
      setPdfSettingsOpen(false);
    }
  };

  const openAttempts = async (event: React.MouseEvent) => {
    event.stopPropagation();
    if (!canViewAttempts) return;
    void ensureQuestions();
    prefetch(loadEssayReviewModal);
    setAttemptsOpen(true);
    setAttemptsLoading(true);
    try {
      // quiz_solvers is the path the database authorises for a creator or an admin. The older
      // reads stay behind it so a deployment without the function still shows something.
      let res: QuizCompletion[] = [];
      try {
        res = await getQuizSolvers(quiz.id);
      } catch (solverError) {
        console.debug('quiz_solvers unavailable, falling back:', solverError);
        res = await getQuizTakersUnique(quiz.id);
      }
      if (res && res.length > 0) {
        setAttempts(res);
      } else {
        const fallback = await getCompletionsByQuizId(quiz.id);
        setAttempts(fallback);
      }
    } catch (err) {
      console.warn('Failed to load quiz attempts:', err);
      try {
        const fallback = await getCompletionsByQuizId(quiz.id);
        setAttempts(fallback);
      } catch (_) {
        setAttempts([]);
      }
    } finally {
      setAttemptsLoading(false);
    }
  };

  const handleCardClick = (event: React.MouseEvent<HTMLDivElement>) => {
    if (event.target instanceof Element && event.target.closest('[data-card-action]')) return;
    onStartQuiz(quiz.id);
  };

  const quizAttemptsButton = (
    <button
      type="button"
      data-card-action="attempts"
      onClick={openAttempts}
      disabled={!canViewAttempts}
      className="inline-flex min-h-11 max-w-full touch-manipulation cursor-pointer select-none active:scale-95 items-center justify-center gap-2 rounded-xl border border-cyan-300/80 bg-gradient-to-r from-[#007472]/5 to-[#2AC3BB]/5 px-4 py-2.5 text-xs font-black text-[#007472] dark:text-[#2AC3BB] shadow-sm transition-all hover:shadow-md focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-[#2AC3BB]/40 disabled:cursor-not-allowed disabled:opacity-50 dark:border-cyan-700/70 dark:from-cyan-950/50 dark:to-[#007472]/20 dark:text-cyan-200 sm:text-sm"
      title={isAr ? 'مشاهدة من دخلوا الاختبار' : 'View who took this quiz'}
      aria-label={`${isAr ? 'مشاهدة من دخلوا الاختبار' : 'View who took this quiz'} (${quiz.totalPlays || 0})`}
    >
      <Users className="h-4 w-4 shrink-0" />
      <span className="whitespace-nowrap">{isAr ? 'مشاهدة من دخلوا الاختبار' : 'View who took this quiz'}</span>
      <span className="min-w-7 rounded-full bg-[#007472]/10 px-2 py-0.5 text-center text-xs font-black text-[#007472] dark:text-[#2AC3BB] dark:bg-[#007472]/30 dark:text-cyan-100">
        {quiz.totalPlays || 0}
      </span>
    </button>
  );

  const printQuiz = async () => {
    if (pdfBusy) return;
    setPdfBusy(true);
    try {
      const fullQuestions = await ensureQuestions();
      const { printQuizPdfPro } = await loadQuizPdfPro();
      const result = await printQuizPdfPro({ ...quiz, questions: fullQuestions }, {
        branding: {
          institutionName: quiz.creatorName || '',
          pdfTitle,
          pdfDescription,
          studentName: pdfStudentName,
          examDate: pdfExamDate,
          essayAnswerHeight,
        },
      });
      if (result === 'downloaded') {
        showAppMessage(isAr
          ? 'نزّلنا ورقة الأسئلة على جهازك. افتحها من التنزيلات ثم اختر طباعة.'
          : 'The question paper was saved to your device. Open it from Downloads, then print.');
      } else if (result === 'opened') {
        showAppMessage(isAr ? 'افتح الملف ثم اختر «مشاركة» ← «طباعة».' : 'Open the file, then choose Share → Print.');
      }
    } catch (error) {
      console.error('Quiz print failed:', error);
      showAppMessage(isAr ? 'تعذر تجهيز نسخة الطباعة حالياً.' : 'Could not prepare the print copy right now.');
    } finally {
      setPdfBusy(false);
      setPdfSettingsOpen(false);
    }
  };

  const downloadFile = (filename: string, content: string, mimeType: string) => {
    const blob = new Blob([content], { type: mimeType });
    const url = URL.createObjectURL(blob);
    const anchor = document.createElement('a');
    anchor.href = url;
    anchor.download = filename;
    document.body.appendChild(anchor);
    anchor.click();
    anchor.remove();
    URL.revokeObjectURL(url);
  };

  const exportAttemptsCsv = () => {
    if (!canViewAttempts || attemptsLoading || attempts.length === 0) return;
    const headers = isAr ? ['اسم العضو', 'الدرجة', 'إجمالي الأسئلة', 'تاريخ الحل'] : ['Member', 'Score', 'Total Questions', 'Solved At'];
    const escapeCsv = (value: unknown) => `"${String(value ?? '').replace(/"/g, '""')}"`;
    const rows = attempts.map((attempt) => [attempt.takerName, attempt.score, attempt.totalQuestions, attempt.createdAt ? new Date(attempt.createdAt).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-US') : '']);
    const csv = '\ufeff' + [headers, ...rows].map((row) => row.map(escapeCsv).join(',')).join('\r\n');
    downloadFile(`${quiz.title || 'quiz'}-members.csv`, csv, 'text/csv;charset=utf-8');
  };

  const exportAttemptsExcel = () => {
    if (!canViewAttempts || attemptsLoading || attempts.length === 0) return;
    const headers = isAr ? ['اسم العضو', 'الدرجة', 'إجمالي الأسئلة', 'تاريخ الحل'] : ['Member', 'Score', 'Total Questions', 'Solved At'];
    const escapeHtml = (value: unknown) => String(value ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    const cells = (row: unknown[]) => row.map((value) => `<td>${escapeHtml(value)}</td>`).join('');
    const rows = attempts.map((attempt) => [attempt.takerName, attempt.score, attempt.totalQuestions, attempt.createdAt ? new Date(attempt.createdAt).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-US') : '']);
    const html = `\ufeff<html><head><meta charset="utf-8"><style>body{font-family:Arial}table{border-collapse:collapse}td,th{border:1px solid #ccc;padding:6px}</style></head><body><h2>${escapeHtml(quiz.title)}</h2><table><thead><tr>${cells(headers)}</tr></thead><tbody>${rows.map((row) => `<tr>${cells(row)}</tr>`).join('')}</tbody></table></body></html>`;
    downloadFile(`${quiz.title || 'quiz'}-members.xls`, html, 'application/vnd.ms-excel;charset=utf-8');
  };

  React.useEffect(() => {
    if (!attemptsOpen) return;
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setAttemptsOpen(false);
    };
    document.addEventListener('keydown', handleKeyDown);
    return () => {
      document.body.style.overflow = previousOverflow;
      document.removeEventListener('keydown', handleKeyDown);
    };
  }, [attemptsOpen]);

  const attemptsPanel = attemptsOpen && typeof document !== 'undefined' ? createPortal(
    <div className="fixed inset-0 z-[9999] flex items-center justify-center bg-slate-950/60 p-4 backdrop-blur-md animate-fade-in" onClick={() => setAttemptsOpen(false)} role="dialog" aria-modal="true" aria-labelledby={`attempts-title-${quiz.id}`}>
      <div className="uipro-glass-surface w-full max-w-lg max-h-[min(660px,90vh)] overflow-hidden rounded-[28px] border border-[#007472]/20 dark:border-[#2AC3BB]/20 shadow-2xl" onClick={(e) => e.stopPropagation()} dir={isAr ? 'rtl' : 'ltr'}>
        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-slate-200/80 px-6 py-4.5 dark:border-slate-800/80 bg-gradient-to-r from-[#007472]/5 via-[#2AC3BB]/5 to-transparent">
          <div>
            <h3 id={`attempts-title-${quiz.id}`} className="font-display font-black text-base text-slate-900 dark:text-white flex items-center gap-2">
              <Users className="w-4 h-4 text-[#007472] dark:text-[#2AC3BB]" />
              <span>{isAr ? 'الأعضاء الذين حلوا الاختبار' : 'Members who solved this quiz'}</span>
            </h3>
            <p className="mt-0.5 text-xs text-slate-500 dark:text-slate-400 font-bold truncate max-w-xs">{quiz.title}</p>
          </div>
          <div className="flex items-center gap-2">
            {questions.some(q => q.type === 'essay') && (
              <button
                type="button"
                onClick={() => setEssayReviewOpen(true)}
                className="inline-flex items-center gap-1.5 rounded-xl bg-amber-500/10 px-3 py-2 text-xs font-black text-amber-600 transition-all hover:bg-amber-500/20 dark:text-amber-400 cursor-pointer border border-amber-500/20"
                title={isAr ? 'مراجعة وتصحيح المقالي' : 'Grade Essays'}
              >
                <PenTool className="w-3.5 h-3.5 text-amber-500" />
                <span>{isAr ? 'تصحيح المقالي' : 'Grade Essays'}</span>
              </button>
            )}
            <button type="button" onClick={exportAttemptsCsv} disabled={attemptsLoading || attempts.length === 0} className="inline-flex items-center gap-1.5 rounded-xl bg-emerald-500/10 px-3 py-2 text-xs font-black text-emerald-600 transition-all hover:bg-emerald-500/20 disabled:cursor-not-allowed disabled:opacity-40 dark:text-emerald-400" title="CSV"><Download className="h-3.5 w-3.5" />CSV</button>
            <button type="button" onClick={exportAttemptsExcel} disabled={attemptsLoading || attempts.length === 0} className="inline-flex items-center gap-1.5 rounded-xl bg-blue-500/10 px-3 py-2 text-xs font-black text-blue-600 transition-all hover:bg-blue-500/20 disabled:cursor-not-allowed disabled:opacity-40 dark:text-blue-400" title="Excel"><FileSpreadsheet className="h-3.5 w-3.5" />Excel</button>
            <button type="button" onClick={() => setAttemptsOpen(false)} className="rounded-xl p-2 text-slate-400 hover:text-slate-700 hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors"><X className="h-4 w-4" /></button>
          </div>
        </div>
        <div className="max-h-[min(520px,70vh)] overflow-y-auto p-4 sm:p-5 space-y-2.5">
          {attemptsLoading ? (
            <div className="flex flex-col items-center justify-center gap-3 py-16 text-xs font-bold text-slate-400">
              <Loader2 className="h-6 w-6 animate-spin text-primary" />
              <span>{isAr ? 'جاري تحميل قائمة الأبطال والحلول...' : 'Loading quiz solvers list...'}</span>
            </div>
          ) : attempts.length === 0 ? (
            <div className="py-16 text-center text-xs font-bold text-slate-400">
              <Users className="w-10 h-10 mx-auto mb-2 text-slate-400 opacity-60" />
              <span>{isAr ? 'لا توجد محاولات مسجلة بعد — كُن أول من يحل هذا الاختبار!' : 'No recorded attempts yet — be the first to solve it!'}</span>
            </div>
          ) : (
            <div className="space-y-2">
              {attempts.map((attempt, aIdx) => {
                const medal = aIdx === 0 ? '' : aIdx === 1 ? '' : aIdx === 2 ? '' : `#${aIdx + 1}`;
                const pct = attempt.totalQuestions > 0 ? Math.round((attempt.score / attempt.totalQuestions) * 100) : 100;
                const isPendingEssay = attempt.hasPendingEssay || attempt.reviewStatus === 'pending_creator_review';
                return (
                  <div key={attempt.id || aIdx} className="flex items-center justify-between rounded-2xl border border-slate-200/70 bg-slate-50/80 p-3.5 dark:border-slate-800 dark:bg-slate-900/60 hover:border-primary/30 transition-colors">
                    <div className="flex items-center gap-3">
                      <span className="w-7 text-center font-black text-xs text-slate-400 select-none">{medal}</span>
                      <div className="w-9 h-9 rounded-xl bg-gradient-to-br from-[#007472]/20 to-[#2AC3BB]/20 text-primary dark:text-primary-light flex items-center justify-center font-black text-xs border border-primary/20">
                        {attempt.takerName ? attempt.takerName.slice(0, 1) : ''}
                      </div>
                      <div>
                        <div className="flex items-center gap-2">
                          <p className="font-bold text-xs text-slate-900 dark:text-slate-100">{attempt.takerName || (isAr ? 'زائر متميز' : 'Member')}</p>
                          {isPendingEssay && (
                            <span className="rounded-md bg-amber-500/15 border border-amber-500/30 px-1.5 py-0.5 text-xs font-black text-amber-600 dark:text-amber-400">
                              {isAr ? 'بانتظار التصحيح' : 'Pending Review'}
                            </span>
                          )}
                        </div>
                        <p className="text-xs font-bold text-slate-400 mt-0.5">{attempt.createdAt ? new Date(attempt.createdAt).toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : ''}</p>
                      </div>
                    </div>
                    <div className="flex items-center gap-2">
                      {isPendingEssay && canManageQuizAttempts && (
                        <button
                          type="button"
                          onClick={() => {
                            setAttemptsOpen(false);
                            setEssayReviewOpen(true);
                          }}
                          className="inline-flex items-center gap-1 rounded-xl bg-amber-500/10 px-2.5 py-1 text-xs font-black text-amber-600 dark:text-amber-400 border border-amber-500/20 hover:bg-amber-500/20 transition-all cursor-pointer"
                          title={isAr ? 'مراجعة وتصحيح المقالي' : 'Review & Grade'}
                        >
                          <PenTool className="w-3 h-3 text-amber-500" />
                          <span>{isAr ? 'تصحيح' : 'Grade'}</span>
                        </button>
                      )}
                      <span className="rounded-xl bg-emerald-500/10 dark:bg-emerald-500/20 px-2.5 py-1 text-xs font-black font-mono text-emerald-600 dark:text-emerald-400 border border-emerald-500/20">{pct}%</span>
                      <span className="rounded-xl bg-primary/10 px-2.5 py-1 text-xs font-black text-primary font-mono">{attempt.score}/{attempt.totalQuestions}</span>
                    </div>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      </div>
    </div>,
    document.body,
  ) : null;

  const quizPreviewPanel = quizPreviewOpen && typeof document !== 'undefined' ? createPortal(
    <div className="fixed inset-0 z-[10000] flex items-center justify-center bg-slate-950/70 p-3 backdrop-blur-md" onClick={() => setQuizPreviewOpen(false)} role="dialog" aria-modal="true" aria-labelledby={`quiz-preview-title-${quiz.id}`}>
      <div className="uipro-glass-surface flex max-h-[94vh] w-full max-w-2xl flex-col overflow-hidden rounded-[28px] border border-[#007472]/20 shadow-2xl dark:border-[#2AC3BB]/20" onClick={(event) => event.stopPropagation()} dir={isAr ? 'rtl' : 'ltr'}>
        <div className="flex items-start justify-between gap-3 border-b border-slate-200/80 bg-gradient-to-r from-[#007472]/10 via-[#2AC3BB]/5 to-transparent px-5 py-4 dark:border-slate-800/80">
          <div className="min-w-0">
            <h3 id={`quiz-preview-title-${quiz.id}`} className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white">
              <Eye className="h-5 w-5 shrink-0 text-[#007472] dark:text-[#2AC3BB]" />
              <BidiText className="text-start">{quiz.title}</BidiText>
            </h3>
            {quiz.description && (
              <BidiText as="p" className="mt-1 text-start text-xs font-bold leading-5 text-slate-500 dark:text-slate-400">{quiz.description}</BidiText>
            )}
            <p className="mt-1 text-xs font-bold text-slate-400">
              {quizQuestionCount(quiz)} {isAr ? 'سؤال' : 'questions'}
              {quiz.category ? ` · ${quiz.category}` : ''}
            </p>
          </div>
          <button type="button" onClick={() => setQuizPreviewOpen(false)} className="rounded-xl p-2 text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800" aria-label={isAr ? 'إغلاق' : 'Close'}><X className="h-4 w-4" /></button>
        </div>
        <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4 sm:p-5">
          {quizPreviewLoading && questions.length === 0 ? (
            <div className="flex items-center justify-center gap-2 py-10 text-xs font-black text-slate-500 dark:text-slate-400">
              <Loader2 className="h-4 w-4 animate-spin" />
              {isAr ? 'جارٍ تحميل أسئلة المعاينة...' : 'Loading preview questions...'}
            </div>
          ) : questions.length === 0 ? (
            <p className="py-10 text-center text-xs font-bold leading-6 text-slate-500 dark:text-slate-400">
              {isAr ? 'تعذر تحميل أسئلة المعاينة حالياً. افتح الاختبار مباشرة أو حاول مرة أخرى.' : 'Preview questions could not be loaded right now. Open the quiz directly or try again.'}
            </p>
          ) : questions.map((question, questionIndex) => (
            <section key={question.id || questionIndex} className="rounded-2xl border border-slate-200/80 bg-white/70 p-4 dark:border-slate-800 dark:bg-slate-900/60">
              <div className="flex items-start gap-2">
                <span className="shrink-0 rounded-lg bg-[#007472]/10 px-2 py-1 text-xs font-black text-[#007472] dark:text-[#2AC3BB]">{questionIndex + 1}</span>
                <BidiText as="h4" className="min-w-0 flex-1 text-start text-sm font-black leading-6 text-slate-900 dark:text-white">{question.text}</BidiText>
              </div>
              {question.options?.length > 0 && (
                <ul className="mt-3 space-y-1.5">
                  {question.options.map((option, optionIndex) => (
                    <li key={optionIndex} className="rounded-xl bg-slate-50 px-3 py-2 dark:bg-slate-800/70">
                      <BidiText className="text-start text-xs font-bold leading-5 text-slate-600 dark:text-slate-300">{option}</BidiText>
                    </li>
                  ))}
                </ul>
              )}
            </section>
          ))}
        </div>
        <div className="border-t border-slate-200/80 p-4 dark:border-slate-800/80">
          <button
            type="button"
            onClick={() => { setQuizPreviewOpen(false); onStartQuiz(quiz.id); }}
            className="flex w-full items-center justify-center gap-2 rounded-2xl bg-[#EE8361] px-4 py-3 text-xs font-black text-[#14100c] shadow-md shadow-[#EE8361]/25 transition hover:brightness-110"
          >
            <Play className="h-4 w-4 fill-current" />
            {t?.startPlayBtn || (isAr ? 'ابدأ الاختبار' : 'Start quiz')}
          </button>
        </div>
      </div>
    </div>,
    document.body,
  ) : null;

  const pdfSettingsPanel = pdfSettingsOpen && typeof document !== 'undefined' ? createPortal(
    <div className="fixed inset-0 z-[10000] flex items-center justify-center bg-slate-950/70 p-3 backdrop-blur-md" onClick={() => setPdfSettingsOpen(false)} role="dialog" aria-modal="true" aria-labelledby={`pdf-settings-title-${quiz.id}`}>
      <div className="uipro-glass-surface flex max-h-[94vh] w-full max-w-3xl flex-col overflow-hidden rounded-[28px] border border-[#007472]/20 shadow-2xl dark:border-[#2AC3BB]/20" onClick={(event) => event.stopPropagation()} dir={isAr ? 'rtl' : 'ltr'}>
        <div className="flex items-start justify-between gap-3 border-b border-slate-200/80 bg-gradient-to-r from-[#007472]/10 via-[#2AC3BB]/5 to-transparent px-5 py-4 dark:border-slate-800/80">
          <div><h3 id={`pdf-settings-title-${quiz.id}`} className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white"><Settings2 className="h-5 w-5 text-[#007472] dark:text-[#2AC3BB]" />{isAr ? 'معاينة وتجهيز التصدير' : 'Export preview & setup'}</h3><p className="mt-1 text-xs font-bold text-slate-500 dark:text-slate-400">{isAr ? 'راجع البيانات، ثم اختر إنشاء PDF أو الطباعة.' : 'Review the information, then create the PDF or print it.'}</p></div>
          <button type="button" onClick={() => setPdfSettingsOpen(false)} className="rounded-xl p-2 text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800" aria-label={isAr ? 'إغلاق' : 'Close'}><X className="h-4 w-4" /></button>
        </div>
        <div className="grid min-h-0 flex-1 gap-4 overflow-y-auto p-4 sm:p-5 lg:grid-cols-[minmax(0,1fr)_250px]">
          <div className="space-y-3">
            <div><label className="mb-1 block text-xs font-black text-slate-700 dark:text-slate-200">{isAr ? 'اسم الاختبار' : 'Quiz title'}</label><input value={pdfTitle} onChange={(event) => setPdfTitle(event.target.value)} className="w-full rounded-xl border border-slate-200 bg-white/80 px-3 py-2.5 text-sm font-bold text-slate-900 outline-none focus:border-[#007472] dark:focus:border-[#2AC3BB] focus:ring-2 focus:ring-[#007472]/20 dark:border-slate-700 dark:bg-slate-900/80 dark:text-white" /></div>
            <div><label className="mb-1 block text-xs font-black text-slate-700 dark:text-slate-200">{isAr ? 'وصف الاختبار' : 'Quiz description'}</label><textarea value={pdfDescription} onChange={(event) => setPdfDescription(event.target.value)} rows={3} className="w-full resize-y rounded-xl border border-slate-200 bg-white/80 px-3 py-2.5 text-sm font-medium leading-6 text-slate-900 outline-none focus:border-[#007472] dark:focus:border-[#2AC3BB] focus:ring-2 focus:ring-[#007472]/20 dark:border-slate-700 dark:bg-slate-900/80 dark:text-white" /></div>
            <div className="grid gap-3 sm:grid-cols-2">
              <div><label className="mb-1 block text-xs font-black text-slate-700 dark:text-slate-200">{isAr ? 'اسم الطالب' : 'Student name'}</label><input value={pdfStudentName} onChange={(event) => setPdfStudentName(event.target.value)} placeholder={isAr ? 'يُترك فارغًا للكتابة اليدوية' : 'Leave blank for handwriting'} className="w-full rounded-xl border border-slate-200 bg-white/80 px-3 py-2.5 text-sm font-bold text-slate-900 outline-none focus:border-[#007472] dark:focus:border-[#2AC3BB] focus:ring-2 focus:ring-[#007472]/20 dark:border-slate-700 dark:bg-slate-900/80 dark:text-white" /></div>
              <div><label className="mb-1 block text-xs font-black text-slate-700 dark:text-slate-200">{isAr ? 'التاريخ' : 'Date'}</label><input value={pdfExamDate} onChange={(event) => setPdfExamDate(event.target.value)} className="w-full rounded-xl border border-slate-200 bg-white/80 px-3 py-2.5 text-sm font-bold text-slate-900 outline-none focus:border-[#007472] dark:focus:border-[#2AC3BB] focus:ring-2 focus:ring-[#007472]/20 dark:border-slate-700 dark:bg-slate-900/80 dark:text-white" /></div>
            </div>
            <div><label className="mb-1 block text-xs font-black text-slate-700 dark:text-slate-200">{isAr ? 'الدرجة (اختياري)' : 'Score (optional)'}</label><input type="number" min={0} max={questions.length} value={pdfScore} onChange={(event) => setPdfScore(event.target.value)} placeholder={`____ / ${questions.length}`} className="w-full rounded-xl border border-slate-200 bg-white/80 px-3 py-2.5 text-sm font-bold text-slate-900 outline-none focus:border-[#007472] dark:focus:border-[#2AC3BB] focus:ring-2 focus:ring-[#007472]/20 dark:border-slate-700 dark:bg-slate-900/80 dark:text-white" /></div>
            <div className="rounded-xl border border-slate-200 bg-slate-50/70 px-3 py-2.5 text-xs font-bold leading-5 text-slate-500 dark:border-slate-700 dark:bg-slate-900/60 dark:text-slate-400">{isAr ? 'التصميم الجديد بمقاس A4 رأسي. الإجابات تُختار من زر التصدير بالأسفل.' : 'The new layout is fixed to A4 portrait. Answers are chosen with the export buttons below.'}</div>
          </div>
          <aside className="rounded-2xl border border-[#007472]/20/70 bg-[#007472]/70 p-4 dark:border-[#2AC3BB]/20 dark:bg-[#007472]/20">
            <h4 className="text-sm font-black text-slate-800 dark:text-slate-100">{isAr ? 'مساحة إجابة المقالي' : 'Essay answer space'}</h4>
            <p className="mt-1 text-xs font-bold leading-5 text-slate-500 dark:text-slate-400">{isAr ? 'الاسم يظهر فوق الخط، والمساحة أسفل السؤال للكتابة.' : 'The name appears above its line; this space is below each essay question.'}</p>
            <div className="mt-4 flex items-center gap-2"><input type="number" min={56} max={320} step={8} value={essayAnswerHeight} onChange={(event) => setEssayAnswerHeight(Math.min(320, Math.max(56, Number(event.target.value) || 56)))} className="w-20 rounded-xl border border-[#007472]/20 bg-white px-2 py-1.5 text-center text-sm font-black text-[#007472] dark:text-[#2AC3BB] outline-none dark:border-[#007472] dark:bg-slate-900 dark:text-[#007472] dark:text-[#2AC3BB]" /><span className="text-xs font-bold text-slate-500">pt</span></div>
            <input aria-label={isAr ? 'ارتفاع مساحة إجابة المقال' : 'Essay answer height'} type="range" min={56} max={320} step={8} value={essayAnswerHeight} onChange={(event) => setEssayAnswerHeight(Number(event.target.value))} className="mt-4 w-full accent-violet-600" />
            <div className="mt-2 flex justify-between text-xs font-bold text-slate-400"><span>56</span><span>120</span><span>320</span></div>
            <button type="button" onClick={() => setEssayAnswerHeight(120)} className="mt-4 w-full rounded-xl border border-slate-200 px-3 py-2 text-xs font-black text-slate-600 hover:bg-white dark:border-slate-700 dark:text-slate-300 dark:hover:bg-slate-800">{isAr ? 'إعادة الافتراضي' : 'Reset default'}</button>
          </aside>
        </div>
        <div className="flex flex-wrap gap-2 border-t border-slate-200/80 p-4 dark:border-slate-800/80">
          <button type="button" onClick={printQuiz} disabled={pdfBusy} aria-busy={pdfBusy} className="flex-1 disabled:cursor-wait disabled:opacity-60 rounded-2xl border border-[#007472]/20 bg-[#007472]/5 px-4 py-3 text-xs font-black text-[#007472] hover:bg-[#007472]/10 dark:border-[#2AC3BB]/30 dark:bg-[#007472]/20 dark:text-[#2AC3BB]">{pdfBusy ? <Loader2 className="me-1 inline h-4 w-4 animate-spin" /> : <Printer className="me-1 inline h-4 w-4" />}{isAr ? 'طباعة' : 'Print'}</button>
          <button type="button" onClick={() => downloadPdf('paper')} disabled={pdfBusy} aria-busy={pdfBusy} className="flex-1 disabled:cursor-wait disabled:opacity-60 rounded-2xl bg-gradient-to-r from-primary to-[#2AC3BB] px-4 py-3 text-xs font-black text-white shadow-lg shadow-primary/20"><Download className="me-1 inline h-4 w-4" />{isAr ? 'ورقة أسئلة' : 'Question paper'}</button>
          {!isGuestIdentity(currentUserId) && <button type="button" onClick={() => downloadPdf('answers')} disabled={pdfBusy} aria-busy={pdfBusy} className="flex-1 disabled:cursor-wait disabled:opacity-60 rounded-2xl bg-gradient-to-r from-violet-600 to-indigo-500 px-4 py-3 text-xs font-black text-white shadow-lg shadow-violet-600/20"><CheckCircle2 className="me-1 inline h-4 w-4" />{isAr ? 'نسخة بالإجابات' : 'Answer copy'}</button>}
        </div>
      </div>
    </div>,
    document.body,
  ) : null;

  if (view === 'list') {
    return (
      <>
      <ParallaxTiltCard
        idx={idx}
        onClick={handleCardClick}
        className={`glass-card ${quizFrameClass} hover:border-primary/45 dark:hover:border-primary/50 p-4 rounded-[20px] hover:shadow-[0_12px_24px_rgba(99,102,241,0.06)] hover:scale-[1.015] duration-300 flex flex-col md:flex-row md:items-center justify-between gap-4 overflow-hidden relative`}
      >
        <div className="absolute -inset-[1px] rounded-[20px] bg-gradient-to-r from-[#007472]/5 via-[#2AC3BB]/5 to-[#EE8361]/10 opacity-0 group-hover:opacity-100 transition-opacity duration-300 -z-10 pointer-events-none" />
        <div className="flex-1 flex flex-col md:flex-row md:items-center gap-4">
          {/* Left section: Rating & Category Badge */}
          <div className="flex md:flex-col items-center md:items-start gap-1.5 shrink-0 min-w-[120px]">
            {quiz.ratingsCount > 0 ? (
              <div className="flex items-center gap-1 text-xs text-[#EE8361] bg-[#EE8361]/10 dark:bg-[#EE8361]/15 px-2 py-0.5 rounded-lg font-bold border border-[#EE8361]/25">
                <Star className="w-3 h-3 fill-[#EE8361] text-[#EE8361]" />
                <span>{quiz.avgRating} ({quiz.ratingsCount})</span>
              </div>
            ) : (
              <span dir={isAr ? 'rtl' : 'ltr'} className="text-xs tracking-normal [word-spacing:0.15em] text-slate-400 bg-slate-50 dark:bg-slate-800/40 px-2 py-0.5 rounded-md font-bold">{t?.unrated || (isAr ? 'لم يقيّم' : 'Unrated')}</span>
            )}
            {quiz.category && (
              <span className="inline-flex items-center gap-1 text-xs font-extrabold text-[#007472] dark:text-[#2AC3BB] dark:text-[#007472] dark:text-[#2AC3BB] bg-[#007472]/10 dark:bg-[#2AC3BB]/10 px-2 py-0.5 rounded-lg">
                <Tag className="w-2.5 h-2.5" />
                {quiz.category}
              </span>
            )}
          </div>

          {/* Middle section: Title, description, creator name */}
          <div className="flex-1 space-y-1 text-right md:text-left" style={{ textAlign: isAr ? 'right' : 'left' }}>
            <h4 className="font-display font-black text-base text-slate-800 dark:text-slate-100 group-hover:text-primary transition-colors duration-200">
              {quiz.title}
            </h4>
            <BidiText as="p" className="text-start text-xs text-slate-500 dark:text-slate-400 leading-normal line-clamp-1">
              {quiz.description || (isAr ? 'لم يتم كتابة وصف.' : 'No description.')}
            </BidiText>
            <div className="flex flex-wrap items-center gap-1.5 text-xs text-slate-400 font-bold justify-end md:justify-start">
              <span>{t?.byCreator || (isAr ? 'بواسطة' : 'by')}</span>
              <span
                onClick={(e) => { e.stopPropagation(); onViewProfile && quiz.creatorId && onViewProfile(quiz.creatorId); }}
                className="cursor-pointer hover:underline"
              >
                <PremiumNameTag
                  name={quiz.creatorName}
                  isPremium={!!quiz.creatorBadgeTier && quiz.creatorBadgeTier !== 'none'}
                  badgeTier={quiz.creatorBadgeTier as any}
                  nameColor={quiz.creatorNameColor as any}
                  badgeColor={quiz.creatorBadgeColor as any}
                  badgeSize="sm"
                  className="font-black text-slate-500 dark:text-slate-300"
                />
              </span>
              <span>•</span>
              {canManageQuizAttempts ? quizAttemptsButton : (
                <span className="inline-flex items-center gap-1 text-slate-500 dark:text-slate-400 font-bold" aria-label={isAr ? `لُعب ${quiz.totalPlays || 0} مرة` : `Played ${quiz.totalPlays || 0} times`}><Users className="mr-0.5 inline h-3 w-3" />{t?.playedTimes?.replace('{count}', String(quiz.totalPlays || 0)) || (isAr ? `لُعب ${quiz.totalPlays || 0} مرة` : `Played ${quiz.totalPlays || 0} times`)}</span>
              )}
            </div>
          </div>
        </div>

        {/* Right section: Action Buttons */}
        <div className="flex items-center gap-2 shrink-0 justify-end mt-2 md:mt-0">
          <div data-card-action="export" className="relative flex items-center gap-1">
            <button
              onClick={(e) => {
                e.stopPropagation();
              setExportMenuOpen((open) => !open);
              }
            }
            className="p-1.5 w-8 h-8 flex items-center justify-center rounded-lg bg-[#007472] dark:bg-[#007472]/40 text-[#007472] dark:text-[#2AC3BB] dark:text-[#007472] dark:text-[#2AC3BB] hover:bg-[#007472] dark:hover:bg-[#007472]/60 transition-colors cursor-pointer border border-[#007472]/20/60 dark:border-[#007472]/50"
            title={isAr ? 'تحويل إلى PDF أو طباعة' : 'Export PDF or print'}
          >
            <Printer className="w-3.5 h-3.5" />
          </button>
          {exportMenuOpen && (
            <div ref={exportMenuRef} data-card-action="export" className="absolute end-0 bottom-full mb-2 z-[90] w-44 rounded-2xl border border-slate-200 bg-white p-1.5 shadow-2xl dark:border-slate-700 dark:bg-slate-900" dir={isAr ? 'rtl' : 'ltr'}>
              <button type="button" onClick={openQuizPreview} className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-xs font-black text-slate-700 hover:bg-[#007472]/5 dark:text-slate-200 dark:hover:bg-[#007472]/20"><Eye className="h-4 w-4 text-[#007472] dark:text-[#2AC3BB]" />{isAr ? 'معاينة الاختبار' : 'Preview quiz'}</button>
              <button type="button" onClick={openPdfSettings} className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-xs font-black text-slate-700 hover:bg-[#007472]/5 dark:text-slate-200 dark:hover:bg-[#007472]/20"><Download className="h-4 w-4 text-[#007472] dark:text-[#2AC3BB]" />{isAr ? 'تصدير PDF احترافي' : 'Export professional PDF'}</button>
              <button type="button" onClick={openPdfSettings} className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-xs font-black text-slate-700 hover:bg-[#007472]/5 dark:text-slate-200 dark:hover:bg-[#007472]/20"><Printer className="h-4 w-4 text-[#007472] dark:text-[#2AC3BB]" />{isAr ? 'طباعة' : 'Print'}</button>
            </div>
          )}
            <button
              onClick={(e) => {
                e.stopPropagation();
                onShareQuiz(quiz.id, quiz.title, quiz.description);
              }}
              className="p-1.5 w-8 h-8 flex items-center justify-center rounded-lg bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 hover:text-primary transition-colors cursor-pointer border border-slate-200/50 dark:border-slate-700"
            >
              <Share2 className="w-3.5 h-3.5" />
            </button>
            {canEdit && (
              <>
                {onEditQuiz && (
                  <button
                    type="button"
                    data-card-action="edit"
                    aria-label={isAr ? 'تعديل الاختبار' : 'Edit quiz'}
                    onClick={(e) => {
                      e.stopPropagation();
                      onEditQuiz(quiz);
                    }}
                    className="p-1.5 w-8 h-8 flex items-center justify-center rounded-lg bg-amber-50 dark:bg-amber-950/30 text-amber-600 hover:text-amber-700 transition-colors cursor-pointer border border-amber-200/40 dark:border-amber-800/30"
                  >
                    <svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" strokeWidth={1.5} stroke="currentColor" className="w-3.5 h-3.5">
                      <path strokeLinecap="round" strokeLinejoin="round" d="m16.862 4.487 1.687-1.688a1.875 1.875 0 1 1 2.652 2.652L10.582 16.07a4.5 4.5 0 0 1-1.897 1.13L6 18l.8-2.685a4.5 4.5 0 0 1 1.13-1.897l8.932-8.931Zm0 0L19.5 7.125M18 14v4.75A2.25 2.25 0 0 1 15.75 21H5.25A2.25 2.25 0 0 1 3 18.75V8.25A2.25 2.25 0 0 1 5.25 6H10" />
                    </svg>
                  </button>
                )}
                {onDeleteClick && (
                  <button
                    type="button"
                    data-card-action="delete"
                    aria-label={isAr ? 'حذف الاختبار' : 'Delete quiz'}
                    onClick={(e) => {
                      e.stopPropagation();
                      onDeleteClick(quiz.id);
                    }}
                    className="p-1.5 w-8 h-8 flex items-center justify-center rounded-lg bg-red-50 dark:bg-red-950/30 text-red-600 hover:text-red-700 transition-colors cursor-pointer border border-red-200/40 dark:border-red-800/30"
                  >
                    <Trash2 className="w-3.5 h-3.5" />
                  </button>
                )}
              </>
            )}
          </div>
          <button
            onClick={(e) => {
              e.stopPropagation();
              onStartQuiz(quiz.id);
            }}
            className="flex items-center justify-center gap-1.5 px-4.5 py-2 text-xs font-black text-[#14100c] bg-[#EE8361] hover:brightness-110 rounded-xl shadow-md shadow-[#EE8361]/25 hover:scale-103 transition-transform cursor-pointer"
          >
            <span>{t?.startPlayBtn || (isAr ? 'ابدأ اللعب' : 'Start Play')}</span>
            <Play className={`w-3 h-3 fill-white ${isAr ? '' : 'rotate-180'}`} />
          </button>
        </div>
      </ParallaxTiltCard>
      {attemptsPanel}
    {quizPreviewPanel}
    {pdfSettingsPanel}
      </>
    );
  }

  return (
    <>
    <ParallaxTiltCard
      idx={idx}
      onClick={handleCardClick}
      className={`uipro-clay-card ${quizFrameClass} rounded-[28px] duration-300 ease-out flex flex-col justify-between overflow-hidden group relative cursor-pointer`}
    >
      {/* Soft Specular Light Highlight on Hover */}
      <div className="absolute inset-0 bg-gradient-to-br from-[#007472]/15 via-[#2AC3BB]/10 to-[#EE8361]/15 opacity-0 group-hover:opacity-100 transition-opacity duration-400 pointer-events-none -z-10 rounded-[28px]"></div>

      {/* Inner Card Content Wrapper */}
      <div className="h-full w-full p-6 sm:p-7 flex flex-col justify-between z-10 relative">
        <div className="space-y-4" style={{ transform: 'translateZ(20px)', transformStyle: 'preserve-3d' }}>

        {/* Header: Badges & Rating */}
        <div className="flex items-center justify-between gap-3 flex-row-reverse" dir="ltr">
          <div className="flex items-center gap-1.5 flex-row-reverse flex-wrap">
            <span className="uipro-pill-badge bg-primary/10 text-primary dark:text-[#2AC3BB] border border-primary/20 dark:border-[#2AC3BB]/30 font-black">
              <Gem className="w-3.5 h-3.5 text-amber-500" />
              <span>{quizQuestionCount(quiz)} {t?.questionsCount || (isAr ? 'أسئلة' : 'Questions')}</span>
            </span>
            {quiz.category && (
              <span className="uipro-pill-badge text-[#005f5d] dark:text-[#2AC3BB] bg-teal-500/10 dark:bg-[#2AC3BB]/10 border border-teal-500/20 dark:border-[#2AC3BB]/30">
                <Tag className="w-3 h-3 text-[#007472] dark:text-[#2AC3BB]" />
                <span>{quiz.category}</span>
              </span>
            )}
          </div>

          {/* Rating Block */}
          {quiz.ratingsCount > 0 ? (
            <div className="uipro-pill-badge text-[#EE8361] bg-[#EE8361]/10 dark:bg-[#EE8361]/20 border border-[#EE8361]/30">
              <Star className="w-3 h-3 fill-[#EE8361] text-[#EE8361]" />
              <span>{quiz.avgRating} ({quiz.ratingsCount})</span>
            </div>
          ) : (
            <span dir={isAr ? 'rtl' : 'ltr'} className="uipro-pill-badge tracking-normal [word-spacing:0.15em] text-slate-400 bg-slate-100 dark:bg-slate-800/60 border border-slate-200/60 dark:border-slate-700/50">{t?.unrated || (isAr ? 'جديد' : 'New')}</span>
          )}
        </div>

        {/* Info */}
        <div className="space-y-2 block" style={{ textAlign: isAr ? 'right' : 'left' }}>
          <h4 className="font-display font-black text-lg text-slate-900 dark:text-slate-100 group-hover:text-primary transition-colors duration-200 leading-snug line-clamp-2 min-h-[3.5rem]">
            {quiz.title}
          </h4>
          <BidiText as="p" className="text-start text-xs text-slate-500 dark:text-slate-400 leading-relaxed line-clamp-2 min-h-8 font-medium">
            {quiz.description || (isAr ? 'اختبار تفاعلي مميز لقياس مهاراتك ومعارفك في هذا المجال.' : 'An interactive knowledge challenge to test your skills.')}
          </BidiText>

          {/* Elegant metadata line placed cleanly under description */}
          <div className="flex flex-wrap items-center gap-2 pt-2 text-xs text-slate-400 dark:text-slate-500 font-bold" dir={isAr ? 'rtl' : 'ltr'}>
            <span className="text-slate-400 font-medium">{t?.byCreator || (isAr ? 'بواسطة' : 'by')}</span>
            <span
              onClick={(e) => { e.stopPropagation(); onViewProfile && quiz.creatorId && onViewProfile(quiz.creatorId); }}
              className="cursor-pointer hover:underline hover:text-primary transition-all"
            >
              <PremiumNameTag
                name={quiz.creatorName}
                isPremium={!!quiz.creatorBadgeTier && quiz.creatorBadgeTier !== 'none'}
                badgeTier={quiz.creatorBadgeTier as any}
                nameColor={quiz.creatorNameColor as any}
                badgeColor={quiz.creatorBadgeColor as any}
                badgeSize="sm"
                className="font-black text-slate-700 dark:text-slate-300"
              />
            </span>
            <span className="text-slate-300 dark:text-slate-700 select-none">•</span>
            {canManageQuizAttempts ? quizAttemptsButton : (
              <span className="inline-flex items-center gap-1 text-slate-500 dark:text-slate-400 font-bold" aria-label={isAr ? `لُعب ${quiz.totalPlays || 0} مرة` : `Played ${quiz.totalPlays || 0} times`}><Users className="h-3.5 w-3.5" /><span>{t?.playedTimes?.replace('{count}', String(quiz.totalPlays || 0)) || (isAr ? `لُعب ${quiz.totalPlays || 0} مرة` : `Played ${quiz.totalPlays || 0} times`)}</span></span>
            )}
            {canManageQuizAttempts && questions.some(q => q.type === 'essay') && (
              <button
                type="button"
                data-card-action="grade-essays"
                onClick={(e) => {
                  e.stopPropagation();
                  setEssayReviewOpen(true);
                }}
                className="inline-flex min-h-11 items-center justify-center gap-1.5 rounded-xl border border-amber-500/30 bg-amber-500/10 hover:bg-amber-500/20 px-3 py-2 text-xs font-black text-amber-700 dark:text-amber-300 shadow-xs transition-all active:scale-95 cursor-pointer"
                title={isAr ? 'تصحيح الإجابات المقالية' : 'Grade essay answers'}
              >
                <PenTool className="w-3.5 h-3.5 text-amber-500" />
                <span>{isAr ? 'تصحيح المقالي' : 'Grade Essays'}</span>
              </button>
            )}
          </div>
        </div>

      </div>

      {/* Clean, spacious action footer */}
      <div
        className="relative border-t border-slate-100 dark:border-slate-800/80 pt-4 mt-5 flex flex-wrap items-center justify-between gap-x-2 gap-y-3 w-full"
        style={{ transform: 'translateZ(15px)' }}
      >
        <div className="flex items-center gap-1.5 shrink-0 flex-nowrap">
          {!isGuest && currentUserId && (
            <button
              onClick={toggleBookmark}
              aria-pressed={isSaved}
              className={`p-2 w-9 h-9 flex items-center justify-center rounded-xl transition-all cursor-pointer border hover:scale-105 ${
                isSaved
                  ? 'bg-[#EE8361]/15 text-[#EE8361] border-[#EE8361]/40 hover:bg-[#EE8361]/25'
                  : 'bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 hover:text-[#EE8361] hover:bg-slate-200/80 border-slate-200/60 dark:border-slate-700/60'
              }`}
              title={isSaved ? (isAr ? 'إزالة من المحفوظات' : 'Remove from bookmarks') : (isAr ? 'حفظ في المحفوظات' : 'Save to bookmarks')}
            >
              <Bookmark className={`w-4 h-4 ${isSaved ? 'fill-[#EE8361]' : ''}`} />
            </button>
          )}
          <button
            onClick={(e) => {
              e.stopPropagation();
              onShareQuiz(quiz.id, quiz.title, quiz.description);
            }}
            className="p-2 w-9 h-9 flex items-center justify-center rounded-xl bg-slate-100 dark:bg-slate-800 text-slate-600 hover:text-primary dark:text-slate-300 dark:hover:text-primary hover:scale-105 hover:bg-slate-200/80 transition-all cursor-pointer border border-slate-200/60 dark:border-slate-700/60"
            title={t?.shareTooltip || (isAr ? 'مشاركة' : 'Share')}
          >
            <Share2 className="w-4 h-4" />
          </button>

          {/* Admin/Creator Edit and Delete controls */}
          {canEdit && (
            <>
              {onEditQuiz && (
                <button
                  type="button"
                  data-card-action="edit"
                  aria-label={isAr ? 'تعديل الاختبار' : 'Edit quiz'}
                  onClick={(e) => {
                    e.stopPropagation();
                    onEditQuiz(quiz);
                  }}
                  className="p-2 w-9 h-9 flex items-center justify-center rounded-xl bg-amber-50 dark:bg-amber-950/30 text-amber-600 hover:text-amber-700 dark:text-amber-400 dark:hover:text-amber-300 hover:bg-amber-100/50 transition-all hover:scale-105 cursor-pointer border border-amber-200/40 dark:border-amber-800/30"
                  title={t?.editTooltip || (isAr ? 'تعديل' : 'Edit')}
                >
                  <svg xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24" strokeWidth={1.5} stroke="currentColor" className="w-4 h-4">
                    <path strokeLinecap="round" strokeLinejoin="round" d="m16.862 4.487 1.687-1.688a1.875 1.875 0 1 1 2.652 2.652L10.582 16.07a4.5 4.5 0 0 1-1.897 1.13L6 18l.8-2.685a4.5 4.5 0 0 1 1.13-1.897l8.932-8.931Zm0 0L19.5 7.125M18 14v4.75A2.25 2.25 0 0 1 15.75 21H5.25A2.25 2.25 0 0 1 3 18.75V8.25A2.25 2.25 0 0 1 5.25 6H10" />
                  </svg>
                </button>
              )}
              {onDeleteClick && (
                <button
                  type="button"
                  data-card-action="delete"
                  aria-label={isAr ? 'حذف الاختبار' : 'Delete quiz'}
                  onClick={(e) => {
                    e.stopPropagation();
                    onDeleteClick(quiz.id);
                  }}
                  className="p-2 w-9 h-9 flex items-center justify-center rounded-xl bg-red-50 dark:bg-red-950/30 text-red-600 hover:text-red-700 dark:text-red-400 dark:hover:text-red-350 hover:bg-red-100/50 transition-all hover:scale-105 cursor-pointer border border-red-200/40 dark:border-red-800/30"
                  title={t?.deleteTooltip || (isAr ? 'حذف' : 'Delete')}
                >
                  <Trash2 className="w-4 h-4" />
                </button>
              )}
            </>
          )}
        </div>

        <div data-card-action="export" className="relative flex items-center gap-1.5">
          <button
            onClick={(e) => {
              e.stopPropagation();
              setExportMenuOpen((open) => !open);
            }}
            className="flex shrink-0 whitespace-nowrap items-center justify-center gap-1.5 px-3 h-10 rounded-xl bg-slate-100 hover:bg-slate-200/80 dark:bg-white/10 dark:hover:bg-white/15 text-slate-800 dark:text-slate-100 font-bold text-xs transition-all hover:scale-102 cursor-pointer border border-slate-200/80 dark:border-white/10 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#007472] dark:focus-visible:outline-[#2AC3BB]"
            title={isAr ? 'تحويل إلى PDF أو طباعة' : 'Export PDF or print'}
          >
            <Printer className="w-4 h-4 text-[#007472] dark:text-[#2AC3BB]" />
            <span className="sm:hidden">PDF</span><span className="hidden sm:inline">{isAr ? 'PDF / طباعة' : 'PDF'}</span>
            <ChevronDown className="h-3.5 w-3.5 text-slate-400" />
          </button>
          {exportMenuOpen && (
            <div ref={exportMenuRef} data-card-action="export" className="absolute end-0 bottom-full mb-2 z-[90] w-48 rounded-2xl border border-slate-200/80 bg-white/95 p-1.5 shadow-2xl backdrop-blur-xl dark:border-slate-700 dark:bg-slate-900/95" dir={isAr ? 'rtl' : 'ltr'}>
              <button type="button" onClick={openQuizPreview} className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-xs font-black text-slate-700 dark:text-slate-200 hover:bg-primary/10 hover:text-primary transition-colors"><Eye className="h-4 w-4 text-primary" />{isAr ? 'معاينة الاختبار' : 'Preview quiz'}</button>
              <button type="button" onClick={openPdfSettings} className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-xs font-black text-slate-700 dark:text-slate-200 hover:bg-primary/10 hover:text-primary transition-colors"><Download className="h-4 w-4 text-primary" />{isAr ? 'تصدير PDF احترافي' : 'Export professional PDF'}</button>
              <button type="button" onClick={openPdfSettings} className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-xs font-black text-slate-700 dark:text-slate-200 hover:bg-primary/10 hover:text-primary transition-colors"><Printer className="h-4 w-4 text-primary" />{isAr ? 'طباعة' : 'Print'}</button>
            </div>
          )}
          <button
            type="button"
            data-card-action="preview"
            onClick={openQuizPreview}
            className="flex shrink-0 whitespace-nowrap items-center justify-center gap-1.5 px-3 h-10 rounded-xl border border-slate-200/80 bg-transparent hover:bg-slate-100/80 dark:border-white/15 dark:hover:bg-white/10 text-slate-700 dark:text-slate-100 font-bold text-xs transition-all cursor-pointer"
          >
            <Eye className="w-4 h-4" />
            <span>{isAr ? 'معاينة' : 'Preview'}</span>
          </button>
          <button
            onClick={(e) => {
              e.stopPropagation();
              onStartQuiz(quiz.id);
            }}
            className="uipro-btn-tactile group/play flex grow shrink-0 whitespace-nowrap items-center justify-center gap-2 px-5 h-10 rounded-xl bg-[#EE8361] hover:brightness-110 text-[#14100c] font-black text-xs shadow-md shadow-[#EE8361]/25 cursor-pointer relative overflow-hidden transition-all active:scale-95 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#EE8361]"
          >
            <span>{t?.startPlayBtn || (isAr ? 'ابدأ التحدي' : 'Start Play')}</span>
            <Play className={`w-3.5 h-3.5 fill-current ${isAr ? '' : 'rotate-180'} group-hover/play:scale-110 transition-transform`} />
          </button>
        </div>
      </div>
      </div>
    </ParallaxTiltCard>
    {attemptsPanel}
    {quizPreviewPanel}
    {pdfSettingsPanel}
    {essayReviewOpen && (
      <React.Suspense fallback={null}>
        <LazyEssayReviewModal
          isOpen={essayReviewOpen}
          onClose={() => setEssayReviewOpen(false)}
          quizId={quiz.id}
          quizTitle={quiz.title}
          lang={isAr ? 'ar' : 'en'}
          onGraded={refreshAttempts}
        />
      </React.Suspense>
    )}
    </>
  );
}
