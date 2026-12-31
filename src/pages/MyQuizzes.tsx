import { showAppMessage } from '../components/Toast';
import ArtClip from '../components/ArtClip';
import { artBg, themePosterUrl, themeVideoUrl } from '../lib/levelArt';
import React, { useState, useEffect } from 'react';
import { createPortal } from 'react-dom';
import gsap from 'gsap';
import { useGSAP } from '@gsap/react';
import { Quiz, QuizCompletion } from '../types';
import { BookOpen, Clock, Download, Edit3, Play, Printer, RefreshCw, Share2, Gem, Star, Users, X } from 'lucide-react';
import { EssayReviewModal } from '../components/EssayReviewModal';
import { PremiumNameTag } from '../components/PremiumNameTag';
import { getCompletionsByQuizId, getPendingEssayReviews, getQuizTakersUnique, getQuizQuestions } from '../lib/db';
import { quizQuestionCount } from '../lib/quizQuestionCount';
import { createQuizPdfBytes, downloadQuizPdfBytes, getQuizPdfFileName } from '../lib/quizPdf';
import { printQuizPdfPro, quizPdfProBranding } from '../lib/quizPdfPro';
import { QuizPdfExportDialog } from '../components/QuizPdfExportDialog';
import ShinyText from '../components/ShinyText';
import ElectricBorder from '../components/ElectricBorder';
import BidiText from '../components/BidiText';
import { QuizCardRow } from '../components/QuizCardRow';
import { QuizHoldDeleteButton } from '../components/QuizHoldDeleteButton';

interface MyQuizzesProps {
  quizzes: Quiz[];
  userId: string;
  lang: 'ar' | 'en';
  isAdmin?: boolean;
  onStartQuiz: (id: string) => void;
  onEditQuiz: (quiz: Quiz) => void;
  onDeleteQuiz: (id: string) => void;
  onShareQuiz: (id: string, title: string, desc?: string) => void;
  fetchQuizzesList: () => void;
  userEmail: string | null;
  isLoading?: boolean;
}

export function MyQuizzes({
  quizzes,
  userId,
  lang,
  onStartQuiz,
  onEditQuiz,
  onDeleteQuiz,
  onShareQuiz,
  fetchQuizzesList,
  isAdmin = false,
  isLoading = false,
}: MyQuizzesProps) {
  const isAr = lang === 'ar';
  // The library is personal for every account, including the super admin.
  const myQuizzes = quizzes.filter(q => q.creatorId === userId);
  // The card stays mounted while the React Bits row collapses, so the delete is
  // sent only after the card has left the page.
  const [collapsingId, setCollapsingId] = useState<string | null>(null);
  // Bumped to remount a row that has to come back (failed delete).
  const [rowVersions, setRowVersions] = useState<Record<string, number>>({});
  const myQuizIds = myQuizzes.map((quiz) => quiz.id).join('|');

  const restoreRow = (quizId: string) => {
    setRowVersions((prev) => ({ ...prev, [quizId]: (prev[quizId] || 0) + 1 }));
  };

  // The hold on the card is the confirmation, so this is where a delete starts:
  // the row collapses, and the quiz is removed once the collapse is over. A
  // second hold while a card is already leaving is ignored.
  const beginDelete = (quizId: string) => {
    setCollapsingId((current) => current ?? quizId);
  };

  // A confirmed delete collapses the card first and removes it after, so the
  // library never reloads under the reader. If the row collapsed but the quiz is
  // still in the library, the delete failed: put the card back.
  const handleRowCollapsed = (quizId: string) => {
    if (collapsingId !== quizId) return;
    onDeleteQuiz(quizId);
    window.setTimeout(() => {
      setCollapsingId((current) => (current === quizId ? null : current));
      restoreRow(quizId);
    }, 4000);
  };

  useEffect(() => {
    if (!collapsingId) return;
    if (!myQuizzes.some((quiz) => quiz.id === collapsingId)) setCollapsingId(null);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [collapsingId, myQuizIds]);
  const [pendingCount, setPendingCount] = useState<number>(0);
  const [essayModalOpen, setEssayModalOpen] = useState(false);
  const [attemptsQuiz, setAttemptsQuiz] = useState<Quiz | null>(null);
  const [attempts, setAttempts] = useState<QuizCompletion[]>([]);
  const [attemptsLoading, setAttemptsLoading] = useState(false);
  const [pdfDialogQuiz, setPdfDialogQuiz] = useState<Quiz | null>(null);
  const containerRef = React.useRef<HTMLDivElement>(null);

  const checkPendingReviews = async () => {
    try {
      const pending = await getPendingEssayReviews();
      setPendingCount(pending.length);
    } catch (_) {
      setPendingCount(0);
    }
  };

  useEffect(() => {
    checkPendingReviews();
  }, [userId, quizzes]);

  useEffect(() => {
    if (!attemptsQuiz) return;
    const previousOverflow = document.body.style.overflow;
    const previousDocumentOverflow = document.documentElement.style.overflow;
    document.body.style.overflow = 'hidden';
    document.documentElement.style.overflow = 'hidden';
    return () => {
      document.body.style.overflow = previousOverflow;
      document.documentElement.style.overflow = previousDocumentOverflow;
    };
  }, [attemptsQuiz]);

  // The library list carries the question count, not the questions themselves,
  // so an export or print loads them for that one quiz first.
  const withQuestions = async (quiz: Quiz): Promise<Quiz> => {
    if (quiz.questions && quiz.questions.length > 0) return quiz;
    try {
      return { ...quiz, questions: await getQuizQuestions(quiz.id) };
    } catch (error) {
      console.warn('Could not load quiz questions for export:', error);
      return quiz;
    }
  };

  const exportQuizPdfLegacy = async (quiz: Quiz) => {
    try {
      quiz = await withQuestions(quiz);
      const branding = {
        institutionName: quiz.creatorName || '',
        pdfTitle: quiz.title,
        pdfDescription: quiz.description || '',
        studentName: '',
        examDate: new Date().toLocaleDateString(isAr ? 'ar-EG-u-nu-latn' : 'en-US'),
        score: null,
        essayAnswerHeight: 120,
      };
      const bytes = await createQuizPdfBytes(quiz, branding);
      downloadQuizPdfBytes(bytes, getQuizPdfFileName(quiz, branding));
    } catch (error) {
      console.error('Quiz PDF export failed:', error);
      showAppMessage(isAr ? 'تعذر إنشاء ملف PDF حالياً. حاول مرة أخرى.' : 'Could not create the PDF right now. Please try again.');
    }
  };

  const printQuiz = async (quiz: Quiz) => {
    try {
      quiz = await withQuestions(quiz);
      const result = await printQuizPdfPro(quiz, { branding: quizPdfProBranding(quiz) });
      if (result === 'downloaded') {
        showAppMessage(isAr
          ? 'نزّلنا ورقة الأسئلة على جهازك. افتحها من التنزيلات ثم اختر طباعة.'
          : 'The question paper was saved to your device. Open it from Downloads, then print.');
      } else if (result === 'opened') {
        showAppMessage(isAr ? 'افتح الملف ثم اختر «مشاركة» ← «طباعة».' : 'Open the file, then choose Share → Print.');
      }
    } catch (error) {
      console.error('Quiz print failed:', error);
      showAppMessage(isAr ? 'تعذر تجهيز نسخة الطباعة حالياً. حاول مرة أخرى.' : 'Could not prepare the print copy right now. Please try again.');
    }
  };

  const openAttempts = async (quiz: Quiz) => {
    setAttemptsQuiz(quiz);
    setAttempts([]);
    setAttemptsLoading(true);
    try {
      const uniqueTakers = await getQuizTakersUnique(quiz.id);
      if (uniqueTakers?.length) {
        setAttempts(uniqueTakers);
      } else {
        setAttempts(await getCompletionsByQuizId(quiz.id));
      }
    } catch (error) {
      console.warn('Failed to load quiz solvers:', error);
      try {
        setAttempts(await getCompletionsByQuizId(quiz.id));
      } catch (_) {
        setAttempts([]);
      }
    } finally {
      setAttemptsLoading(false);
    }
  };

  useGSAP(() => {
    if (!containerRef.current) return;
    // Only cards that have not been on screen yet animate in, so deleting one
    // quiz does not replay the entrance over the whole library.
    const fresh = containerRef.current.querySelectorAll('.my-quiz-card-wrapper:not([data-entered])');
    if (fresh.length === 0) return;
    gsap.from(fresh, {
      opacity: 0,
      y: 16,
      duration: 0.45,
      stagger: 0.06,
      ease: 'power2.out',
      clearProps: 'all',
      onComplete: () => fresh.forEach((element) => element.setAttribute('data-entered', '')),
    });
  }, { scope: containerRef, dependencies: [myQuizzes.length] });

  return (
    <div ref={containerRef} dir={isAr ? 'rtl' : 'ltr'} className="max-w-6xl mx-auto space-y-8 animate-fade-in" style={{ textAlign: isAr ? 'right' : 'left' }}>
      <div data-guide="my-quizzes-head" className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div>
          <div className="flex items-center gap-2.5 mb-2">
            <div className="w-8 h-8 rounded-xl bg-primary/10 dark:bg-primary/20 text-primary flex items-center justify-center shrink-0">
              <BookOpen className="w-4 h-4" />
            </div>
            <h2 className="text-2xl font-black font-display text-slate-900 dark:text-[#FCF6EE] flex items-center gap-2">
              <span>{isAr ? 'اختباراتي الخاصة' : 'My Personal Quizzes'}</span>
            </h2>
            <span className="text-xs font-bold px-2.5 py-0.5 rounded-full bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 border border-slate-200 dark:border-slate-700">
              {isLoading && myQuizzes.length === 0 ? '…' : myQuizzes.length}
            </span>
          </div>
          <p className="text-xs text-slate-500 dark:text-slate-400 font-medium">
            {isAr ? 'إدارة وتحرير وحذف كافة الاختبارات العلمية التي قمت بتأليفها.' : 'Manage, edit, and inspect all quizzes authored by your account.'}
          </p>
        </div>

        <button
          onClick={fetchQuizzesList}
          className="uipro-btn-tactile flex items-center justify-center gap-2 text-xs text-primary bg-white dark:bg-slate-900 hover:bg-slate-100 dark:hover:bg-slate-800 px-4 py-2.5 rounded-xl border border-slate-200 dark:border-slate-800 font-black transition-all cursor-pointer shadow-xs self-end sm:self-auto"
        >
          <RefreshCw className="w-3.5 h-3.5" />
          <span>{isAr ? 'تحديث القائمة' : 'Refresh List'}</span>
        </button>
      </div>

      {pendingCount > 0 && (
        <div className="rounded-2xl border border-amber-500/25 bg-amber-500/5 dark:bg-amber-950/20 p-4 sm:p-5 flex flex-wrap items-center justify-between gap-4 shadow-xs animate-fade-in" dir={isAr ? 'rtl' : 'ltr'}>
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-xl bg-amber-500/15 text-amber-600 dark:text-amber-400 flex items-center justify-center shrink-0 text-xl font-bold border border-amber-500/20">

            </div>
            <div>
              <h3 className="font-bold text-sm text-slate-900 dark:text-white flex items-center gap-2">
                <span>{isAr ? 'يوجد إجابات مقالية بانتظار تصحيحك ومراجعتك' : 'Pending essay answers need your grading'}</span>
                <span className="rounded-full bg-amber-500/20 border border-amber-500/30 px-2 py-0.5 text-xs font-black text-amber-700 dark:text-amber-300">
                  {pendingCount}
                </span>
              </h3>
              <p className="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
                {isAr
                  ? 'قام بعض الطلاب بحل اختباراتك المقالية؛ قم بالاطلاع على إجاباتهم ورصد الدرجات والملاحظات.'
                  : 'Students have completed your essay quizzes. Review their answers and record scores & feedback.'}
              </p>
            </div>
          </div>
          <button
            type="button"
            onClick={() => setEssayModalOpen(true)}
            className="uipro-btn-tactile inline-flex items-center gap-2 rounded-xl bg-amber-500 hover:bg-amber-400 text-slate-950 px-4 py-2.5 text-xs font-black shadow-sm cursor-pointer active:scale-95 transition-all"
          >
            <Edit3 className="w-4 h-4 text-slate-950" />
            <span>{isAr ? 'مراجعة وتصحيح الإجابات الآن' : 'Review & Grade Essays Now'}</span>
          </button>
        </div>
      )}

      {isLoading && myQuizzes.length === 0 && (
        <div className="uipro-clay-card rounded-[32px] border border-slate-200 dark:border-slate-800 max-w-xl mx-auto p-8 space-y-4 animate-pulse" aria-busy="true" aria-live="polite">
          <div className="h-40 w-40 mx-auto rounded-3xl bg-slate-200/70 dark:bg-white/10" />
          <div className="h-5 w-56 mx-auto rounded-full bg-slate-200/70 dark:bg-white/10" />
          <div className="h-3 w-72 mx-auto rounded-full bg-slate-200/50 dark:bg-white/5" />
          <div className="h-11 w-52 mx-auto rounded-2xl bg-slate-200/60 dark:bg-white/10" />
          <p className="text-center text-xs font-bold text-slate-500 dark:text-slate-400">
            {isAr ? 'جارٍ تحميل اختباراتك...' : 'Loading your quizzes...'}
          </p>
        </div>
      )}

      {!isLoading && myQuizzes.length === 0 ? (
        <div className="uipro-clay-card text-center py-20 rounded-[32px] border-dashed border-2 border-slate-200 dark:border-slate-800 max-w-xl mx-auto flex flex-col items-center justify-center space-y-4 p-8">
          <ArtClip poster={themePosterUrl('create')} video={themeVideoUrl('create')} bg={artBg('create')} fade className="h-48 w-40" />

          <div className="space-y-1.5">
            <h3 className="text-lg font-black text-slate-800 dark:text-slate-100 font-display">
              {isAr ? 'لم تقم بإنشاء أي اختبار بعد' : 'You haven\'t created any quizzes yet'}
            </h3>
            <p className="text-xs text-slate-500 dark:text-slate-400 font-semibold max-w-xs leading-relaxed">
              {isAr ? 'ابدأ الآن بتأليف اختبار تفاعلي باستخدام كوزمو لتبدأ رحلتك العلمية!' : 'Author a smart quiz or prompt the AI companion right now to start your cosmic journey!'}
            </p>
          </div>
          <button
            type="button"
            onClick={() => { window.history.pushState(null, '', '/dashboard/create'); }}
            className="mt-2 inline-flex items-center gap-2 px-6 py-3 rounded-2xl bg-[#EE8361] hover:brightness-110 text-[#14100c] font-black text-xs transition-all duration-200 active:scale-95 shadow-md shadow-[#EE8361]/25 cursor-pointer focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#EE8361]"
          >
            <Gem className="w-4 h-4" />
            <span>{isAr ? 'أنشئ اختبارك الأول الآن' : 'Create your first quiz now'}</span>
          </button>
        </div>
      ) : (
        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-5 sm:gap-6">
          {myQuizzes.map((quiz, quizIndex) => {
            const questionsCount = quizQuestionCount(quiz) || 10;
            const plays = quiz.totalPlays || 0;
            const rating = quiz.avgRating ? quiz.avgRating.toFixed(1) : '5.0';
            const estMinutes = Math.max(3, Math.round(questionsCount * 0.7));

            const card = (
              <div
                className="my-quiz-card-wrapper group relative flex flex-col justify-between p-5 rounded-3xl bg-white/[0.6] dark:bg-slate-900/40 hover:bg-white/[0.9] dark:hover:bg-slate-900/70 border border-slate-200/80 dark:border-white/10 hover:border-sky-500/40 transition-all duration-300 shadow-sm hover:shadow-xl hover:-translate-y-1 text-start backdrop-blur-md"
              >
                <div>
                  <div className="flex items-center justify-between gap-2 mb-3">
                    <div dir={isAr ? 'rtl' : 'ltr'} className="flex items-center gap-1.5 flex-wrap">
                      <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 text-xs font-black border border-emerald-500/20">
                        <Users className="w-3 h-3" />
                        <span>{plays > 0 ? (isAr ? `${plays.toLocaleString('en-US')} حلاً` : `${plays} solved`) : (isAr ? 'جديد ' : 'New ')}</span>
                      </span>
                      <span className="inline-flex items-center gap-1 px-2 py-1 rounded-full bg-sky-500/10 text-sky-600 dark:text-sky-400 text-xs font-bold">
                        <span>{questionsCount} {isAr ? 'سؤالاً' : 'Q’s'}</span>
                      </span>
                      <span className="inline-flex items-center gap-1 px-2 py-1 rounded-full bg-amber-500/10 text-amber-600 dark:text-amber-400 text-xs font-bold">
                        <Star className="w-2.5 h-2.5 fill-current" />
                        <span>{rating}</span>
                      </span>
                    </div>

                    <div className="flex items-center gap-1 opacity-70 group-hover:opacity-100 transition-opacity">
                      <button type="button" onClick={() => onEditQuiz(quiz)} className="w-7 h-7 rounded-full flex items-center justify-center text-slate-400 hover:text-slate-900 dark:hover:text-white transition-colors cursor-pointer" title={isAr ? 'تعديل الاختبار' : 'Edit Quiz'}>
                        <Edit3 className="w-3.5 h-3.5" />
                      </button>
                      <button type="button" onClick={() => onShareQuiz(quiz.id, quiz.title, quiz.description)} className="w-7 h-7 rounded-full flex items-center justify-center text-slate-400 hover:text-slate-900 dark:hover:text-white transition-colors cursor-pointer" title={isAr ? 'مشاركة الاختبار' : 'Share Quiz'}>
                        <Share2 className="w-3.5 h-3.5" />
                      </button>
                    </div>
                  </div>

                  <h3 onClick={() => onStartQuiz(quiz.id)} className="font-display font-black text-base sm:text-lg text-slate-900 dark:text-white line-clamp-2 leading-snug group-hover:text-sky-500 dark:group-hover:text-sky-400 transition-colors cursor-pointer">
                    <BidiText className="text-start">{quiz.title}</BidiText>
                  </h3>
                  <BidiText as="p" className="mt-1.5 text-start text-xs text-slate-500 dark:text-slate-400 line-clamp-2 leading-relaxed font-medium">
                    {quiz.description || (isAr ? 'اختبار تفاعلي شيق لقياس مستواك المعرفي.' : 'Interactive comprehension quiz.')}
                  </BidiText>
                  <div className="flex items-center gap-1.5 text-xs text-slate-400 dark:text-slate-500 font-semibold mt-3">
                    <Clock className="w-3 h-3 text-sky-400" />
                    <span>{isAr ? `الزمن المقدر: ~${estMinutes} دقائق` : `Est. time: ~${estMinutes} mins`}</span>
                  </div>
                </div>

                  <div className="pt-3.5 mt-4 border-t border-slate-200/60 dark:border-white/10 space-y-3">
                  <div className="flex flex-wrap items-center gap-2" dir={isAr ? 'rtl' : 'ltr'}>
                    <button type="button" onClick={async () => setPdfDialogQuiz(await withQuestions(quiz))} className="inline-flex min-h-9 items-center gap-1.5 rounded-xl border border-[#007472]/20 bg-[#007472]/5 px-3 py-2 text-xs font-black text-[#007472] transition hover:bg-[#007472]/10 dark:border-[#2AC3BB]/30 dark:bg-[#007472]/20 dark:text-[#2AC3BB]" title={isAr ? 'تصدير الاختبار كملف PDF' : 'Export quiz as PDF'}>
                      <Download className="h-3.5 w-3.5" />
                      <span>{isAr ? 'PDF' : 'PDF'}</span>
                    </button>
                    <button type="button" onClick={() => printQuiz(quiz)} className="inline-flex min-h-9 items-center gap-1.5 rounded-xl border border-slate-200 bg-slate-50 px-3 py-2 text-xs font-black text-slate-700 transition hover:bg-slate-100 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-200" title={isAr ? 'طباعة الاختبار' : 'Print quiz'}>
                      <Printer className="h-3.5 w-3.5" />
                      <span>{isAr ? 'طباعة' : 'Print'}</span>
                    </button>
                    {isAdmin && <button type="button" onClick={() => openAttempts(quiz)} className="inline-flex min-h-9 items-center gap-1.5 rounded-xl border border-cyan-200 bg-cyan-50 px-3 py-2 text-xs font-black text-cyan-800 transition hover:bg-cyan-100 dark:border-cyan-800 dark:bg-cyan-950/40 dark:text-cyan-200" title={isAr ? 'مشاهدة من حلوا الاختبار' : 'View who solved the quiz'}>
                      <Users className="h-3.5 w-3.5" />
                      <span>{isAr ? 'من حلّه' : 'Solvers'}</span>
                      <span className="rounded-full bg-cyan-200/70 px-1.5 py-0.5 text-xs dark:bg-cyan-900/70">{plays}</span>
                    </button>}
                    {/* The delete is the hold: press and hold to confirm, release early to cancel. */}
                    <QuizHoldDeleteButton
                      lang={lang}
                      disabled={collapsingId === quiz.id}
                      onHold={() => beginDelete(quiz.id)}
                    />
                  </div>

                  <div className="flex items-center justify-between gap-3">
                  <div className="flex items-center gap-2 text-right max-w-[210px]">
                    <div className="relative w-9 h-9 rounded-full bg-gradient-to-tr from-[#007472] to-[#2AC3BB] text-white font-black text-xs flex items-center justify-center shrink-0 shadow-xs ring-2 ring-white/70 dark:ring-slate-800 overflow-hidden">
                      {quiz.creatorPhotoURL ? <img src={quiz.creatorPhotoURL} alt="" className="h-full w-full object-cover" loading="lazy" /> : (quiz.creatorName ? quiz.creatorName.charAt(0).toUpperCase() : 'Q')}
                    </div>
                    <div className="min-w-0 flex-1">
                      <PremiumNameTag
                        name={quiz.creatorName || (isAr ? 'QuizSpace AI' : 'QuizSpace')}
                        isPremium={!!quiz.creatorBadgeTier && quiz.creatorBadgeTier !== 'none'}
                        badgeTier={quiz.creatorBadgeTier as any}
                        nameColor={quiz.creatorNameColor as any}
                        badgeColor={quiz.creatorBadgeColor as any}
                        badgeSize="sm"
                        className="max-w-[160px] text-xs font-black"
                      />
                      <p className="text-xs text-slate-400 dark:text-slate-500 mt-0.5 truncate">
                        {isAr ? 'صانع الاختبار' : 'Quiz Creator'}
                      </p>
                    </div>
                  </div>

                  <button type="button" onClick={() => onStartQuiz(quiz.id)} className="min-h-[38px] px-4.5 rounded-full bg-[#EE8361] hover:brightness-110 text-[#14100c] font-black text-xs flex items-center gap-1.5 transition-all duration-200 active:scale-95 cursor-pointer shadow-md shadow-[#EE8361]/25">
                    <Play className="w-3 h-3 fill-current" />
                    <span>{isAr ? 'ابدأ الحل' : 'Start'}</span>
                  </button>
                  </div>
                </div>
              </div>
            );
            const cardNode = quizIndex === 0 ? (
              <ElectricBorder color="#22d3ee" glowColor="#8b5cf6" speed={0.7} chaos={0.08} spread={0.7} intensity={0.7} glow={0.8} borderRadius={24} theme={document.documentElement.classList.contains('dark') ? 'dark' : 'light'} interactive>
                {card}
              </ElectricBorder>
            ) : card;

            return (
              <QuizCardRow
                key={`${quiz.id}-${rowVersions[quiz.id] || 0}`}
                quizId={quiz.id}
                collapse={collapsingId === quiz.id}
                onCollapsed={handleRowCollapsed}
              >
                {cardNode}
              </QuizCardRow>
            );
          })}
        </div>
      )}

      {attemptsQuiz && typeof document !== 'undefined' && createPortal(
        <div className="fixed inset-0 z-[9999] flex items-center justify-center overflow-y-auto overscroll-contain bg-slate-950/70 px-3 py-4 backdrop-blur-md sm:px-4 sm:py-8" role="dialog" aria-modal="true" aria-labelledby="my-quiz-solvers-title" onClick={() => setAttemptsQuiz(null)}>
          <div className="flex w-full max-w-lg max-h-[min(86dvh,720px)] flex-col overflow-hidden rounded-3xl border border-cyan-200 bg-white shadow-2xl dark:border-cyan-900 dark:bg-slate-900" dir={isAr ? 'rtl' : 'ltr'} onClick={(event) => event.stopPropagation()}>
            <div className="flex items-center justify-between gap-3 border-b border-slate-200 p-5 dark:border-slate-800">
              <div>
                <h3 id="my-quiz-solvers-title" className="flex items-center gap-2 text-base font-black text-slate-900 dark:text-white"><Users className="h-5 w-5 text-cyan-500" />{isAr ? 'من حلّوا الاختبار' : 'Quiz solvers'}</h3>
                <p className="mt-1 max-w-xs truncate text-xs font-bold text-slate-500 dark:text-slate-400">{attemptsQuiz.title}</p>
              </div>
              <button type="button" onClick={() => setAttemptsQuiz(null)} className="rounded-xl p-2 text-slate-500 transition hover:bg-slate-100 dark:hover:bg-slate-800" aria-label={isAr ? 'إغلاق' : 'Close'}><X className="h-5 w-5" /></button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain p-5">
              {attemptsLoading ? (
                <p className="py-10 text-center text-sm font-bold text-slate-500">{isAr ? 'جاري تحميل النتائج...' : 'Loading results...'}</p>
              ) : attempts.length === 0 ? (
                <p className="py-10 text-center text-sm font-bold text-slate-500">{isAr ? 'لم يحل أحد هذا الاختبار بعد.' : 'No completed attempts yet.'}</p>
              ) : (
                <div className="space-y-2">
                  {attempts.map((attempt, index) => (
                    <div key={attempt.id || `${attempt.takerId || 'solver'}-${index}`} className="flex items-center justify-between gap-3 rounded-2xl border border-slate-200 bg-slate-50 p-3 dark:border-slate-800 dark:bg-slate-950/40">
                      <div className="min-w-0">
                        <p className="truncate text-sm font-black text-slate-900 dark:text-white">{attempt.takerName || (isAr ? 'طالب' : 'Student')}</p>
                        <p className="mt-0.5 text-xs text-slate-500 dark:text-slate-400">{attempt.createdAt ? new Date(attempt.createdAt).toLocaleString(isAr ? 'ar-EG-u-nu-latn' : 'en-US') : ''}</p>
                      </div>
                      <span className="shrink-0 rounded-xl bg-cyan-100 px-2.5 py-1 text-xs font-black text-cyan-800 dark:bg-cyan-950/60 dark:text-cyan-200"><span dir="ltr">{attempt.score} / {attempt.totalQuestions}</span></span>
                    </div>
                  ))}
                </div>
              )}
            </div>
          </div>
        </div>,
        document.body,
      )}

      {pdfDialogQuiz && (
        <QuizPdfExportDialog
          open
          quiz={pdfDialogQuiz}
          isAr={isAr}
          branding={quizPdfProBranding(pdfDialogQuiz)}
          onClose={() => setPdfDialogQuiz(null)}
          onLegacyExport={() => exportQuizPdfLegacy(pdfDialogQuiz)}
        />
      )}

      <EssayReviewModal
        isOpen={essayModalOpen}
        onClose={() => setEssayModalOpen(false)}
        lang={lang}
        onGraded={() => {
          checkPendingReviews();
          fetchQuizzesList();
        }}
      />
    </div>
  );
}
