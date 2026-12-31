import { optionLabel } from '../lib/optionLabel';
import { showAppMessage } from './Toast';
/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import React from 'react';
import CosmicLoader from "./CosmicLoader";
import { Quiz, Question, QuizCompletion } from '../types';
import { CheckCircle2, XCircle, ArrowLeft, ArrowRight, Star, RefreshCw, FileText, Share2, BadgeCheck, Printer, Heart, Download, Clock, Loader2, ThumbsUp, ThumbsDown, Gem, Lock, LayoutGrid, X, Maximize2, Minimize2, BookOpen } from 'lucide-react';
import StoryCardModal from './StoryCardModal';
import { describeScoreClaim } from '../lib/scoreClaim';
import FlashcardsModal, { type FlashcardsServerAnswer } from './FlashcardsModal';
import { getQuizById, submitQuizAttempt, submitGuestQuizAttempt, getQuizAnswerReview, getGuestQuizAnswerReview, getCompletionsByQuizId, updateCompletionReview, updateGuestQuizAttemptReview, rateQuestion, getUserRatedQuestions, getBestScoreByQuizId, getUserDailyQuizSlot, planNameToDailyQuizTier, savePdfExport, upsertQuizErrorBankItem, createCommunityPost } from '../lib/db';
import { supabase } from '../lib/supabaseClient';
import { prefetchQuizOfflinePack, loadCachedQuiz } from '../lib/quizOfflinePack';
import { explainQuestionWithAI } from '../services/openrouterService';
import { gradeEssayWithAI } from '../services/aiWorkerClient';
import { getApiUrl } from '../lib/origin';
import { isGuestIdentity } from '../lib/guestIdentity';
import { fetchWithAuth } from '../lib/authFetch';
import { pushNotificationsManager } from '../lib/pushNotifications';
import confetti from 'canvas-confetti';
import { playNotificationSound } from '../lib/sound';
import QuizDetailedReport from './QuizDetailedReport';
import QuizCountdownTimer from './QuizCountdownTimer';
import EssayGradingStatus from './EssayGradingStatus';
import { playChimeSound } from '../lib/chime';
import { createQuizPdfBytes, downloadQuizPdfBytes, getQuizPdfFileName } from '../lib/quizPdf';
import { printQuizPdfPro, quizPdfProBranding, type QuizPdfVariant } from '../lib/quizPdfPro';
import { QuizPdfExportDialog } from './QuizPdfExportDialog';
import QuestionMedia from './QuestionMedia';
import QuizResultConfetti from './QuizResultConfetti';
import { isPassingQuizResult, quizResultCelebrationKey, releaseQuizResultCelebration } from '../lib/quizResultCelebration';
import { quizResultHeadline } from '../lib/quizResultHeading';
import { CosmoMascot } from './mascot/CosmoMascot';
import { QuizCompanion, useAnswerCompanion, type CompanionOutcome } from './mascot/QuizCompanion';
import { QuizCompanionRail, QuizProgressRail } from './QuizDesktopRails';
import BidiText from './BidiText';

import { translations } from '../lib/i18n';
import { CountUp, ShinyText } from './reactbits';

function replaceOklchColors(value: string): string {
  if (typeof value !== 'string' || !value.includes('oklch')) {
    return value;
  }

  const oklchGlobalRegex = /oklch\(\s*([\d.]+)(\%?)(?:\s+|\s*,\s*)([\d.]+)(?:\s+|\s*,\s*)([\d.]+)(?:\s*[\/,\s]\s*([\d.]+)(\%?))?\s*\)/gi;

  return value.replace(oklchGlobalRegex, (match, p1, p2, p3, p4, p5, p6) => {
    let L = parseFloat(p1);
    if (p2 === '%') L /= 100;
    const C = parseFloat(p3);
    const H = parseFloat(p4);

    let alpha: number | undefined;
    if (p5) {
      alpha = parseFloat(p5);
      if (p6 === '%') alpha /= 100;
    }

    const hRad = (H * Math.PI) / 180;
    const a = C * Math.cos(hRad);
    const b = C * Math.sin(hRad);

    const l_ = L + 0.3963377774 * a + 0.2158037573 * b;
    const m_ = L - 0.1055613458 * a - 0.0638541728 * b;
    const s_ = L - 0.0894841775 * a - 1.2914855480 * b;

    const l = Math.max(0, l_ * l_ * l_);
    const m = Math.max(0, m_ * m_ * m_);
    const s = Math.max(0, s_ * s_ * s_);

    let rL = +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    let gL = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    let bL = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;

    const f = (c: number) => {
      if (c <= 0.0031308) return 12.92 * c;
      return 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
    };

    const r = Math.max(0, Math.min(255, Math.round(f(rL) * 255)));
    const g = Math.max(0, Math.min(255, Math.round(f(gL) * 255)));
    const b_ = Math.max(0, Math.min(255, Math.round(f(bL) * 255)));

    if (alpha !== undefined) {
      return `rgba(${r}, ${g}, ${b_}, ${alpha})`;
    }
    return `rgb(${r}, ${g}, ${b_})`;
  });
}

interface QuizResolverProps {
  quizId: string;
  userId: string;
  userName: string;
  onGoHome: () => void;
  onShareQuiz?: (quizId: string, quizTitle: string, quizDescription?: string) => void;
  lang?: 'ar' | 'en';
  onQuizLockChange?: (isLocked: boolean) => void;
  userPlan?: 'Free' | 'Silver' | 'Gold' | 'Diamond';
  planName?: string;
  isPremium?: boolean;
}

/**
 * A line of English inside an Arabic page takes the paragraph direction with it, which
 * pushes its question mark or full stop to the front ("?What is ..."). Each question and
 * option therefore follows the script it is written in.
 */
function textDir(value: string | undefined | null): 'rtl' | 'ltr' {
  const text = value || '';
  const latin = (text.match(/[A-Za-z]/g) || []).length;
  const arabic = (text.match(/[\u0600-\u06FF]/g) || []).length;
  return latin > arabic ? 'ltr' : 'rtl';
}

export default function QuizResolver({
  quizId,
  userId,
  userName,
  onGoHome,
  onShareQuiz,
  lang = 'ar',
  onQuizLockChange,
  userPlan = 'Free',
  planName,
  isPremium
}: QuizResolverProps) {
  const t = translations[lang];
  const isAr = lang === 'ar';
  const appBaseUrl = (import.meta.env.BASE_URL || '/').replace(/\/?$/, '/');
  // Cosmo is paid: Free users must be blocked in both the UI and the request flow.
  // Silver includes the personal AI assistant in the billing catalog.
  const hasCosmoAccess = Boolean(isPremium) || userPlan === 'Silver' || userPlan === 'Gold' || userPlan === 'Diamond';
  const isGuest = isGuestIdentity(userId);
  const [quiz, setQuiz] = React.useState<Quiz | null>(null);
  const [isLoading, setIsLoading] = React.useState(true);
  const [error, setError] = React.useState<string | null>(null);

  // Always start from the top of the screen when a quiz is opened
  React.useEffect(() => {
    window.scrollTo({ top: 0, behavior: 'instant' });
    onQuizLockChange?.(true);
    return () => {
      onQuizLockChange?.(false);
    };
  }, [quizId, onQuizLockChange]);

  React.useEffect(() => {
    packQuestionsRef.current = null;
    packPromiseRef.current = null;
  }, [quizId]);

  React.useEffect(() => {
    if (!quiz?.id || String(quiz.id).startsWith('daily-')) return;
    if (packPromiseRef.current) return;
    const cached = loadCachedQuiz(quiz.id);
    if (cached?.questions?.some((q: any) => Number.isInteger(q?.correctIndex) && q.correctIndex >= 0)) {
      packQuestionsRef.current = cached.questions;
    }
    packPromiseRef.current = prefetchQuizOfflinePack(quiz).then((merged) => {
      const questions = merged?.questions ?? packQuestionsRef.current;
      if (questions) packQuestionsRef.current = questions;
      return questions ?? null;
    }).catch(() => packQuestionsRef.current);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [quiz?.id]);

  // Solving states
  const [currentIdx, setCurrentIdx] = React.useState(0);
  const [selectedIdx, setSelectedIdx] = React.useState<number | null>(null);
  const [isAnswersFrozen, setIsAnswersFrozen] = React.useState(false);
  // وقت ما المستخدم اختار، بالساعة الحقيقية، لكل سؤال. كوزمو بيوقف عليه،
  // والتحليل بياخد وقته منه — التوقيت مللي ثانية حقيقية مش عدد فريمات.
  const pickedAtRef = React.useRef<Record<number, number>>({});
  // All answers arrive once at quiz entry in the verification pack;
  // taps are judged locally and instantly, no per-question server wait
  // (Youssef, Dec 28). Server re-grades the stored attempt.
  const packQuestionsRef = React.useRef<any[] | null>(null);
  const packPromiseRef = React.useRef<Promise<any[] | null> | null>(null);
  // The verdict for a tap comes from the server, not from a key in the payload:
  // the answer key stays in the private table and check_quiz_answer says right
  // or wrong. A failed check still shows the pick, with an honest state, rather
  // than freezing the question.
  const [answerVerdicts, setAnswerVerdicts] = React.useState<Record<number, {
    correct: boolean;
    correctIndex: number | null;
    // The answer and its explanation travel with the verdict, so the reveal is
    // painted in the same frame as "wrong" instead of waiting on a second load.
    correctAnswer: string | null;
    explanation: string | null;
    pending: boolean;
    failed: boolean;
  }>>({});
  // After an attempt is stored, revealPrivateAnswerReview rehydrates the quiz's
  // questions from the server's own review payload (get_quiz_answer_review /
  // get_guest_quiz_answer_review), so this map is the server's answer, not the
  // one the quiz payload used to carry.
  const reviewAnswerKey = React.useMemo(() => {
    const map: Record<string, number> = {};
    // The quiz can be null for the whole first render (the fetch has not landed yet), and
    // a missing payload must never reach a render path as a crash.
    const questions = quiz?.questions;
    if (!Array.isArray(questions)) return map;
    for (const question of questions) {
      if (question?.id && Number.isInteger(question.correctIndex) && question.correctIndex >= 0) {
        map[question.id] = question.correctIndex;
      }
    }
    return map;
  }, [quiz?.questions]);
  const [userAnswers, setUserAnswers] = React.useState<number[]>([]);
  // The answers the server revealed for this attempt, keyed by question id. Flashcards
  // read the back of a card from here and nowhere else: the quiz payload carries no key
  // once it is served keyless, so a payload read would either show nothing or reopen the
  // key one card at a time.
  const [serverReviewAnswers, setServerReviewAnswers] = React.useState<Record<string, FlashcardsServerAnswer>>({});
  // Whether a pick was right, asked in this order: the server verdict, then the
  // answer in the payload. A guest's payload carries no answer once the quiz is
  // served without one, so the verdict is the only thing that knows there.
  // null means "cannot tell", and the review screens show that as neither.
  const answerCorrectness = React.useCallback((index: number): boolean | null => {
    const verdict = answerVerdicts[index];
    if (verdict && !verdict.pending && !verdict.failed) return verdict.correct;
    const question = quiz?.questions[index];
    if (!question || question.type === 'essay') return null;
    if (!Number.isInteger(question.correctIndex) || question.correctIndex < 0) return null;
    const selected = userAnswers[index];
    if (typeof selected !== 'number' || selected < 0) return null;
    return selected === question.correctIndex;
  }, [answerVerdicts, quiz, userAnswers]);
  const [essayAnswers, setEssayAnswers] = React.useState<string[]>([]);
  const [essayAnswerText, setEssayAnswerText] = React.useState('');
  const [essayAssessed, setEssayAssessed] = React.useState<boolean | null>(null);
  const [essayAssessments, setEssayAssessments] = React.useState<Record<number, boolean>>({});
  const [essayGrading, setEssayGrading] = React.useState<Record<number, boolean>>({});
  const [essayGradingErrors, setEssayGradingErrors] = React.useState<Record<number, string>>({});
  const [score, setScore] = React.useState(0);
  // Standard quizzes are graded by the server because the answer key is private.
  // Keep that authoritative value separate from the local draft score so the
  // completed screen never shows the initial 0 while the save is in flight.
  const [authoritativeScore, setAuthoritativeScore] = React.useState<number | null>(null);
  // A restored completed session with no answers cannot be submitted; the screen says so
  // instead of waiting for a server grade that will never arrive.
  const [attemptHasNoAnswers, setAttemptHasNoAnswers] = React.useState(false);
  const [isDailyResultVerified, setIsDailyResultVerified] = React.useState(false);
  const [isQuizCompleted, setIsQuizCompleted] = React.useState(false);
  const [hasShaken, setHasShaken] = React.useState(false);

  // Timer states
  const [timeLeft, setTimeLeft] = React.useState<number>(0);
  const [isTimeOut, setIsTimeOut] = React.useState(false);

  // Review states
  const [isGeneratingPdf, setIsGeneratingPdf] = React.useState(false);
  const [pdfDialogOpen, setPdfDialogOpen] = React.useState(false);
  const [takerName, setTakerName] = React.useState(userName || '');
  const [rating, setRating] = React.useState<number>(5);
  const [feedback, setFeedback] = React.useState('');
  const [isSubmittingReview, setIsSubmittingReview] = React.useState(false);
  const [isReviewSubmitted, setIsReviewSubmitted] = React.useState(false);
  const [isReviewMode, setIsReviewMode] = React.useState(false);

  // Zen Mode & Story Card & Flashcards states
  const [isZenMode, setIsZenMode] = React.useState<boolean>(false);
  const [isStoryModalOpen, setIsStoryModalOpen] = React.useState<boolean>(false);
  const [isFlashcardsOpen, setIsFlashcardsOpen] = React.useState<boolean>(false);

  // Forced rating states
  const [savedCompletionId, setSavedCompletionId] = React.useState<string | null>(null);
  const [selectedRating, setSelectedRating] = React.useState<number>(0);
  const [feedbackText, setFeedbackText] = React.useState<string>('');
  const [hasRatedQuiz, setHasRatedQuiz] = React.useState(false);
  const [saveError, setSaveError] = React.useState<string | null>(null);
  // A completed attempt that the server did not record used to fail silently: the score was on
  // screen, nothing was saved, and there was no way to try again. This drives that banner.
  const [attemptSaveError, setAttemptSaveError] = React.useState<string | null>(null);
  const [isSharedToCommunity, setIsSharedToCommunity] = React.useState(false);
  const [isSharingCommunity, setIsSharingCommunity] = React.useState(false);
  const attemptKeyRef = React.useRef<string>('');
  const autoSaveStartedRef = React.useRef<string | null>(null);
  // The result save starts as soon as the final answer is submitted. Keep the
  // in-flight promise so a fast tap on "Submit & Finish" waits for that same
  // write instead of racing a second request against it.
  const autoSavePromiseRef = React.useRef<Promise<string | null> | null>(null);
  const createAttemptKey = React.useCallback(() => {
    if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') return crypto.randomUUID();
    return `attempt-${Date.now()}-${Math.random().toString(36).slice(2, 14)}`;
  }, []);
  React.useEffect(() => {
    attemptKeyRef.current = createAttemptKey();
    autoSaveStartedRef.current = null;
    autoSavePromiseRef.current = null;
    setAttemptHasNoAnswers(false);
    setServerReviewAnswers({});
  }, [quizId, createAttemptKey]);
  const isDailyQuiz = quizId.startsWith('daily-');

  // The answer sheet for this paper is warmed on the server as soon as the paper
  // opens: the whole key set is read once and cached there, so the first tap is
  // already a cache hit and the next member who opens the same paper finds it
  // ready instead of making the database build it again. Nothing about the
  // answers comes back to this page - the warm-up returns a count.
  React.useEffect(() => {
    if (!quizId || isDailyQuiz) return;
    let active = true;
    void supabase.rpc('prime_quiz_answers', { p_quiz_id: quizId }).then(({ error }) => {
      if (active && error) console.debug('Answer sheet warm-up skipped:', error.message);
    });
    return () => { active = false; };
  }, [quizId, isDailyQuiz]);

  const applyDailyServerResult = React.useCallback((row: any) => {
    if (!isDailyQuiz || !quiz || !Array.isArray(row?.correct_answers)
      || row.correct_answers.length !== quiz.questions.length) return false;
    const answerById = new Map<string, any>(
      row.correct_answers.map((answer: any) => [String(answer.question_id), answer]),
    );
    setQuiz((current) => current ? ({
      ...current,
      questions: current.questions.map((question) => {
        const serverAnswer = answerById.get(question.id);
        if (!serverAnswer || !Number.isInteger(Number(serverAnswer.correct_index))) return question;
        return {
          ...question,
          correctIndex: Number(serverAnswer.correct_index),
          explanation: lang === 'en'
            ? String(serverAnswer.explanation_en || '')
            : String(serverAnswer.explanation_ar || ''),
        };
      }),
    }) : current);
    const verifiedScore = Number(row.score);
    setScore(Number.isFinite(verifiedScore) ? verifiedScore : 0);
    setAuthoritativeScore(Number.isFinite(verifiedScore) ? verifiedScore : 0);
    setIsDailyResultVerified(true);
    setServerReviewAnswers((previous) => {
      const next = { ...previous };
      row.correct_answers.forEach((answer: any) => {
        const questionId = String(answer?.question_id ?? '');
        if (!questionId) return;
        next[questionId] = {
          ...(answer.correct_index !== null && answer.correct_index !== undefined && Number.isInteger(Number(answer.correct_index))
            ? { correctIndex: Number(answer.correct_index) }
            : {}),
          ...(answer.correct_answer ? { correctAnswer: String(answer.correct_answer) } : {}),
          explanation: lang === 'en'
            ? String(answer.explanation_en || '')
            : String(answer.explanation_ar || ''),
        };
      });
      return next;
    });
    return true;
  }, [isDailyQuiz, lang, quiz]);

  const revealPrivateAnswerReview = async (completionId: string, authoritativeScore?: number) => {
    if (!quiz || isDailyQuiz || !completionId) return;
    try {
      const review = isGuest
        ? await getGuestQuizAnswerReview(quizId, completionId, attemptKeyRef.current)
        : await getQuizAnswerReview(quizId, completionId);
      const answers = Array.isArray(review?.answers) ? review.answers : [];
      const answerById = new Map<string, any>(
        answers.map((answer: any) => [String(answer.question_id), answer]),
      );
      // Flashcards take their answer from this map, not from the quiz payload.
      setServerReviewAnswers((previous) => {
        const next = { ...previous };
        answers.forEach((answer: any) => {
          const questionId = String(answer?.question_id ?? '');
          if (!questionId) return;
          next[questionId] = {
            ...(answer.correct_index !== null && answer.correct_index !== undefined && Number.isInteger(Number(answer.correct_index))
              ? { correctIndex: Number(answer.correct_index) }
              : {}),
            ...(answer.correct_answer ? { correctAnswer: String(answer.correct_answer) } : {}),
            ...(answer.explanation ? { explanation: String(answer.explanation) } : {}),
          };
        });
        return next;
      });
      // A written answer belongs to the attempt, not to this tab. Keep whatever
      // was typed here and fill every empty slot from what the server stored, so
      // a restored attempt shows the answer instead of "no answer recorded".
      const storedEssays = review?.essayAnswers || {};
      if (Object.keys(storedEssays).length > 0) {
        setEssayAnswers((previous) => {
          const next = Array.from({ length: quiz.questions.length }, (_, index) => previous[index] || '');
          let changed = false;
          Object.entries(storedEssays).forEach(([key, text]) => {
            const index = Number(key);
            if (!Number.isInteger(index) || index < 0 || index >= next.length) return;
            if (next[index].trim()) return;
            next[index] = text;
            changed = true;
          });
          return changed ? next : previous;
        });
      }
      setQuiz((current) => current ? ({
        ...current,
        questions: current.questions.map((question) => {
          const answer = answerById.get(question.id);
          if (!answer) return question;
          return {
            ...question,
            ...(answer.correct_index !== null && answer.correct_index !== undefined && Number.isInteger(Number(answer.correct_index))
              ? { correctIndex: Number(answer.correct_index) }
              : {}),
            ...(answer.correct_answer ? { correctAnswer: String(answer.correct_answer) } : {}),
            ...(answer.explanation ? { explanation: String(answer.explanation) } : {}),
          };
        }),
      }) : current);
      if (Number.isFinite(Number(authoritativeScore))) {
        const verifiedScore = Number(authoritativeScore);
        setScore(verifiedScore);
        setAuthoritativeScore(verifiedScore);
      }
    } catch (error) {
      // The attempt score is already persisted server-side. A temporary review
      // endpoint failure must not invalidate or resubmit the completion.
      console.warn('Private answer review could not be loaded:', error);
    }
  };

  // Question ratings states
  const [questionRatings, setQuestionRatings] = React.useState<Record<string, 'like' | 'dislike'>>({});
  const [questionRatingErrors, setQuestionRatingErrors] = React.useState<Record<string, string>>({});

  // Flashcards state
  const [isFlashcardMode, setIsFlashcardMode] = React.useState(false);
  const [currentFlashcardIdx, setCurrentFlashcardIdx] = React.useState(0);
  const [isFlipped, setIsFlipped] = React.useState(false);
  const [aiFlashcardExplanations, setAiFlashcardExplanations] = React.useState<Record<string, string>>({});
  const [aiFlashcardLoading, setAiFlashcardLoading] = React.useState<Record<string, boolean>>({});
  const [isQuestionsOverviewOpen, setIsQuestionsOverviewOpen] = React.useState(false);

  // Keep the overview sheet centered while allowing only the sheet itself to scroll.
  // Without locking the document, mobile browsers scroll the quiz page behind it
  // when the question-list button is pressed, making the centered sheet appear to jump.
  React.useEffect(() => {
    if (!isQuestionsOverviewOpen) return;

    const previousBodyOverflow = document.body.style.overflow;
    const previousBodyOverscrollBehavior = document.body.style.overscrollBehavior;
    const previousHtmlOverflow = document.documentElement.style.overflow;
    const previousHtmlOverscrollBehavior = document.documentElement.style.overscrollBehavior;

    document.body.style.overflow = 'hidden';
    document.body.style.overscrollBehavior = 'none';
    document.documentElement.style.overflow = 'hidden';
    document.documentElement.style.overscrollBehavior = 'none';

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setIsQuestionsOverviewOpen(false);
    };
    window.addEventListener('keydown', handleKeyDown);

    return () => {
      document.body.style.overflow = previousBodyOverflow;
      document.body.style.overscrollBehavior = previousBodyOverscrollBehavior;
      document.documentElement.style.overflow = previousHtmlOverflow;
      document.documentElement.style.overscrollBehavior = previousHtmlOverscrollBehavior;
      window.removeEventListener('keydown', handleKeyDown);
    };
  }, [isQuestionsOverviewOpen]);

  const handleFetchAiFlashcardExplanation = async (qId: string, q: Question) => {
    if (isDailyQuiz && !isDailyResultVerified) {
      setAiFlashcardExplanations(prev => ({
        ...prev,
        [qId]: isAr ? 'سيظهر الشرح بعد اعتماد إجابتك من الخادم.' : 'The explanation will be available after the server verifies your answers.',
      }));
      return;
    }
    if (!hasCosmoAccess) {
      setAiFlashcardExplanations(prev => ({
        ...prev,
        [qId]: isAr ? 'ميزة الشرح المتقدم مع كوزمو متاحة للمشتركين فقط. قم بالترقية من صفحة الباقات.' : 'Cosmo explanations are available to paid members only. Upgrade from the plans page.',
      }));
      return;
    }
    if (aiFlashcardLoading[qId]) return;
    setAiFlashcardLoading(prev => ({ ...prev, [qId]: true }));
    try {
      const questionIndex = quiz ? quiz.questions.findIndex((item) => item.id === qId) : -1;
      const verdict = questionIndex >= 0 ? answerVerdicts[questionIndex] : undefined;
      const revealedIndex = verdict && !verdict.pending && !verdict.failed && typeof verdict.correctIndex === 'number'
        ? verdict.correctIndex
        : null;
      let correctAnswer = '';
      if (q.type === 'essay') {
        correctAnswer = q.correctAnswer || '';
      } else if (verdict && !verdict.pending && !verdict.failed && verdict.correctAnswer) {
        // The answer the server revealed for this question. The quiz payload no
        // longer carries a key, so this is what the tutor explains against - the
        // old read of q.correctIndex sent no correct answer at all and the worker
        // rejected the request with "Invalid explanation request".
        correctAnswer = verdict.correctAnswer;
      } else if (revealedIndex !== null) {
        correctAnswer = q.type === 'mcq'
          ? (q.options?.[revealedIndex] || '')
          : (revealedIndex === 0 ? (isAr ? 'صح' : 'True') : (isAr ? 'خطأ' : 'False'));
      } else if (q.type === 'mcq' && Number.isInteger(q.correctIndex) && q.correctIndex >= 0) {
        correctAnswer = q.options?.[q.correctIndex] || '';
      } else if (q.type !== 'mcq' && Number.isInteger(q.correctIndex) && q.correctIndex >= 0) {
        correctAnswer = q.correctIndex === 0 ? (isAr ? 'صح' : 'True') : (isAr ? 'خطأ' : 'False');
      }

      const { explanation } = await explainQuestionWithAI(
        q.text,
        q.options || [],
        correctAnswer
      );
      if (explanation) {
        setAiFlashcardExplanations(prev => ({ ...prev, [qId]: explanation }));
      } else {
        setAiFlashcardExplanations(prev => ({ ...prev, [qId]: isAr ? 'عذراً، فشل توليد الشرح الأكاديمي حالياً.' : 'Failed to generate explanation.' }));
      }
    } catch (err) {
      setAiFlashcardExplanations(prev => ({ ...prev, [qId]: isAr ? 'خطأ في الاتصال بالمعلم الذكي.' : 'Error contacting the AI Tutor.' }));
    } finally {
      setAiFlashcardLoading(prev => ({ ...prev, [qId]: false }));
    }
  };

  const gradeEssayAnswer = async (questionIndex: number, question: Question, answer: string) => {
    // If not explicit 'ai' grading mode, manual creator review is the default
    if (quiz?.essayGradingMode !== 'ai') {
      // Manual review leaves no assessment at all: the answer is neither right nor wrong yet, and the
      // report reads a missing entry as "pending". A false here would read as "wrong" and put a red
      // badge on an essay nobody has graded.
      setEssayAssessments(prev => {
        if (prev[questionIndex] === undefined) return prev;
        const next = { ...prev };
        delete next[questionIndex];
        return next;
      });
      setEssayAssessed(null);
      if (quiz && questionIndex + 1 === quiz.questions.length) {
        setIsQuizCompleted(true);
      }
      return;
    }
    setEssayGradingErrors(prev => ({ ...prev, [questionIndex]: '' }));
    setEssayAssessments(prev => {
      const next = { ...prev };
      delete next[questionIndex];
      return next;
    });
    setEssayAssessed(null);
    setEssayGrading(prev => ({ ...prev, [questionIndex]: true }));
    let gradingSucceeded = false;
    try {
      const result = await gradeEssayWithAI(String(quizId), question.text, question.correctAnswer || '', answer);
      const correct = result.correct === true;
      setEssayAssessments(prev => ({ ...prev, [questionIndex]: correct }));
      setEssayAssessed(correct);
      gradingSucceeded = true;
      if (correct) {
        setScore(prev => prev + 1);
        confetti({ particleCount: 60, spread: 50 });
        playNotificationSound('success');
      }
    } catch (error) {
      console.error('Essay grading failed:', error);
      const status = Number((error as { status?: number } | null)?.status || 0);
      const message = status === 401
        ? (isAr ? 'يلزم تسجيل الدخول لتصحيح الإجابة المقالية بالذكاء الاصطناعي.' : 'Sign in to grade this essay with AI.')
        : status === 429
          ? (isAr ? 'خدمة التصحيح الآلي غير متاحة مؤقتًا. لم تُحتسب إجابتك خطأ.' : 'Automatic grading is temporarily unavailable. Your answer was not marked wrong.')
          : (isAr ? 'تعذر إكمال التصحيح الآلي. لم تُحتسب إجابتك خطأ.' : 'Automatic grading could not finish. Your answer was not marked wrong.');
      setEssayGradingErrors(prev => ({ ...prev, [questionIndex]: message }));
    } finally {
      setEssayGrading(prev => ({ ...prev, [questionIndex]: false }));
      if (gradingSucceeded && quiz && questionIndex + 1 === quiz.questions.length) {
        setIsQuizCompleted(true);
      }
    }
  };

  // Load signed-in ratings from the database; guest ratings remain local-only.
  React.useEffect(() => {
    const activeUserId = userId || 'user-guest';
    let active = true;
    setQuestionRatingErrors({});
    if (!isGuestIdentity(activeUserId)) {
      getUserRatedQuestions(activeUserId).then((ratings) => {
        if (!active) return;
        const ratingMap: Record<string, 'like' | 'dislike'> = {};
        ratings.filter(rating => rating.quizId === quiz?.id).forEach((rating) => {
          ratingMap[rating.questionId] = rating.ratingValue;
        });
        setQuestionRatings(ratingMap);
      }).catch((error) => console.error('Unable to load saved question ratings:', error));
      return () => { active = false; };
    }
    try {
      const localRatings = JSON.parse(localStorage.getItem('quiz_local_question_ratings') || '[]');
      const ratingMap: Record<string, 'like' | 'dislike'> = {};
      localRatings.forEach((r: any) => {
        if (r.userId === activeUserId && r.quizId === quiz?.id) {
          ratingMap[r.questionId] = r.ratingValue;
        }
      });
      setQuestionRatings(ratingMap);
    } catch (error) { console.debug('Handled non-fatal exception:', error); }
    return () => { active = false; };
  }, [userId, quiz?.id]);

  const handleRateQuestion = async (qId: string, qText: string, rVal: 'like' | 'dislike') => {
    const activeUserId = userId || 'user-guest';
    if (!quiz) return;
    setQuestionRatingErrors(previous => ({ ...previous, [qId]: '' }));

    if (isGuestIdentity(activeUserId)) {
      setQuestionRatings(previous => ({ ...previous, [qId]: rVal }));
      try {
        const storageKey = 'quiz_local_question_ratings';
        const localRatings = JSON.parse(localStorage.getItem(storageKey) || '[]');
        const id = `${activeUserId}_${quiz.id}_${qId}`;
        const next = localRatings.filter((rating: any) => rating.id !== id);
        next.push({ id, userId: activeUserId, quizId: quiz.id, questionId: qId, questionText: qText, ratingValue: rVal, createdAt: new Date().toISOString() });
        localStorage.setItem(storageKey, JSON.stringify(next.slice(-500)));
      } catch (error) {
        console.warn('Guest question rating could not be kept locally:', error);
      }
      return;
    }

    try {
      await rateQuestion(activeUserId, quiz.id, quiz.title, qId, qText, rVal);
      setQuestionRatings(previous => ({ ...previous, [qId]: rVal }));
    } catch (error) {
      console.error('Question rating was not persisted:', error);
      const errorCode = typeof (error as any)?.code === 'string' ? (error as any).code : '';
      const codeSuffix = errorCode ? ` (${errorCode})` : '';
      setQuestionRatingErrors(previous => ({
        ...previous,
        [qId]: isAr ? `تعذر حفظ تقييم السؤال. تحقق من الاتصال ثم أعد المحاولة.${codeSuffix}` : `The question rating could not be saved. Check your connection and retry.${codeSuffix}`,
      }));
    }
  };

  // One overall rating per student and quiz; retakes do not ask for another rating.
  React.useEffect(() => {
    let active = true;
    setHasRatedQuiz(false);
    if (!userId || !quizId) return () => { active = false; };
    const source = isDailyQuiz ? 'daily_quiz_completions' : 'completions';
    const userColumn = isDailyQuiz ? 'user_id' : 'taker_id';
    void (async () => {
      try {
        let lookupUserId = userId;
        if (!isDailyQuiz && !isGuest) {
          const { data: authData, error: authError } = await supabase.auth.getUser();
          if (authError || !authData.user?.id) {
            console.warn('Could not resolve Auth UID while checking saved quiz ratings:', authError);
            return;
          }
          lookupUserId = authData.user.id;
        }
        const { data, error } = await supabase.from(source).select('id')
          .eq('quiz_id', quizId).eq(userColumn, lookupUserId)
          .not('rating', 'is', null).limit(1).maybeSingle();
        if (active && !error) setHasRatedQuiz(!!data);
        if (error) console.error('Could not check whether this quiz was already rated:', error);
      } catch (error) {
        if (active) console.error('Could not check whether this quiz was already rated:', error);
      }
    })();
    return () => { active = false; };
  }, [quizId, userId, isDailyQuiz, isGuest]);

  // Completing a quiz must never trap the student on the result screen.
  // Rating is optional feedback, not a prerequisite for saving or leaving.
  React.useEffect(() => {
    onQuizLockChange?.(false);
  }, [onQuizLockChange]);

  const answerTextForQuestion = React.useCallback((question: Question, index: number): string => {
    if (question.type === 'essay') return (essayAnswers[index] || '').trim();
    const selected = userAnswers[index];
    if (typeof selected !== 'number' || selected < 0) return '';
    return question.options?.[selected] || String(selected + 1);
  }, [essayAnswers, userAnswers]);

  const correctIndexForQuestion = React.useCallback((question: Question): number => {
    const fromServer = question.id ? reviewAnswerKey[question.id] : undefined;
    return typeof fromServer === 'number' ? fromServer : question.correctIndex;
  }, [reviewAnswerKey]);

  const correctTextForQuestion = React.useCallback((question: Question): string => {
    if (question.type === 'essay') return (question.correctAnswer || '').trim();
    const index = correctIndexForQuestion(question);
    return question.options?.[index] || String(index + 1);
  }, [correctIndexForQuestion]);

  const persistIncorrectAnswers = React.useCallback(async () => {
    if (!userId || isGuest || isDailyQuiz || !quiz) return;
    const failedQuestions = quiz.questions.flatMap((question, index) => {
      const isCorrect = question.type === 'essay'
        ? essayAssessments[index] === true
        : answerCorrectness(index) === true;
      return isCorrect ? [] : [{ question, index }];
    });
    await Promise.all(failedQuestions.map(({ question, index }) => upsertQuizErrorBankItem({
      userId,
      quizId,
      quizTitle: quiz.title,
      question,
      userAnswer: answerTextForQuestion(question, index),
      correctAnswer: correctTextForQuestion(question),
    }).catch((error) => {
      console.warn('Error Bank logging skipped for one question:', error);
      return null;
    })));
  }, [answerTextForQuestion, correctTextForQuestion, essayAssessments, isDailyQuiz, isGuest, quiz, quizId, userAnswers, userId]);

  const getEssayAnswersPayload = React.useCallback((): Record<string, string> | undefined => {
    if (!quiz) return undefined;
    const payload: Record<string, string> = {};
    let hasAny = false;
    quiz.questions.forEach((q, idx) => {
      if (q.type === 'essay' && essayAnswers[idx] && essayAnswers[idx].trim()) {
        payload[String(idx)] = essayAnswers[idx].trim();
        hasAny = true;
      }
    });
    return hasAny ? payload : undefined;
  }, [quiz, essayAnswers]);

  // A guest has no Supabase session, so the signed-in auto-save cannot run for them: it throws
  // AuthSessionMissingError and paints a false "your result was not saved" banner over a score the
  // server did store. Guests save through the anonymous guest RPC instead, so the result screen
  // opens on the score the server returned and nothing claims the result is unverified.
  const saveGuestAttempt = React.useCallback(async (): Promise<string | null> => {
    if (!quiz) return null;
    try {
      const result = await submitGuestQuizAttempt(quizId, {
        guestId: userId,
        guestName: takerName.trim() || userName.trim() || 'طالب زائر',
        score,
        answers: quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null),
        clientAttemptKey: attemptKeyRef.current,
        feedback: '',
        essayAnswers: getEssayAnswersPayload(),
      });
      const guestRow = Array.isArray(result) ? result[0] : result;
      if (!guestRow?.id) throw new Error('Quiz completion was not recorded.');
      const guestScore = Number(guestRow.score);
      if (Number.isFinite(guestScore)) {
        setScore(guestScore);
        setAuthoritativeScore(guestScore);
      }
      setSavedCompletionId(String(guestRow.id));
      setAttemptSaveError(null);
      await revealPrivateAnswerReview(String(guestRow.id), guestRow.score);
      return String(guestRow.id);
    } catch (guestSaveError) {
      console.error('Guest quiz save failed:', guestSaveError);
      setAttemptSaveError(isAr
        ? 'تعذّر حفظ نتيجتك على الخادم. الدرجة معروضة أمامك لكنها لم تُسجَّل بعد. أعد المحاولة.'
        : 'Your result was not saved on the server. The score is shown, but it is not recorded yet. Please retry.');
      return null;
    }
  }, [quiz, quizId, userId, score, userAnswers, takerName, userName, essayAnswers, isAr, revealPrivateAnswerReview, getEssayAnswersPayload]);

  // Play premium success sound when quiz finishes & trigger auto-save + route lock
  React.useEffect(() => {
    if (isQuizCompleted) {
      if (autoSaveStartedRef.current === attemptKeyRef.current) return;
      autoSaveStartedRef.current = attemptKeyRef.current;
      playNotificationSound('success');
      // Guests have no session: the signed-in save below would throw AuthSessionMissingError.
      // Save through the guest RPC and stop here, so the score appears instead of an error.
      if (isGuest && !isDailyQuiz) {
        void saveGuestAttempt();
        return;
      }

      const autoSave = async (): Promise<string | null> => {
        try {
          await persistIncorrectAnswers();
          // A stored session can come back marked complete with no answers left in it (they were
          // never written, or the stored session outlived them). Submitting that sends an all-null
          // answer set the server refuses, which used to leave the result screen on "جارٍ اعتماد
          // الدرجة من الخادم" forever. Show the result the server already holds instead, and say
          // plainly when there is none.
          const recordedAnswers = quiz.questions.map((question, index) => {
            if (question.type === 'essay') {
              const essayText = typeof essayAnswers[index] === 'string' ? essayAnswers[index].trim() : '';
              return essayText ? index : null;
            }
            return Number.isInteger(userAnswers[index]) ? userAnswers[index] : null;
          });
          // A real attempt can only reach this point after something was recorded, so an empty
          // answer set always means the completed screen was restored, never typed. Check the
          // answers themselves rather than a restore flag: a remount clears a flag while the
          // restored state stays.
          if (!recordedAnswers.some(answer => answer !== null)) {
            if (!isGuest && userId) {
              try {
                const ownCompletions = (await getCompletionsByQuizId(quizId)).filter(completion => completion.takerId === userId);
                const storedBest = ownCompletions.slice().sort((a, b) => b.score - a.score)[0];
                if (storedBest) {
                  setSavedCompletionId(storedBest.id);
                  setScore(storedBest.score);
                  setAuthoritativeScore(storedBest.score);
                  if (!isDailyQuiz) await revealPrivateAnswerReview(storedBest.id, storedBest.score);
                  return storedBest.id;
                }
              } catch (error) {
                console.warn('Could not load the stored result for this attempt:', error);
              }
            }
            setAttemptHasNoAnswers(true);
            return null;
          }
          // Daily challenges are not available to guests through the normal entry flow.
          // If a stale/direct URL reaches this component, release the route lock instead
          // of leaving the guest trapped in an unsaved results overlay.
          if (isDailyQuiz && isGuest) {
            onQuizLockChange?.(false);
            return;
          }
          const finalName = takerName.trim() || userName.trim() || 'طالب زائر';
          const essayPayload = getEssayAnswersPayload();
          const res = isGuest
            ? await submitGuestQuizAttempt(quizId, {
                guestId: userId,
                guestName: finalName,
                score,
                answers: quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null),
                clientAttemptKey: attemptKeyRef.current,
                feedback: '',
                essayAnswers: essayPayload,
              })
              : await submitQuizAttempt(quizId, {
                // submitQuizAttempt resolves the authoritative Supabase Auth
                // uid again at the write boundary; never send `anonymous`.
                // The old contract `takerId: userId || 'anonymous'` is kept
                // out of the executable path intentionally.
                takerId: userId,
                takerName: finalName,
                score,
                rating: undefined,
                feedback: '',
                clientAttemptKey: attemptKeyRef.current,
                totalQuestions: quiz.questions.length,
                answers: quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null),
                essayAnswers: essayPayload,
              });

          // Supabase RPC table results are returned as an array, while the
          // legacy fallback returns an object. Normalize both shapes so the
          // completion is recognized and the review step does not submit a
          // second time (which previously made XP appear not to update).
          const savedRow = Array.isArray(res) ? res[0] : (res?.completion || res);
          if (!savedRow?.id) throw new Error('Quiz completion was not recorded.');
          const verifiedScore = Number(savedRow.score);
          if (Number.isFinite(verifiedScore)) {
            setScore(verifiedScore);
            setAuthoritativeScore(verifiedScore);
          }
          if (isDailyQuiz && !applyDailyServerResult(savedRow)) throw new Error('The server did not return a verified daily quiz score.');
          setSavedCompletionId(savedRow.id);
          if (!isDailyQuiz) await revealPrivateAnswerReview(String(savedRow.id), savedRow.score);
          console.log('Quiz auto-saved successfully, completion ID:', savedRow.id, 'XP:', savedRow.xp_awarded ?? 0);
          if (isDailyQuiz) {
            try { window.sessionStorage.removeItem(`quizspace-daily-${quizId}`); } catch (error) { console.debug('Handled non-fatal exception:', error); }
            window.dispatchEvent(new CustomEvent('quizspace:daily-completed', { detail: { userId, quizId } }));
          }
          window.dispatchEvent(new CustomEvent('quizspace:xp-updated', { detail: { userId, xpAwarded: savedRow?.xp_awarded ?? 0 } }));
          setAttemptSaveError(null);
          return savedRow?.id ? String(savedRow.id) : null;
        } catch (e) {
          console.error('Quiz auto-save failed:', e);
          if (isDailyQuiz) setSaveError(isAr ? 'تعذر اعتماد النتيجة من الخادم. أعد المحاولة.' : 'The server could not verify this result. Please retry.');
          setAttemptSaveError(isAr
            ? 'تعذّر حفظ نتيجتك على الخادم. الدرجة معروضة أمامك لكنها لم تُسجَّل بعد، ولن تُحتسب في سجلك أو نقاطك حتى تُحفظ. أعد المحاولة.'
            : 'Your result was not saved on the server. The score is shown, but it is not in your record or XP yet. Please retry.');
          throw e;
        }
      };
      const savePromise = autoSave();
      autoSavePromiseRef.current = savePromise;
      // The failure is already shown in the banner below; swallow the rejection here so a failed
      // save does not also surface as an unhandled promise rejection.
      void savePromise.catch(() => {});
    } else {
      if (onQuizLockChange) {
        onQuizLockChange(false);
      }
    }
  }, [isQuizCompleted, quizId, userId, takerName, userName, score, isDailyQuiz, isGuest, quiz?.questions.length, onQuizLockChange, persistIncorrectAnswers, applyDailyServerResult, isAr]);

  // Fetch single Quiz on load with localStorage restore capability
  React.useEffect(() => {
    let isActive = true;
    async function loadQuiz() {
      setIsLoading(true);
      setError(null);

      // Reset all states to standard defaults at the beginning of load to prevent state bleed-over across different users/quizzes
      if (isActive) {
        setCurrentIdx(0);
        setSelectedIdx(null);
        setIsAnswersFrozen(false);
        setUserAnswers([]);
        setAnswerVerdicts({});
        setEssayAnswers([]);
        setEssayAnswerText('');
        setEssayAssessed(null);
        setEssayAssessments({});
        setScore(0);
        setAuthoritativeScore(null);
        setIsDailyResultVerified(false);
        setIsQuizCompleted(false);
        setHasShaken(false);
        setTimeLeft(0);
        setIsTimeOut(false);
        setIsReviewSubmitted(false);
        setFeedback('');
        setRating(5);
        setTakerName(userName || '');
      }

      try {
        let data = await getQuizById(quizId, { play: true });
        // Private daily quizzes live only in sessionStorage, and the card's
        // sync poll (5s) may not have stored the payload yet when the route
        // lands here immediately after pressing "ابدأ الآن". Retry once after
        // a short delay before declaring the link broken.
        if (!data && String(quizId).startsWith('daily-')) {
          data = await new Promise((resolve) => window.setTimeout(() => resolve(getQuizById(quizId, { play: true })), 1500));
        }
        if (!data) {
          throw new Error('لم يتم العثور على هذا الاختبار!');
        }
        // A daily quiz can only be attempted and rated once. If the server
        // slot is already answered, refuse to re-open it and drop any
        // lingering local session state so the user cannot re-rate it.
        if (String(quizId).startsWith('daily-') && userId) {
          try {
            const slot = await getUserDailyQuizSlot(userId, planNameToDailyQuizTier(planName, isPremium));
            if (slot?.answered && slot.quizPayload?.id !== quizId && slot.quizId !== quizId) {
              localStorage.removeItem(`quiz_session_${userId}_${quizId}`);
              throw new Error('تم حل هذا التحدي اليومي وتقييمه بالفعل — انتظر انتهاء المهلة للحصول على تحدي جديد.');
            }
          } catch (slotErr: any) {
            if (String(slotErr?.message || '').includes('تم حل هذا التحدي اليومي')) throw slotErr;
          }
        }
        if (isActive) {
          setQuiz(data);

          let resolvedTimeLeft = data.timeLimit && data.timeLimit > 0 ? data.timeLimit : 0;
          let resolvedEssayAnswers = new Array(data.questions.length).fill('');

          // Attempt to restore saved progress session representation from localStorage scoped to BOTH userId and quizId
          try {
            const savedKey = `quiz_session_${userId || 'anonymous'}_${quizId}`;
            const saved = localStorage.getItem(savedKey);
            if (saved) {
              const parsed = JSON.parse(saved);
              if (parsed) {
                const restoredIdx = typeof parsed.currentIdx === 'number' ? parsed.currentIdx : 0;
                const restoredAnswers = Array.isArray(parsed.userAnswers) ? parsed.userAnswers : [];
                if (Array.isArray(parsed.essayAnswers)) resolvedEssayAnswers = parsed.essayAnswers;
                setCurrentIdx(restoredIdx);
                setUserAnswers(restoredAnswers);
                if (typeof parsed.score === 'number') setScore(parsed.score);
                // The attempt key rides in the session: reopening a completed
                // quiz must reuse the same key (server dedupes on it) instead
                // of minting a fresh paid attempt on every mount. A sealed
                // savedCompletionId means the result is already recorded:
                // show it, never auto-save again.
                if (typeof parsed.attemptKey === 'string' && parsed.attemptKey) {
                  attemptKeyRef.current = parsed.attemptKey;
                }
                if (typeof parsed.savedCompletionId === 'string' && parsed.savedCompletionId) {
                  setSavedCompletionId(parsed.savedCompletionId);
                  autoSaveStartedRef.current = attemptKeyRef.current;
                  if (typeof parsed.score === 'number') setAuthoritativeScore(parsed.score);
                }
                if (typeof parsed.isQuizCompleted === 'boolean') setIsQuizCompleted(parsed.isQuizCompleted);
                // The lock is derived from the restored answers, never from
                // the saved freeze flag: a session saved while the view
                // disagreed with the answers (the list-then-Next bug saved
                // frozen=false on an answered question) must come back
                // answered and locked after a refresh, verdict included.
                const restoredPick = restoredAnswers[restoredIdx];
                const restoredEssay = resolvedEssayAnswers[restoredIdx];
                setSelectedIdx(Number.isInteger(restoredPick) ? restoredPick : null);
                setIsAnswersFrozen(
                  Number.isInteger(restoredPick)
                  || (typeof restoredEssay === 'string' && restoredEssay.trim().length > 0),
                );
                if (parsed.answerVerdicts && typeof parsed.answerVerdicts === 'object') {
                  // A verdict still in flight when the page went away will
                  // never land; dropping it keeps the question locked on
                  // its pick instead of "checking" forever.
                  setAnswerVerdicts(Object.fromEntries(
                    Object.entries(parsed.answerVerdicts)
                      .filter(([, verdict]: [string, any]) => verdict && !verdict.pending),
                  ) as typeof answerVerdicts);
                }
                setEssayAnswerText(
                  typeof restoredEssay === 'string' && restoredEssay.trim()
                    ? restoredEssay
                    : (typeof parsed.essayAnswerText === 'string' ? parsed.essayAnswerText : ''),
                );
                if (parsed.essayAssessments !== undefined) setEssayAssessments(parsed.essayAssessments);
                setEssayAssessed(parsed.essayAssessments?.[restoredIdx] ?? parsed.essayAssessed ?? null);
                if (typeof parsed.timeLeft === 'number') resolvedTimeLeft = parsed.timeLeft;
              }
            } else {
              // No saved state exists, init clean states
              setUserAnswers([]);
              setEssayAnswers(resolvedEssayAnswers);
            }
          } catch (e) {
            console.warn('Failed to restore quiz session from localStorage:', e);
          }

          setTimeLeft(resolvedTimeLeft);
          // Restored written answers land in state too: without this a
          // refreshed session forgot every essay it had committed, so the
          // question could be answered again from scratch.
          setEssayAnswers(resolvedEssayAnswers);
        }
      } catch (err: any) {
        if (isActive) {
          setError(err.message || 'عذراً، تعذر الوصول لمحتوى هذا الرابط.');
        }
      } finally {
        if (isActive) {
          setIsLoading(false);
        }
      }
    }
    loadQuiz();
    return () => {
      isActive = false;
    };
  }, [quizId, userId, userName]);

  // Active countdown timer loop triggering automated submission on expiry
  React.useEffect(() => {
    if (isQuizCompleted || !quiz || !quiz.timeLimit || timeLeft <= 0) {
      if (quiz && quiz.timeLimit && timeLeft === 0 && !isQuizCompleted) {
        setIsTimeOut(true);
        setIsQuizCompleted(true);
      }
      return;
    }

    const interval = setInterval(() => {
      setTimeLeft((prev) => {
        if (prev <= 1) {
          clearInterval(interval);
          setIsTimeOut(true);
          setIsQuizCompleted(true);
          return 0;
        }
        return prev - 1;
      });
    }, 1000);

    return () => clearInterval(interval);
  }, [timeLeft, isQuizCompleted, quiz]);

  // Automatic saving state changes to localStorage
  React.useEffect(() => {
    if (!quiz) return;
    try {
      const stateToSave = {
        currentIdx,
        userAnswers,
        essayAnswers,
        essayAnswerText,
        essayAssessed,
        essayAssessments,
        score,
        isQuizCompleted,
        isAnswersFrozen,
        selectedIdx,
        // The verdicts ride along so a refresh on an answered question
        // restores its right/wrong reveal, not just the pick.
        answerVerdicts,
        timeLeft,
        attemptKey: attemptKeyRef.current,
        savedCompletionId
      };
      localStorage.setItem(`quiz_session_${userId || 'anonymous'}_${quizId}`, JSON.stringify(stateToSave));
    } catch (e) {
      console.warn('Failed to save quiz state to localStorage:', e);
    }
  }, [quiz, currentIdx, userAnswers, essayAnswers, essayAnswerText, essayAssessed, essayAssessments, score, isQuizCompleted, isAnswersFrozen, selectedIdx, answerVerdicts, timeLeft, savedCompletionId, quizId, userId]);

  // Keep every Hook above conditional returns. The quiz starts in a loading
  // state, so defining this callback below the loading/error returns caused
  // React error #310 when the quiz data arrived.
  const calculateScore = React.useCallback((answers: number[]) => {
    if (!quiz) return 0;
    return quiz.questions.reduce((total, question, index) => {
      if (question.type === 'essay') return total;
      const verdict = answerVerdicts[index];
      if (verdict && !verdict.pending && !verdict.failed) return total + (verdict.correct ? 1 : 0);
      return total + (answers[index] === question.correctIndex ? 1 : 0);
    }, 0);
  }, [quiz, answerVerdicts]);

  // Whether a question already has a committed answer. The answers arrays
  // are the source of truth for "answered and locked"; selectedIdx and
  // isAnswersFrozen are only the current question's view of them. A restored
  // session turns array holes into nulls, so presence is tested by value,
  // never with `in`.
  const isQuestionAnswered = React.useCallback((index: number) => (
    Number.isInteger(userAnswers[index]) || Boolean(essayAnswers[index]?.trim())
  ), [userAnswers, essayAnswers]);

  // Every move to another question — Next, the question list, the desktop
  // rail — lands through here, so the target question's own answered state
  // is what the screen shows. Next used to clear the pick and the freeze
  // unconditionally: answer a question wrong, jump to the one before it in
  // the list, press Next back, and the wrong question returned unanswered
  // with its verdict gone, free to pick the revealed correct option
  // (Youssef, 31 Dec).
  const goToQuestion = React.useCallback((index: number) => {
    setCurrentIdx(index);
    setSelectedIdx(Number.isInteger(userAnswers[index]) ? userAnswers[index] : null);
    setEssayAnswerText(essayAnswers[index] ?? '');
    setEssayAssessed(essayAssessments[index] ?? null);
    setIsAnswersFrozen(isQuestionAnswered(index));
  }, [userAnswers, essayAnswers, essayAssessments, isQuestionAnswered]);

  // Next question navigation
  const handleNextQuestion = React.useCallback(() => {
    if (!quiz) return;
    if (currentIdx + 1 < quiz.questions.length) {
      goToQuestion(currentIdx + 1);
      return;
    }
    setIsQuizCompleted(true);
  }, [quiz, currentIdx, goToQuestion]);

  // Keyboard navigation support: Enter advances to next question when answered
  React.useEffect(() => {
    if (isQuizCompleted || isFlashcardMode || !quiz) return;
    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (isAnswersFrozen) {
        if (e.key === 'Enter') {
          e.preventDefault();
          handleNextQuestion();
        }
      }
    };
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [isAnswersFrozen, isQuizCompleted, isFlashcardMode, quiz, handleNextQuestion]);

  const currentVerdict = answerVerdicts[currentIdx];
  const verdictFailed = currentVerdict?.failed === true;
  // What the server revealed with the verdict for this question. The key set is
  // never sent as a whole, so this is the only place the solving screen can learn
  // the right option, and it learns it only after the pick is in.
  const verdictIsSettled = !!currentVerdict && !currentVerdict.pending && !currentVerdict.failed;
  const serverRevealedIndex = verdictIsSettled && typeof currentVerdict.correctIndex === 'number'
    ? currentVerdict.correctIndex
    : null;
  const revealedAnswerText = verdictIsSettled
    ? (currentVerdict.correctAnswer
        || (serverRevealedIndex !== null ? quiz?.questions[currentIdx]?.options?.[serverRevealedIndex] ?? null : null))
    : null;
  const revealedExplanation = verdictIsSettled ? currentVerdict.explanation : null;
  const showCorrectAnswerLine = verdictIsSettled && currentVerdict.correct === false && !!revealedAnswerText;
  // كوزمو بيعلّق على الإجابة: شغال طول ما المستخدم بيفكر، بيقف أول ما
  // يختار، بيحلّل، وبعدين يفرح للصح ويزعل للغلط. المرحلة بتيجي من نفس
  // الحالات اللي اللاعب محسوب عليها، مش من قراءة المفتاح في المتصفح.
  let correctStreak = 0;
  for (let i = currentIdx; i >= 0 && answerVerdicts[i]?.correct && !answerVerdicts[i]?.pending; i--) {
    correctStreak++;
  }
  const companionOutcome: CompanionOutcome =
    quiz?.questions[currentIdx]?.type === 'essay'
      ? !isAnswersFrozen
        ? 'none'
        : essayGradingErrors[currentIdx]
          ? 'failed'
          : essayGrading[currentIdx] || essayAssessed === null
            ? 'pending'
            : essayAssessed
              ? 'correct'
              : 'wrong'
      : !isAnswersFrozen
        ? 'none'
        : isDailyQuiz
          ? 'recorded'
          : verdictFailed
            ? 'failed'
            : currentVerdict?.pending
              ? 'pending'
              : currentVerdict?.correct
                ? 'correct'
                : 'wrong';
  const companionPickedAt = pickedAtRef.current[currentIdx] ?? null;
  const companionPhase = useAnswerCompanion({
    questionKey: currentIdx,
    pickedAt: companionPickedAt,
    outcome: companionOutcome,
  });

  if (isLoading) {
    return (
      <div className="flex flex-col items-center justify-center py-24 gap-4 max-w-xl mx-auto">
        <CosmicLoader />
        <p className="text-sm text-slate-500 dark:text-slate-400 font-medium animate-pulse">جاري سحب مفردات وأسئلة الاختبار التفاعلي...</p>
      </div>
    );
  }

  if (error || !quiz) {
    return (
      <div className="bg-white dark:bg-slate-800 border border-slate-100 dark:border-slate-800 rounded-3xl p-10 text-center max-w-xl mx-auto space-y-5 shadow-xs">
        <div className="flex justify-center">
          <CosmoMascot state="error" size={132} />
        </div>
        <h3 className="font-display font-black text-xl text-slate-800 dark:text-slate-100">رابط غير متوفر</h3>
        <p className="text-sm text-slate-500 dark:text-slate-400 leading-relaxed">
          {error || 'عذراً، يبدو أن الاختبار المطلوب قد تم تعديله أو حذفه مسبقاً من قبل الناشر.'}
        </p>
        <button
          onClick={onGoHome}
          className="px-5 py-2.5 rounded-xl bg-primary hover:bg-primary-hover text-white font-semibold text-xs transition-colors cursor-pointer"
        >
          العودة للرئيسية
        </button>
      </div>
    );
  }

  const currentQuestion = quiz.questions[currentIdx];
  // The verdict is the only thing that knows right from wrong while the learner is
  // answering: a guest's payload carries no key, so the styling must not read
  // correctIndex. The right answer itself still appears only after the attempt is
  // stored, when the review payload rehydrates correctIndex from the private table.

  const displayedScore = authoritativeScore ?? score;
  const isDisplayedScoreReady = isDailyQuiz ? isDailyResultVerified : authoritativeScore !== null;
  // The summary and the paper report on this page must read the same number.
  // The score the server verified is the only result; a written answer that is
  // still waiting for the creator is not part of it yet, so both show the
  // objective score over the objective questions and say the attempt is pending.
  const objectiveQuestionCount = quiz.questions.filter(q => q.type !== 'essay').length;
  const hasPendingManualEssay = quiz.questions.some(q => q.type === 'essay') && quiz.essayGradingMode !== 'ai';
  // An essay with no model answer has nothing to be graded against: neither the player nor the
  // AI can call it right or wrong, so it says it needs a person instead of showing a wrong answer.
  const essayNeedsPerson = (question: Question): boolean =>
    question.type === 'essay' && !(question.correctAnswer || '').trim();
  const reportScore = displayedScore;
  const reportBasis = hasPendingManualEssay ? objectiveQuestionCount : quiz.questions.length;
  // An all-essay quiz has no objective score to show yet; the summary prints the
  // same "0 / 0", so the paper copy prints a dash rather than inventing 0%.
  const reportPercent = reportBasis > 0 ? Math.round((reportScore / reportBasis) * 100) : null;
  // One place decides what the result may claim, so the screen, the printed document and the story
  // card cannot disagree about whether this score is final.
  const scoreClaim = describeScoreClaim({
    score: reportScore,
    objectiveBasis: objectiveQuestionCount,
    allQuestionsBasis: quiz.questions.length,
    hasPendingEssay: hasPendingManualEssay,
    isAr,
  });
  const reportGrade = !isDisplayedScoreReady
    ? (isAr ? 'بانتظار اعتماد الدرجة من الخادم' : 'Awaiting the server result')
    : hasPendingManualEssay
      ? (isAr ? 'بانتظار مراجعة وتصحيح المنشئ' : 'Pending creator review')
      : reportScore === reportBasis
        ? (isAr ? 'ممتاز مع مرتبة الشرف' : 'Excellent with honours')
        : reportScore >= reportBasis / 2
          ? (isAr ? 'جيد جداً / مجتاز' : 'Good / pass')
          : (isAr ? 'غير كافٍ / يحتاج إعادة' : 'Not enough / retake');
  // The same rule the grade line above just applied, in one place: the confetti fires on a pass
  // and never on a failed, pending or not-yet-verified result.
  const isPassingResult = isPassingQuizResult({
    score: reportScore,
    basis: reportBasis,
    scoreReady: isDisplayedScoreReady,
    pendingManualEssay: hasPendingManualEssay,
  });
  const celebrationKey = quizResultCelebrationKey({ quizId, userId, score: reportScore, basis: reportBasis });
  // The heading says what actually happened: it congratulates a pass, states a verified failure
  // plainly, and claims nothing while the score is still unverified or an essay is ungraded.
  const resultHeadline = quizResultHeadline({
    hasNoAnswers: attemptHasNoAnswers,
    scoreReady: isDisplayedScoreReady,
    pendingManualEssay: hasPendingManualEssay,
    isPassing: isPassingResult,
    isAr,
  });
  const answeredQuestionCount = currentIdx + (isAnswersFrozen ? 1 : 0);
  const progressPercent = Math.min(100, Math.round((answeredQuestionCount / quiz.questions.length) * 100));

  // Option submission check
  const handleSelectOption = (idx: number) => {
    // A committed answer is final, whatever the freeze flag says: if the
    // view state ever disagrees with the answers array (a stale restore, a
    // navigation that forgot to restore), re-sync the view and refuse the
    // new pick instead of overwriting the old one.
    if (Number.isInteger(userAnswers[currentIdx])) {
      setSelectedIdx(userAnswers[currentIdx]);
      setIsAnswersFrozen(true);
      return;
    }
    if (isAnswersFrozen) return;
    setSelectedIdx(idx);
    setIsAnswersFrozen(true);
    pickedAtRef.current[currentIdx] = performance.now();

    // Standard quiz correctness is intentionally not evaluated in the
    // browser. The server grades against private answer keys after submission.
    try { playNotificationSound('tap'); } catch (error) { console.debug('Handled non-fatal exception:', error); }

    const nextAnswers = [...userAnswers];
    nextAnswers[currentIdx] = idx;
    setUserAnswers(nextAnswers);

    // Offline, the entered quiz's on-device pack answers at once: its
    // questions and key were pulled when the quiz was entered, exactly
    // so solving and checking never wait on a connection.
    const packQuestion = packQuestionsRef.current?.[currentIdx];
    const offlineQuestion = packQuestion && Number.isInteger(packQuestion.correctIndex)
      ? packQuestion : quiz.questions[currentIdx];
    if (!isDailyQuiz
        && offlineQuestion && offlineQuestion.type !== 'essay'
        && Number.isInteger(offlineQuestion.correctIndex) && offlineQuestion.correctIndex >= 0) {
      setAnswerVerdicts((previous) => ({
        ...previous,
        [currentIdx]: {
          correct: idx === offlineQuestion.correctIndex,
          correctIndex: offlineQuestion.correctIndex,
          correctAnswer: offlineQuestion.options?.[offlineQuestion.correctIndex] ?? null,
          explanation: offlineQuestion.explanation || null,
          pending: false,
          failed: false,
        },
      }));
    } else if (!isDailyQuiz) {
    // Ask the server whether this pick is right. Online the key stays
    // off the solving page, and a failed check leaves the pick visible
    // with a clear "could not verify" state instead of a frozen question.
      const askedIndex = currentIdx;
      setAnswerVerdicts((previous) => ({
        ...previous,
        [askedIndex]: { correct: false, correctIndex: null, correctAnswer: null, explanation: null, pending: true, failed: false },
      }));
      // A guest has no session, so the signed-in check would fail for them and
      // leave every question unverified. The guest endpoint answers the same
      // question for a public quiz, budgeted per guest id.
      // Wait for the one-time pack first; only a failed/keyless pack
      // falls back to a per-question server check.
      const packWait = packPromiseRef.current ?? Promise.resolve(null);
      const verdictRequest: Promise<any> = packWait.then((packQuestions: any) => {
        const pq = packQuestions?.[askedIndex];
        if (pq && pq.type !== 'essay' && Number.isInteger(pq.correctIndex) && pq.correctIndex >= 0) {
          return { data: { correct: idx === pq.correctIndex, correct_index: pq.correctIndex,
            correct_answer: pq.options?.[pq.correctIndex] ?? '', explanation: pq.explanation ?? '' }, error: null };
        }
        return isGuest
        ? supabase.rpc('check_guest_quiz_answer', {
            p_quiz_id: quizId,
            p_question_index: askedIndex,
            p_selected_index: idx,
            p_guest_id: String(userId || ''),
          })
        : supabase.rpc('check_quiz_answer', {
            p_quiz_id: quizId,
            p_question_index: askedIndex,
            p_selected_index: idx,
          });
      });
      void verdictRequest
        .then(({ data, error }) => {
          const payload = data as {
            correct?: unknown;
            correct_index?: unknown;
            correct_answer?: unknown;
            explanation?: unknown;
          } | null;
          if (error || !payload || typeof payload.correct !== 'boolean') {
            setAnswerVerdicts((previous) => ({
              ...previous,
              [askedIndex]: { correct: false, correctIndex: null, correctAnswer: null, explanation: null, pending: false, failed: true },
            }));
            return;
          }
          // The server reveals this one question's answer with the verdict: the
          // key set never reaches the page, and the reveal needs no second call.
          setAnswerVerdicts((previous) => ({
            ...previous,
            [askedIndex]: {
              correct: payload.correct === true,
              correctIndex: typeof payload.correct_index === 'number' ? payload.correct_index : null,
              correctAnswer: typeof payload.correct_answer === 'string' ? payload.correct_answer : null,
              explanation: typeof payload.explanation === 'string' && payload.explanation.trim() ? payload.explanation : null,
              pending: false,
              failed: false,
            },
          }));
        });
    }

    // The last answer completes the attempt immediately. The student can
    // still review and edit answers before the explicit final hand-off.
    if (currentIdx + 1 === quiz.questions.length) {
      setIsQuizCompleted(true);
    }
  };

  const handleReviewChoice = (questionIndex: number, optionIndex: number) => {
    if (savedCompletionId || autoSaveStartedRef.current || (isDailyQuiz && isDailyResultVerified)) return;
    const nextAnswers = [...userAnswers];
    nextAnswers[questionIndex] = optionIndex;
    setUserAnswers(nextAnswers);
    setScore(calculateScore(nextAnswers));
  };

  const handleReviewEssay = (questionIndex: number, answer: string) => {
    if (savedCompletionId || autoSaveStartedRef.current) return;
    const nextAnswers = [...essayAnswers];
    nextAnswers[questionIndex] = answer;
    setEssayAnswers(nextAnswers);
    setEssayAssessments((previous) => ({ ...previous, [questionIndex]: false }));
    setScore(calculateScore(userAnswers));
  };

  // Submit final scores and reviews to Supabase.
  const handleSaveResult = async () => {
    if (!takerName.trim()) {
      showAppMessage('فضلاً قم بإدراج اسمك أولاً قبل حفظ النتيجة.');
      return;
    }
    setIsSubmittingReview(true);
    setSaveError(null);

    try {
      // A guest has no session for the best-score lookup; their own history is not consulted here.
      const previousBestScore = isGuest ? 0 : await getBestScoreByQuizId(quizId);

      // Prevent duplicate insert if already saved (e.g. from autoSave or handleFinalSubmitAndExit)
      if (savedCompletionId && !isDailyQuiz) {
        if (isGuest) {
          await updateGuestQuizAttemptReview(savedCompletionId, userId, attemptKeyRef.current, rating, feedback.trim());
        } else {
          await updateCompletionReview(savedCompletionId, rating, feedback);
        }
      } else if (isGuest && !isDailyQuiz) {
        const result = await submitGuestQuizAttempt(quizId, {
          guestId: userId,
          guestName: takerName.trim(),
          score,
          answers: quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null),
          clientAttemptKey: attemptKeyRef.current,
          rating,
          feedback: feedback.trim(),
          essayAnswers: getEssayAnswersPayload(),
        });
        const completionRow = Array.isArray(result) ? result[0] : result;
        if (completionRow?.id) {
          const verifiedScore = Number(completionRow.score);
          if (Number.isFinite(verifiedScore)) {
            setScore(verifiedScore);
            setAuthoritativeScore(verifiedScore);
          }
          setSavedCompletionId(completionRow.id);
          await revealPrivateAnswerReview(String(completionRow.id), completionRow.score);
        }
      } else {
        const result = await submitQuizAttempt(quizId, {
          takerId: userId,
          takerName: takerName.trim(),
          score,
          rating,
          feedback: feedback.trim(),
          // Same attempt key as the other submit paths: a second save of this attempt
          // returns the completion already stored instead of writing another one.
          clientAttemptKey: attemptKeyRef.current,
          essayAnswers: getEssayAnswersPayload(),
          answers: quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null),
        });
        const completionRow = Array.isArray(result) ? result[0] : (result?.completion || result);
        if (isDailyQuiz && !applyDailyServerResult(completionRow)) throw new Error('The server did not return a verified daily quiz score.');
        if (completionRow?.id) {
          setSavedCompletionId(completionRow.id);
          if (!isDailyQuiz) await revealPrivateAnswerReview(String(completionRow.id), completionRow.score);
        }
      }
      if (isDailyQuiz) {
        try { window.sessionStorage.removeItem(`quizspace-daily-${quizId}`); } catch (error) { console.debug('Handled non-fatal exception:', error); }
        window.dispatchEvent(new CustomEvent('quizspace:daily-completed', { detail: { userId, quizId } }));
      }
      if (previousBestScore > 0 && score > previousBestScore) {
        const body = lang === 'ar'
          ? `تهانينا! الطالب «${takerName.trim()}» حطم الرقم القياسي السابق وسجل ${score} في اختبار «${quiz.title}»!`
          : `Congratulations! Player «${takerName.trim()}» just shattered the previous high score with ${score} points on the quiz «${quiz.title}»!`;
        pushNotificationsManager.dispatchRecordBroken(quizId, quiz.title, takerName.trim(), score, body);
      }

      setIsReviewSubmitted(true);
    } catch (e) {
      console.error(e);
      if (isDailyQuiz) setSaveError(isAr ? 'تعذر اعتماد النتيجة من الخادم. أعد المحاولة.' : 'The server could not verify this result. Please retry.');
      showAppMessage(isAr
        ? 'تعذر تأكيد حفظ تقييمك في قاعدة البيانات. قد تكون النتيجة محفوظة؛ تحقق من الاتصال ثم أعد المحاولة.'
        : 'Your rating could not be confirmed in the database. The quiz result may already be saved; check your connection and retry.');
    } finally {
      setIsSubmittingReview(false);
    }
  };

  // Submit the forced star rating and release route lock
  const handleFinalSubmitAndExit = async () => {
    // Guests cannot participate in the private daily-slot flow. Fail closed for
    // direct/stale daily URLs and never route a guest id into the authenticated RPC.
    if (isGuest && isDailyQuiz) {
      onQuizLockChange?.(false);
      onGoHome();
      return;
    }
    if (isGuest) {
      // A guest cannot rate: there is no session to attach a rating to. Their attempt is already
      // stored by the guest save (same attempt key, so a retry cannot write a second row). Keep
      // them on the result screen with their score instead of bouncing them to the landing page.
      if (!savedCompletionId) await saveGuestAttempt();
      if (onQuizLockChange) onQuizLockChange(false);
      return;
    }
    // After the first saved rating, retakes can exit without rating again.
    if (hasRatedQuiz) {
      if (onQuizLockChange) onQuizLockChange(false);
      onGoHome();
      return;
    }
    setSaveError(null);
    setIsSubmittingReview(true);

    try {
      const finalName = takerName.trim() || userName.trim() || 'طالب متميز';
      // The automatic save is triggered by the last answer and may still be
      // running when the user reaches this button. Await it and use its ID so
      // the review updates the saved attempt rather than creating/racing a
      // second completion.
      let completionId = savedCompletionId;
      if (!completionId && autoSavePromiseRef.current) {
        try {
          completionId = await autoSavePromiseRef.current;
          if (completionId) setSavedCompletionId(completionId);
        } catch (autoSaveErr) {
          // The last-answer save is only an early convenience. The explicit
          // finish action below is the authoritative retry and must still run.
          console.warn('Automatic completion save failed; retrying on final submit:', autoSaveErr);
          completionId = null;
        }
      }

      // Save rating attempt to Supabase
      if (completionId && !isDailyQuiz) {
        if (selectedRating > 0) {
          try {
            if (isGuest) {
              await updateGuestQuizAttemptReview(completionId, userId, attemptKeyRef.current, selectedRating, feedbackText.trim());
            } else {
              await updateCompletionReview(completionId, selectedRating, feedbackText);
            }
            setHasRatedQuiz(true);
          } catch (reviewErr) {
            // Do not report success or leave the screen when the user explicitly
            // selected a rating that the database rejected. The quiz score is
            // already safe; keep the review open so the rating can be retried.
            console.error('Quiz rating was not persisted:', reviewErr);
            setSaveError(isAr
              ? 'تم حفظ نتيجة الاختبار، لكن تعذر حفظ تقييمك. أعد المحاولة أو اخرج مع تخطي التقييم.'
              : 'Your quiz result was saved, but the rating was not. Retry saving it or exit while skipping the rating.');
            return;
          }
        }
        try { playNotificationSound('success'); } catch (error) { console.debug('Handled non-fatal exception:', error); }
        if (onQuizLockChange) onQuizLockChange(false);
        onGoHome();
        return;
      } else if (isGuest && !isDailyQuiz) {
        const result = await submitGuestQuizAttempt(quizId, {
          guestId: userId,
          guestName: finalName,
          score,
          answers: quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null),
          clientAttemptKey: attemptKeyRef.current,
          rating: selectedRating > 0 ? selectedRating : undefined,
          feedback: feedbackText.trim(),
          essayAnswers: getEssayAnswersPayload(),
        });
        const completionRow = Array.isArray(result) ? result[0] : result;
        if (completionRow?.id) {
          setSavedCompletionId(completionRow.id);
          setHasRatedQuiz(true);
        }
      } else {
        const result = await submitQuizAttempt(quizId, {
          takerId: userId || 'anonymous',
          takerName: finalName,
          score,
          rating: selectedRating > 0 ? selectedRating : undefined,
          feedback: feedbackText.trim(),
          clientAttemptKey: attemptKeyRef.current,
          totalQuestions: quiz.questions.length,
          answers: isDailyQuiz ? quiz.questions.map((_, index) => Number.isInteger(userAnswers[index]) ? userAnswers[index] : null) : undefined,
          essayAnswers: getEssayAnswersPayload(),
        });
        const completionRow = Array.isArray(result) ? result[0] : (result?.completion || result);
        if (isDailyQuiz && !applyDailyServerResult(completionRow)) throw new Error('The server did not return a verified daily quiz score.');
        if (completionRow?.id) {
          const verifiedScore = Number(completionRow.score);
          if (Number.isFinite(verifiedScore)) {
            setScore(verifiedScore);
            setAuthoritativeScore(verifiedScore);
          }
          setSavedCompletionId(completionRow.id);
          setHasRatedQuiz(true);
        }
      }

      try {
        playNotificationSound('success');
      } catch (error) { console.debug('Handled non-fatal exception:', error); }

      // Release route block!
      if (onQuizLockChange) {
        onQuizLockChange(false);
      }

      // Return home
      onGoHome();
    } catch (err: any) {
      console.error('Quiz exit error:', err);
      try {
        const offlineKey = 'quizspace_offline_completions';
        const existing = JSON.parse(localStorage.getItem(offlineKey) || '[]');
        existing.push({
          quizId,
          userId,
          score,
          totalQuestions: quiz.questions.length,
          savedAt: new Date().toISOString(),
        });
        localStorage.setItem(offlineKey, JSON.stringify(existing.slice(-20)));
      } catch (error) { console.debug('Handled non-fatal exception:', error); }
      const rawMessage = String(err?.message || '').trim();
      const isSessionError = /session|jwt|token|auth|not authorized/i.test(rawMessage);
      const isQuizMissing = /quiz not found|invalid quiz/i.test(rawMessage);
      const isInvalidScore = /invalid score/i.test(rawMessage);
      const isCompletionMissing = /completion not found/i.test(rawMessage);
      setSaveError(isAr
        ? isSessionError
          ? 'انتهت جلسة الدخول أو لم تكتمل بعد. حدّث الصفحة وسجّل الدخول ثم أعد المحاولة.'
          : isQuizMissing
            ? 'لم يعد الاختبار متاحاً للحفظ. أعد فتح الاختبار من صفحة الاختبارات.'
            : isInvalidScore
              ? 'تعذر اعتماد الدرجة لأن عدد الأسئلة تغيّر. أعد فتح الاختبار من صفحة الاختبارات ثم سلّمه مرة أخرى.'
              : isCompletionMissing
                ? 'انتهت محاولة الاختبار المحفوظة. أعد فتح الاختبار ثم أرسل النتيجة مرة أخرى.'
                : 'تعذر حفظ نتيجتك الآن. لم نغلق الجلسة حتى لا تفقد تقدمك؛ حاول مرة أخرى.'
        : isSessionError
          ? 'Your sign-in session is missing or expired. Refresh the page, sign in again, and retry.'
          : isQuizMissing
            ? 'This quiz is no longer available for saving. Reopen it from the quizzes page.'
            : isInvalidScore
              ? 'The score does not match the saved quiz. Reopen the quiz from your quizzes page and submit again.'
              : isCompletionMissing
                ? 'The saved attempt is no longer available. Reopen the quiz and submit again.'
                : 'Your result could not be saved. The session remains open so you can try again.');
    } finally {
      setIsSubmittingReview(false);
    }
  };

  // Retake test setup
  const handleRetake = () => {
    // A verified daily result is final: retaking would re-solve with the
    // answers already revealed and display an unverified score.
    if (isDailyQuiz && isDailyResultVerified) return;
    // Retakes create a new server-side attempt; never reuse the previous
    // client session or overwrite the student's improvement history.
    try {
      localStorage.removeItem(`quiz_session_${userId || 'anonymous'}_${quizId}`);
    } catch (error) { console.debug('Handled non-fatal exception:', error); }
    setCurrentIdx(0);
    setSelectedIdx(null);
    setIsAnswersFrozen(false);
    setUserAnswers([]);
    setAnswerVerdicts({});
    setScore(0);
    setIsQuizCompleted(false);
    setIsReviewSubmitted(false);
    setSavedCompletionId(null);
    setAuthoritativeScore(null);
    setIsDailyResultVerified(false);
    setAttemptSaveError(null);
    setSaveError(null);
    setSelectedRating(0);
    setFeedbackText('');
    setFeedback('');
    attemptKeyRef.current = createAttemptKey();
    autoSaveStartedRef.current = null;
    autoSavePromiseRef.current = null;
    setAttemptHasNoAnswers(false);
    releaseQuizResultCelebration(celebrationKey); // a retake is a new attempt, so the same score may celebrate again
    setRating(5);
    setIsTimeOut(false);
    setEssayAnswers(new Array(quiz ? quiz.questions.length : 0).fill(''));
    setEssayAnswerText('');
    setEssayAssessed(null);
    setEssayAssessments({});
    if (quiz && quiz.timeLimit) setTimeLeft(quiz.timeLimit);
    if (onQuizLockChange) onQuizLockChange(false);
    setIsSharedToCommunity(false);
  };

  const handleShareToCommunity = async () => {
    if (isSharingCommunity || isSharedToCommunity || !quiz) return;
    // Never publish a score the server has not confirmed yet (the local
    // score is 0 for MCQ until the authoritative result lands).
    if (!isDisplayedScoreReady) return;
    setIsSharingCommunity(true);
    try {
      const authUser = userId || 'anonymous';
      const authorDisplayName = takerName.trim() || userName.trim() || (isAr ? 'طالب متميز' : 'Student');
      const text = isAr
        ? ` حققت ${displayedScore} من ${quiz.questions.length} في اختبار «${quiz.title}»! خوضوا التحدي وأخبروني بدرجاتكم `
        : ` Scored ${displayedScore}/${quiz.questions.length} on "${quiz.title}"! Challenge yourself and share your scores `;
      await createCommunityPost(text, authUser, authorDisplayName);
      setIsSharedToCommunity(true);
      try { playNotificationSound('success'); } catch (error) { console.debug('Handled non-fatal exception:', error); }
    } catch (e) {
      console.warn('Community post failed:', e);
      // Honest failure: do not claim it posted; leave the button retryable.
      showAppMessage(isAr ? 'ما اتنشرتش النتيجة في المجتمع. جرّب تاني.' : 'Your result was not posted. Please try again.');
    } finally {
      setIsSharingCommunity(false);
    }
  };

  // Print the exam paper: the browser prints the generated PDF, so paper matches the download.
  const handlePrintQuiz = async () => {
    if (!quiz) return;
    try {
      const result = await printQuizPdfPro(quiz, { branding: quizPdfProBranding(quiz) });
      if (result === 'downloaded') showAppMessage('نزّلنا ورقة الأسئلة على جهازك. افتحها من التنزيلات ثم اختر طباعة.');
      else if (result === 'opened') showAppMessage('افتح الملف ثم اختر «مشاركة» ← «طباعة».');
    } catch (error) {
      console.error('Quiz print failed:', error);
      showAppMessage('تعذر تجهيز نسخة الطباعة حالياً. حاول مرة أخرى.');
    }
  };

  // Export opens the two layouts: question paper (no answers) and answer copy.
  const handleExportPDF = () => {
    if (!quiz) return;
    setIsGeneratingPdf(true);
    setPdfDialogOpen(true);
  };

  const closePdfDialog = () => {
    setPdfDialogOpen(false);
    setIsGeneratingPdf(false);
  };

  // Keep the export history the previous export wrote.
  // The previous jsPDF export stays reachable until the new layouts are proven.
  const handleLegacyExport = async () => {
    if (!quiz) return;
    const pdfBranding = {
      institutionName: quiz.creatorName || 'منصة Quiz Space',
      primaryColor: null,
      studentName: userName || null,
      score: isQuizCompleted ? score : null,
    };
    const bytes = await createQuizPdfBytes(quiz, pdfBranding);
    downloadQuizPdfBytes(bytes, getQuizPdfFileName(quiz, pdfBranding));
  };

  const handlePdfExported = async (_variant: QuizPdfVariant, bytes: Uint8Array, fileName: string) => {
    if (!quiz) return;
    const shouldPersist = Boolean(userId && userId !== 'guest' && userId !== 'anonymous');
    if (!shouldPersist) return;
    try {
      await savePdfExport(userId, quiz, bytes, fileName);
    } catch (historyError) {
      console.warn('PDF was generated but export history could not be saved:', historyError);
      showAppMessage('تم تنزيل ملف PDF، لكن تعذر حفظه في سجل التصدير حالياً. يمكنك المحاولة مرة أخرى لاحقاً.');
    }
  };

  return (
    <div
      className={`quiz-resolver-shell relative isolate mx-auto max-w-3xl space-y-4 overflow-hidden rounded-[2rem] pb-8 pb-28 sm:space-y-6 sm:pb-32 print:bg-white print:p-0 ${
        !isQuizCompleted && !isFlashcardMode && !isZenMode ? 'quiz-solving-desktop' : ''
      } ${
        isZenMode ? '!fixed !inset-0 !z-[60] !max-w-none !h-[100dvh] !rounded-none !bg-[var(--color-theme-canvas,#031717)] !p-4 sm:!p-8 !overflow-y-auto' : ''
      }`}
    >

      {/* Sleek top progress bar tracking percentage of completed questions */}
      {!isQuizCompleted && (
        <div className="w-full bg-slate-100 dark:bg-[#031717] h-2 rounded-full overflow-hidden shadow-inner print:hidden relative">
          <div
            style={{ width: `${progressPercent}%` }}
            className="h-full bg-[#EE8361] rounded-full transition-all duration-300 relative shadow-sm shadow-[#2AC3BB]/30"
          />
        </div>
      )}

      {/* Unified Compact Navigation Bar */}
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-slate-100 dark:border-slate-800 pb-2.5 print:hidden sm:pb-3.5">
        <div className="flex items-center gap-2">
          {!isQuizCompleted ? (
            <button
              onClick={onGoHome}
              className="flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-bold text-slate-600 dark:text-slate-300 hover:text-slate-900 dark:hover:text-white hover:bg-slate-100 dark:hover:bg-slate-800/60 transition-colors cursor-pointer"
              title={isAr ? 'الخروج للرئيسية' : 'Exit to home'}
            >
              <ArrowRight className="w-4 h-4 rtl:rotate-0 ltr:rotate-180" />
              <span>{isAr ? 'خروج' : 'Exit'}</span>
            </button>
          ) : (
            <div className="flex items-center gap-1.5 text-xs text-primary font-extrabold">
              <CheckCircle2 className="h-4 w-4" />
              <span>{isAr ? 'تم حفظ المحاولة — يمكنك مراجعة إجاباتك قبل التسليم' : 'Attempt saved — review your answers before submitting'}</span>
            </div>
          )}

          <span className="text-xs font-medium text-slate-400 dark:text-slate-500 bg-slate-50 dark:bg-slate-800/80 px-2.5 py-1 rounded-lg">
            {quiz.creatorName ? `${isAr ? 'الناشر:' : 'By:'} ${quiz.creatorName}` : (isAr ? 'اختبار مخصص' : 'Custom Quiz')}
          </span>
        </div>

        {/* Controls: Mode Switcher & Question Overview Pill */}
        {!isQuizCompleted && (
          <div className="flex items-center gap-2">
            <div className="flex bg-slate-100/90 dark:bg-slate-900/60 p-0.5 rounded-xl border border-slate-200/60 dark:border-slate-800/80 gap-0.5 shadow-2xs">
              <button
                onClick={() => {
                  playChimeSound('click');
                  setIsFlashcardMode(false);
                }}
                className={`flex items-center gap-1 px-2.5 py-1 rounded-lg text-xs font-bold transition-all cursor-pointer ${
                  !isFlashcardMode
                    ? 'bg-white dark:bg-slate-800 text-slate-900 dark:text-white shadow-xs border border-slate-200/80 dark:border-slate-700/60'
                    : 'text-slate-500 hover:text-slate-800 dark:hover:text-slate-300'
                }`}
              >
                <FileText className="w-3.5 h-3.5 text-[#007472] dark:text-[#2AC3BB] dark:text-[#007472] dark:text-[#2AC3BB]" />
                <span>{isAr ? 'حل ' : 'Quiz '}</span>
              </button>
              <button
                onClick={() => {
                  playChimeSound('click');
                  setIsFlashcardMode(true);
                  setIsFlipped(false);
                }}
                className={`flex items-center gap-1 px-2.5 py-1 rounded-lg text-xs font-bold transition-all cursor-pointer ${
                  isFlashcardMode
                    ? 'bg-white dark:bg-slate-800 text-slate-900 dark:text-white shadow-xs border border-slate-200/80 dark:border-slate-700/60'
                    : 'text-slate-500 hover:text-slate-800 dark:hover:text-slate-300'
                }`}
              >
                <BadgeCheck className="w-3.5 h-3.5 text-amber-500" />
                <span>{isAr ? 'كروت ' : 'Cards '}</span>
              </button>
            </div>

            <button
              type="button"
              onClick={() => setIsQuestionsOverviewOpen(true)}
              className="flex items-center gap-1 px-2.5 py-1.5 rounded-xl text-xs font-bold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800/80 border border-slate-200/80 dark:border-slate-800 shadow-2xs transition-colors cursor-pointer"
              title={isAr ? 'عرض قائمة وتفاصيل الأسئلة' : 'Questions List'}
            >
              <LayoutGrid className="w-3.5 h-3.5 text-primary" />
              <span>{currentIdx + 1}/{quiz.questions.length}</span>
            </button>

            {/* Zen Mode Toggle */}
            <button
              type="button"
              onClick={() => setIsZenMode((prev) => !prev)}
              className={`flex items-center gap-1 px-2.5 py-1.5 rounded-xl text-xs font-bold transition-all cursor-pointer ${
                isZenMode
                  ? 'bg-[#007472] text-[#FCF6EE] shadow-sm'
                  : 'text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800/80 border border-slate-200/80 dark:border-slate-800 shadow-2xs'
              }`}
              title={isAr ? 'وضع التركيز التام (Zen Mode)' : 'Focus Zen Mode'}
            >
              {isZenMode ? <Minimize2 className="w-3.5 h-3.5" /> : <Maximize2 className="w-3.5 h-3.5 text-[#2AC3BB]" />}
              <span className="hidden sm:inline">{isZenMode ? (isAr ? 'إنهاء التركيز' : 'Exit Zen') : (isAr ? 'تركيز' : 'Zen')}</span>
            </button>
          </div>
        )}
      </div>

      {!isQuizCompleted && (
        <div className="print:hidden">
          <h1 className="font-display text-xl font-black leading-snug text-slate-900 dark:text-white sm:text-2xl">
            <BidiText className="text-start">{quiz.title}</BidiText>
          </h1>
          {quiz.description && (
            <BidiText as="p" className="mt-1 line-clamp-2 text-start text-xs font-medium leading-6 text-slate-500 dark:text-slate-400 sm:text-sm">
              {quiz.description}
            </BidiText>
          )}
        </div>
      )}

      {/* Solving Phase layout */}
      {!isQuizCompleted ? (
        <div className="space-y-4 sm:space-y-5">

          {/* CSS Animation injection for active answer & 3D rotating flashcards effects */}
          <style>{`
            @keyframes shake-panel {
              0%, 100% { transform: translateX(0); }
              15%, 45%, 75% { transform: translateX(-8px); }
              30%, 60%, 90% { transform: translateX(8px); }
            }
            .shake-question {
              animation: shake-panel 0.45s ease-in-out;
              border-color: #EF4444 !important;
              box-shadow: 0 0 20px rgba(239, 68, 68, 0.2) !important;
            }
            .preserve-3d {
              transform-style: preserve-3d;
            }
            .backface-hidden {
              backface-visibility: hidden;
              -webkit-backface-visibility: hidden;
            }
            .rotate-y-180 {
              transform: rotateY(180deg);
            }
          `}</style>

          {isFlashcardMode ? (
            !hasCosmoAccess ? (
              /* Elegant preview screen with an upgrade prompt for locked users */
              <div className="bg-[#0e0a1f]/80 backdrop-blur-2xl border border-[#3d1d6d]/40 rounded-3xl p-8 max-w-lg mx-auto text-center space-y-6 shadow-[0_0_40px_rgba(42,195,187,0.25)] animate-fade-in my-8 relative overflow-hidden">
                <div className="absolute -top-12 -left-12 w-32 h-32 bg-[#007472]/10 rounded-full blur-3xl pointer-events-none" />
                <div className="absolute -bottom-12 -right-12 w-32 h-32 bg-[#007472]/10 rounded-full blur-3xl pointer-events-none" />

                <div className="mx-auto w-16 h-16 rounded-full bg-gradient-to-tr from-[#2AC3BB] to-[#2AC3BB] flex items-center justify-center border border-white/10 shadow-[0_0_20px_rgba(42,195,187,0.4)] animate-bounce">
                  <Lock className="w-8 h-8 text-white" />
                </div>

                <div className="space-y-2">
                  <h3 className="text-lg font-black text-white flex items-center justify-center gap-2">
                    <span>{isAr ? 'ميزة بطاقات الاستذكار ' : 'Study Flashcards Feature '}</span>
                    <span className="text-xs bg-gradient-to-r from-amber-400 to-pink-500 text-slate-950 font-extrabold px-2 py-0.5 rounded-full uppercase tracking-wider">PREMIUM</span>
                  </h3>
                  <p className="text-xs text-slate-300 leading-relaxed max-w-md mx-auto">
                    {isAr
                      ? 'تمتع بأسلوب المذاكرة الفائقة وتدبر النظريات العلمية عبر بطاقات الاستذكار التفاعلية ثلاثية الأبعاد المدعومة بالذكاء الاصطناعي. تتوفر هذه الميزة حصرياً للمشتركين في الباقات المميزة.'
                      : 'Supercharge your preparation and master complex scientific paradigms with AI-powered interactive 3D study flashcards, exclusive to premium plan subscribers.'}
                  </p>
                </div>

                {/* Simulated Glassmorphic preview of a study card */}
                <div className="border border-white/5 bg-white/5 rounded-2xl p-5 text-right space-y-3 blur-[2px] pointer-events-none select-none my-2 relative">
                  <div className="flex justify-between text-xs text-slate-500 font-mono">
                    <span># 1</span>
                    <span>{isAr ? 'كارت الاستذكار المعلق' : 'Preview Flashcard'}</span>
                  </div>
                  <div className="h-4 bg-slate-800/80 rounded w-3/4 animate-pulse" />
                  <div className="h-3 bg-slate-800/80 rounded w-1/2 animate-pulse" />
                  <div className="h-10 bg-[#007472]/20 rounded-xl flex items-center justify-center border border-[#007472]/10 mt-4">
                    <span className="text-xs text-[#007472] dark:text-[#2AC3BB] font-extrabold">{isAr ? 'كشف الإجابة والتحليل الدقيق ' : 'Reveal Solution & Analytics '}</span>
                  </div>
                </div>

                <div className="space-y-3 pt-2">
                  <button
                    onClick={() => {
                      playChimeSound('correct');
                      // Trigger payment tab switch or route
                      window.location.hash = '#billing';
                      onGoHome();
                    }}
                    className="w-full py-3.5 bg-gradient-to-r from-[#2AC3BB] via-[#2AC3BB] to-pink-500 text-white font-black text-xs rounded-xl hover:brightness-110 shadow-lg shadow-[#007472]/35 transition-all flex items-center justify-center gap-2 cursor-pointer border border-white/10"
                  >
                    <Gem className="w-4 h-4 text-amber-300" />
                    <span>{isAr ? 'رقّ حسابك للباقة الذهبية أو الماسية لفتح الميزة ' : 'Upgrade to Gold / Diamond Plan Now '}</span>
                  </button>
                  <button
                    onClick={onGoHome}
                    className="w-full py-2.5 bg-slate-900 hover:bg-slate-800 text-slate-400 hover:text-white font-bold text-xs rounded-xl transition-all flex items-center justify-center gap-2 cursor-pointer border border-slate-800"
                  >
                    <span>{isAr ? 'العودة للاختبارات الأخرى ' : 'Return to Other Quizzes '}</span>
                  </button>
                </div>
              </div>
            ) : (
              <div className="space-y-8 animate-fade-in py-4">
              {/* Interactive Flashcard instructions & progress indicator */}
              <div className="flex flex-col sm:flex-row items-center justify-between gap-4 bg-white dark:bg-slate-900 border border-slate-100 dark:border-slate-800 p-4.5 rounded-2.5xl shadow-sm">
                <div className="space-y-1 text-center sm:text-right" style={{ textAlign: isAr ? 'right' : 'left' }}>
                  <h4 className="text-xs font-black text-slate-805 dark:text-white flex items-center justify-center sm:justify-start gap-1.5 leading-normal">
                    <BadgeCheck className="w-4 h-4 text-amber-500 animate-pulse" />
                    <span>{isAr ? 'كروت الاستذكار التفاعلية ثلاثية الأبعاد ' : 'Interactive 3D Study Flashcards'}</span>
                  </h4>
                  <p className="text-xs text-slate-500 dark:text-slate-400 font-semibold leading-normal">
                    {isAr ? 'انقر على كارت السؤال لقلبه ومعاينة الإجابة والتحليل وتدبر نظريته العلمية.' : 'Click any question card to flip and analyze the detailed scientific key solution.'}
                  </p>
                </div>
                <div className="text-xs bg-primary/10 text-primary dark:text-primary-light font-black px-3 py-1.5 rounded-xl border border-primary/20 tracking-wide font-sans">
                  {isAr ? 'الكارت' : 'Card'} <span dir="ltr">{currentFlashcardIdx + 1} / {quiz.questions.length}</span>
                </div>
              </div>

              {/* The Outer Perspective Card Box */}
              <div
                className="w-full max-w-lg mx-auto h-[350px] [perspective:1000px] cursor-pointer"
                onClick={() => {
                  setIsFlipped(!isFlipped);
                  playChimeSound('click');
                }}
              >
                {/* Inner Card Container with perspective 3D transform */}
                <div
                  className="w-full h-full relative preserve-3d"
                  style={{
                    transform: isFlipped ? 'rotateY(180deg)' : 'rotateY(0deg)',
                    transformStyle: 'preserve-3d',
                    transition: 'transform 650ms cubic-bezier(0.22, 1, 0.36, 1)',
                    willChange: 'transform'
                  }}
                >
                  {/* FRONT SIDE (Question) */}
                  <div className="absolute inset-0 w-full h-full backface-hidden rounded-x3 rounded-3xl bg-white dark:bg-slate-900 border border-slate-205 dark:border-slate-805 p-8 flex flex-col justify-between shadow-xs transition-all hover:shadow-md hover:border-slate-300 dark:hover:border-slate-700">
                    <div className="flex items-center justify-between">
 <span className="text-xs font-black uppercase text-primary dark:text-primary-light bg-primary/10 px-3 py-1 rounded-full">
                        {quiz.questions[currentFlashcardIdx].type === 'mcq'
                          ? (isAr ? ' اختيار من متعدد' : ' Multiple Choice')
                          : quiz.questions[currentFlashcardIdx].type === 'tf'
                          ? (isAr ? 'صح / خطأ' : 'True / False')
                          : (isAr ? ' سؤال مقالي' : ' Essay Question')}
                      </span>
                      <span className="text-xs font-mono font-bold text-slate-400"># {currentFlashcardIdx + 1}</span>
                    </div>

                    <div className="text-center py-4">
                      {quiz.questions[currentFlashcardIdx].imageUrl && (
                        <div className="flex justify-center mb-3">
                          <QuestionMedia
                            src={quiz.questions[currentFlashcardIdx].imageUrl}
                            alt={isAr ? 'صورة توضيحية للسؤال' : 'Question illustration'}
                            eager
                            className="max-h-28 rounded-lg border border-slate-200 dark:border-slate-800"
                            containerClassName="max-w-full"
                          />
                        </div>
                      )}
                      <h3 className="font-display font-extrabold text-lg sm:text-xl text-slate-808 dark:text-slate-100 leading-relaxed max-h-36 overflow-y-auto px-2">
                        {quiz.questions[currentFlashcardIdx].text}
                      </h3>
                    </div>

                    <div className="flex flex-col items-center gap-1 text-xs text-slate-400 font-bold border-t border-dashed border-slate-100 dark:border-slate-800 pt-4">
                      <span className="flex items-center gap-1 text-[#007472] dark:text-[#2AC3BB] animate-pulse">
                        <RefreshCw className="w-3.5 h-3.5 animate-spin" style={{ animationDuration: '4s' }} />
                        <span>{isAr ? 'انقر لقلب الكارت وكشف السر الأكاديمي ' : 'Click to flip and reveal the academic secret '}</span>
                      </span>
                    </div>
                  </div>

                  {/* BACK SIDE (Answer & Explanation) */}
                  <div className="absolute inset-0 w-full h-full backface-hidden rotate-y-180 rounded-x3 rounded-3xl bg-white dark:bg-slate-950 border border-[#007472] dark:border-[#007472]/60 p-6 sm:p-8 flex flex-col justify-between shadow-md">
                    <div className="space-y-4">
                      <div className="flex items-center justify-between">
 <span className="text-xs font-black uppercase text-emerald-600 dark:text-emerald-400 bg-emerald-50 dark:bg-emerald-950/40 px-3 py-1 rounded-full">
                          {isAr ? ' الإجابة النموذجية المرصودة' : ' Correct Model Answer'}
                        </span>
                        <span className="text-xs font-mono font-bold text-slate-400"># {currentFlashcardIdx + 1}</span>
                      </div>

                      {/* Display answer contents accurately depending on its category */}
                      <div className="p-3 bg-emerald-500/10 border border-emerald-500/10 rounded-2xl text-center">
                        <span className="text-sm font-black text-emerald-700 dark:text-emerald-400 leading-relaxed">
                          {(() => {
                            const q = quiz.questions[currentFlashcardIdx];
                            if (q.type === 'essay') {
                              return q.correctAnswer || (isAr ? 'مراجعة نموذجية بالذكاء الاصطناعي' : 'AI assessed model standard');
                            } else if (q.type === 'mcq') {
                              return q.options[q.correctIndex] || (isAr ? 'الخيار المعتمد' : 'Selected choice');
                            } else {
                              if (q.correctIndex === 0) return isAr ? 'صح / صواب' : 'True';
                              if (q.correctIndex === 1) return isAr ? 'خطأ / خطأ' : 'False';
                              return isAr ? 'تظهر الإجابة بعد حفظ المحاولة.' : 'The answer appears once the attempt is saved.';
                            }
                          })()}
                        </span>
                      </div>

                      {/* Academic explanation insights with AI integration option */}
                      <div className="space-y-1 text-right max-h-32 overflow-y-auto px-1" style={{ textAlign: isAr ? 'right' : 'left' }}>
                        <span className="text-xs font-black text-slate-400 block">{isAr ? ' التفسير والشرح الأكاديمي:' : ' Explanatory Concept Notes:'}</span>
                        <p className="text-xs text-slate-650 dark:text-slate-300 leading-relaxed font-semibold">
                          {quiz.questions[currentFlashcardIdx].explanation || (isAr
                            ? 'تم رصد الفكرة لقياس الاسترجاع والاستدلال المهاري للحدث.'
                            : 'Formulated to gauge explicit memory and cognitive reasoning recall.')}
                        </p>

                        {/* Custom lesson explanation block generated live on-demand */}
                        {aiFlashcardExplanations[quiz.questions[currentFlashcardIdx].id] && (
                          <div className="mt-3 pt-3 border-t border-slate-200 dark:border-slate-800 space-y-1">
                            <span className="text-xs uppercase font-black text-primary dark:text-primary-light block">{isAr ? ' شرح كوزمو المعلم الرقمي:' : ' Lesson by AI Tutor AI:'}</span>
                            <p className="text-xs text-slate-900 dark:text-slate-100 leading-relaxed bg-primary/5 dark:bg-primary/10 p-2.5 rounded-xl border border-primary/20 whitespace-pre-line font-medium text-right">
                              {aiFlashcardExplanations[quiz.questions[currentFlashcardIdx].id]}
                            </p>
                          </div>
                        )}
                      </div>
                    </div>

                    <div className="flex items-center justify-between border-t border-slate-100 dark:border-slate-800/80 pt-3 mt-1 gap-2">
                      <button
                        type="button"
                        onClick={(e) => {
                          e.stopPropagation(); // prevent flipping card
                          handleFetchAiFlashcardExplanation(quiz.questions[currentFlashcardIdx].id, quiz.questions[currentFlashcardIdx]);
                          playChimeSound('click');
                        }}
                        disabled={aiFlashcardLoading[quiz.questions[currentFlashcardIdx].id]}
                        className={`px-3 py-1.5 rounded-xl text-xs font-black cursor-pointer transition-all border shrink-0 flex items-center gap-1 ${
                          aiFlashcardLoading[quiz.questions[currentFlashcardIdx].id]
                            ? 'bg-primary/20 text-primary border-primary/40 animate-pulse'
                            : aiFlashcardExplanations[quiz.questions[currentFlashcardIdx].id]
                            ? 'bg-emerald-50 dark:bg-emerald-950/40 text-emerald-600 dark:text-emerald-400 border-emerald-500/20'
                            : 'bg-primary/10 text-primary dark:text-primary-light hover:bg-primary/20 border-primary/20'
                        }`}
                      >
                        <Gem className="w-3 h-3 text-primary" />
                        <span>
                          {aiFlashcardLoading[quiz.questions[currentFlashcardIdx].id]
                            ? (isAr ? 'استحضار كوزمو...' : 'Summoning AI...')
                            : aiFlashcardExplanations[quiz.questions[currentFlashcardIdx].id]
                            ? (isAr ? 'جاهز كلياً ' : 'Lesson Ready ')
                            : (isAr ? 'شرح ذكي مفصل بالـ AI ' : 'Detailed AI Lesson ')}
                        </span>
                      </button>

                      <span className="text-xs text-slate-400 font-bold block">
                        {isAr ? 'انقر للطلب مجدداً' : 'Click to flip back'}
                      </span>
                    </div>
                  </div>
                </div>
              </div>

              {/* Navigation and Actions */}
              <div className="flex items-center justify-between gap-4 max-w-sm mx-auto">
                <button
                  onClick={() => {
                    if (currentFlashcardIdx > 0) {
                      setCurrentFlashcardIdx(currentFlashcardIdx - 1);
                      setIsFlipped(false);
                      playChimeSound('click');
                    }
                  }}
                  disabled={currentFlashcardIdx === 0}
                  className="px-4 py-2.5 rounded-xl border border-slate-205 dark:border-slate-805 bg-white dark:bg-slate-900 hover:bg-slate-50 dark:hover:bg-slate-800 text-slate-700 dark:text-slate-300 disabled:opacity-30 disabled:pointer-events-none text-xs font-bold transition-all flex items-center gap-1 shadow-xs cursor-pointer"
                >
                  <ArrowRight className="w-4 h-4 text-slate-550 rtl:rotate-0 ltr:rotate-180" />
                  <span>{isAr ? 'السابق' : 'Previous'}</span>
                </button>

                <div className="flex gap-1.5 justify-center items-center flex-wrap max-w-[150px]">
                  {quiz.questions.map((_, i) => (
                    <button
                      key={i}
                      onClick={() => {
                        setCurrentFlashcardIdx(i);
                        setIsFlipped(false);
                        playChimeSound('click');
                      }}
                      className={`h-2 rounded-full transition-all ${
                        i === currentFlashcardIdx
                          ? 'w-5 bg-primary'
                          : 'w-2 bg-slate-205 dark:bg-slate-800 hover:bg-slate-300'
                      }`}
                      title={`${isAr ? 'كارت' : 'Card'} ${i + 1}`}
                    />
                  ))}
                </div>

                <button
                  onClick={() => {
                    if (currentFlashcardIdx + 1 < quiz.questions.length) {
                      setCurrentFlashcardIdx(currentFlashcardIdx + 1);
                      setIsFlipped(false);
                      playChimeSound('click');
                    }
                  }}
                  disabled={currentFlashcardIdx + 1 === quiz.questions.length}
                  className="px-4 py-2.5 rounded-xl border border-slate-205 dark:border-slate-805 bg-white dark:bg-slate-900 hover:bg-slate-50 dark:hover:bg-slate-800 text-slate-700 dark:text-slate-300 disabled:opacity-30 disabled:pointer-events-none text-xs font-bold transition-all flex items-center gap-1 shadow-xs cursor-pointer"
                >
                  <span>{isAr ? 'التالي' : 'Next'}</span>
                  <ArrowLeft className="w-4 h-4 text-slate-550 rtl:rotate-0 ltr:rotate-180" />
                </button>
              </div>
            </div>
            )
          ) : (
            <>
            {/* على الكمبيوتر (≥1024px) السؤال بيقعد في الوسط وحواليه جناحين:
                تقدم/خريطة/وقت، وماسكوت/ملاحظات/إجراءات. تحت كده الجناحين
                مخفيين والتخطيط عمود واحد زي ما كان. */}
            <div className="quiz-desktop-layout">
              <QuizProgressRail
                isAr={isAr}
                total={quiz.questions.length}
                currentIdx={currentIdx}
                progressPercent={progressPercent}
                entries={quiz.questions.map((_, i) => ({
                  answered: isQuestionAnswered(i),
                  correct: answerCorrectness(i),
                }))}
                timeLeft={timeLeft}
                timeLimit={quiz.timeLimit}
                onJump={(i) => {
                  if (i > currentIdx && !isQuestionAnswered(i)) return;
                  goToQuestion(i);
                }}
              />
              <div className="quiz-desktop-center min-w-0 space-y-4 sm:space-y-5">
              {/* Progress Details row */}
              <div className="quiz-progress-row flex items-center justify-between text-xs text-slate-500 print:hidden px-1">
                <span className="font-bold text-primary flex items-center gap-1.5">
                  <span className="w-2 h-2 rounded-full bg-primary animate-pulse" />
                  <span>{isAr ? `السؤال ${currentIdx + 1} من ${quiz.questions.length}` : `Question ${currentIdx + 1} of ${quiz.questions.length}`}</span>
                </span>
                <span className="font-mono text-xs text-slate-400 dark:text-slate-500">{progressPercent}% {isAr ? 'مكتمل' : 'completed'}</span>
              </div>
          <style>{`
            @keyframes shake-panel {
              0%, 100% { transform: translateX(0); }
              15%, 45%, 75% { transform: translateX(-8px); }
              30%, 60%, 90% { transform: translateX(8px); }
            }
            .shake-question {
              animation: shake-panel 0.45s ease-in-out;
              border-color: #EF4444 !important;
              box-shadow: 0 0 20px rgba(239, 68, 68, 0.2) !important;
            }
          `}</style>

          {/* Active Question Panel with elegant minimalist design */}
            <div
              className={`relative p-5 sm:p-8 md:p-10 rounded-[2.5rem] bg-white dark:bg-slate-900 border border-slate-200/90 dark:border-slate-800 shadow-[0_10px_35px_rgba(0,0,0,0.05)] dark:shadow-[0_16px_40px_rgba(0,0,0,0.4)] space-y-6 sm:space-y-8 transition-all duration-300 overflow-hidden ${
                hasShaken ? 'shake-question' : ''
              } ${
                isAnswersFrozen
                  ? (isDailyQuiz
                      ? 'border-2 border-primary/40 dark:border-primary/40'
                      : verdictFailed
                        ? 'border-2 border-slate-300 dark:border-slate-700'
                        : currentVerdict?.correct
                          ? 'border-2 border-emerald-500/50 dark:border-emerald-500/40 shadow-[0_8px_40px_rgba(16,185,129,0.12)]'
                          : 'border-2 border-rose-500/50 dark:border-rose-500/40 shadow-[0_8px_40px_rgba(244,63,94,0.12)]')
                  : 'hover:border-primary/40'
              }`}
            >
            {/* Live Countdowns or State Headers */}
            <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-2 sm:gap-4 pb-2 sm:pb-6">
              <div className="flex items-center gap-2">
                {quiz.timeLimit ? (
                  <QuizCountdownTimer
                    timeLeft={timeLeft}
                    totalTime={quiz.timeLimit}
                    lang={lang}
                  />
                ) : (
                  <div className="flex items-center gap-2 text-xs font-semibold text-slate-600 dark:text-slate-300 bg-slate-100 dark:bg-slate-800/80 px-3.5 py-2 rounded-full border border-slate-200 dark:border-slate-700">
                    <span className="inline-block w-2.5 h-2.5 rounded-full bg-emerald-500 animate-pulse" />
                    <span>{isAr ? 'دراسة مستمرة (مفتوح)' : 'Study Mode (Open)'}</span>
                  </div>
                )}
              </div>

              <div className="flex items-center gap-2.5">
                <QuizCompanion
                  key={currentIdx}
                  phase={companionPhase}
                  questionKey={currentIdx}
                  pickLabel={
                    currentQuestion.type !== 'essay' && Number.isInteger(userAnswers[currentIdx])
                      ? optionLabel(userAnswers[currentIdx], isAr)
                      : null
                  }
                  streak={correctStreak >= 3}
                  size={116}
                  className="quiz-companion-inline"
                />
              {currentQuestion.type === 'essay' ? (
                <span className="text-xs font-bold text-slate-600 dark:text-slate-300 tracking-wide">
                  {!isAnswersFrozen
                    ? (isAr ? 'بانتظار إجابتك' : 'Waiting for your answer')
                    : essayGrading[currentIdx]
                      ? (isAr ? 'جارٍ تصحيح الإجابة بالذكاء الاصطناعي...' : 'AI is grading your answer...')
                      : essayGradingErrors[currentIdx]
                        ? (isAr ? 'تعذر التصحيح الآلي — لم تُحتسب الإجابة' : 'Automatic grading failed — answer not scored')
                        : essayNeedsPerson(currentQuestion)
                          ? (isAr ? 'الإجابة دي محتاجة تصحيح — مفيش إجابة نموذجية في الدرس' : 'Needs grading — this lesson has no model answer')
                        : essayAssessed === null
                          ? (isAr ? 'جارٍ التحقق من الإجابة...' : 'Checking your answer...')
                          : essayAssessed
                            ? (isAr ? 'الإجابة صحيحة' : 'Correct answer')
                            : (isAr ? 'الإجابة خاطئة' : 'Incorrect answer')}
                </span>
              ) : isAnswersFrozen ? (
                <span className="text-xs font-bold text-slate-600 dark:text-slate-300 tracking-wide">
                  {isDailyQuiz
                    ? (isAr ? 'تم تسجيل إجابتك' : 'Answer recorded')
                    : verdictFailed
                      ? (isAr ? 'تعذر التحقق من الإجابة الآن — اختيارك محفوظ' : 'Could not verify your answer now — your pick is kept')
                      : currentVerdict?.pending
                        ? (isAr ? 'جارٍ التحقق من إجابتك...' : 'Checking your answer...')
                        : currentVerdict?.correct
                          ? (isAr ? 'الإجابة صحيحة' : 'Correct answer')
                          : (isAr ? 'الإجابة خاطئة' : 'Incorrect answer')}
                </span>
              ) : (
                <span className="text-xs font-bold text-[#007472] dark:text-[#2AC3BB] tracking-wide">
                  {isAr ? 'بانتظار إجابتك' : 'Waiting for your answer'}
                </span>
              )}
              </div>
            </div>

            <h3
              dir={textDir(currentQuestion.text)}
              style={textDir(currentQuestion.text) === 'ltr' ? { textAlign: 'left' } : undefined}
              className="font-display font-black text-xl sm:text-3xl text-slate-950 dark:text-white leading-[1.4] sm:leading-[1.6] text-right md:text-center z-10 relative tracking-tight selection:bg-[#007472]/20"
            >
              {currentQuestion.text}
            </h3>

            {currentQuestion.imageUrl && (
              <div className="flex justify-center my-2 sm:my-4">
                <QuestionMedia
                  src={currentQuestion.imageUrl}
                  alt={isAr ? 'صورة توضيحية للسؤال' : 'Question illustration'}
                  eager
                  className="max-h-72 rounded-2xl border border-slate-200 dark:border-slate-700 shadow-xs"
                  containerClassName="w-full max-w-3xl"
                />
              </div>
            )}

            {/* Answer Feedbacks UI with instant transitions */}
            {currentQuestion.type === 'essay' ? (
              <div className="space-y-6 text-right font-sans" dir="rtl">
                {!isAnswersFrozen ? (
                  <div className="space-y-3">
                    <label className="text-xs font-bold text-slate-500 dark:text-slate-400">صغ جوابك المقالي في الصندوق التالي:</label>
                    <textarea
                      value={essayAnswerText}
                      onChange={(e) => setEssayAnswerText(e.target.value)}
                      placeholder="ابدأ في كتابة الإجابة المقترحة هنا..."
                      rows={5}
                      className="w-full p-4 rounded-2xl bg-slate-50 dark:bg-slate-900 border border-slate-200 dark:border-slate-800 outline-none focus:border-primary text-sm font-medium text-slate-800 dark:text-slate-100 transition-all text-right shadow-inner"
                    />
                    <button
                      type="button"
                      disabled={!essayAnswerText.trim()}
                      onClick={() => {
                        // Same lock as a picked option: a written answer
                        // already committed for this question is final.
                        if (essayAnswers[currentIdx]?.trim()) {
                          setEssayAnswerText(essayAnswers[currentIdx]);
                          setEssayAssessed(essayAssessments[currentIdx] ?? null);
                          setIsAnswersFrozen(true);
                          return;
                        }
                        const nextAnswers = [...essayAnswers];
                        nextAnswers[currentIdx] = essayAnswerText.trim();
                        setEssayAnswers(nextAnswers);
                        setIsAnswersFrozen(true);
                        pickedAtRef.current[currentIdx] = performance.now();
                        setEssayAssessed(null);
                        void gradeEssayAnswer(currentIdx, currentQuestion, essayAnswerText.trim());
                      }}
                      className="w-full py-4 bg-primary hover:bg-primary-hover disabled:opacity-40 text-white font-bold rounded-2xl transition-all flex items-center justify-center gap-2 cursor-pointer shadow-md"
                    >
                      <CheckCircle2 className="w-5 h-5" />
                      <span>
                        {quiz?.essayGradingMode === 'ai'
                          ? (isAr ? 'إرسال الإجابة وتصحيحها' : 'Submit & Grade Answer')
                          : (isAr ? 'تأكيد وحفظ الإجابة المقالية ' : 'Confirm & Save Written Answer ')}
                      </span>
                    </button>
                  </div>
                ) : (
                  <div className="space-y-5 animate-fade-in text-right">
                    <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                      <div className="p-4 rounded-xl bg-slate-50 dark:bg-slate-900/60 border border-slate-200/60 dark:border-slate-800 space-y-1.5">
                        <span className="text-xs font-bold text-primary bg-primary/10 px-2 py-0.5 rounded">إجابتك المكتوبة:</span>
                        <p className="text-xs text-slate-705 dark:text-slate-300 whitespace-pre-wrap leading-relaxed">{essayAnswerText || 'لا توجد إجابة مكتوبة.'}</p>
                      </div>
                      {quiz?.essayGradingMode === 'ai' ? (
                        <div className="p-4 rounded-xl bg-emerald-50/50 dark:bg-emerald-950/10 border border-emerald-150 dark:border-emerald-900 space-y-1.5">
                          <span className="text-xs font-bold text-emerald-700 dark:text-emerald-400 bg-emerald-50 dark:bg-emerald-950/40 px-2 py-0.5 rounded">الجواب النموذجي المرصود بالذكاء الاصطناعي:</span>
                          <p className="text-xs text-slate-800 dark:text-slate-205 whitespace-pre-wrap leading-relaxed font-semibold">{currentQuestion.correctAnswer || 'لم يرفق منشئ الاختبار إجابة نموذجية؛ سيقيّم كوزمو إجابتك اعتمادًا على نص السؤال.'}</p>
                        </div>
                      ) : (
                        <div className="p-4 rounded-xl bg-amber-50/60 dark:bg-amber-950/20 border border-amber-200/60 dark:border-amber-900/30 space-y-1.5">
                          <span className="text-xs font-bold text-amber-700 dark:text-amber-400 bg-amber-100 dark:bg-amber-900/40 px-2 py-0.5 rounded">
                            {isAr ? 'حالة التصحيح: بانتظار مراجعة المنشئ ⏳' : 'Status: Pending Creator Review ⏳'}
                          </span>
                          <p className="text-xs text-slate-800 dark:text-slate-200 leading-relaxed font-semibold">
                            {isAr
                              ? 'تم حفظ إجابتك بنجاح. ستتم مراجعتها وتصحيحها ورصد الدرجة يدويًا من قِبل منشئ الاختبار.'
                              : 'Your answer is recorded. It will be reviewed and graded manually by the creator.'}
                          </p>
                        </div>
                      )}
                    </div>

                    {quiz?.essayGradingMode === 'ai' && (
                      <EssayGradingStatus
                        isArabic={isAr}
                        isLoading={essayGrading[currentIdx]}
                        isAssessed={essayAssessed}
                        error={essayGradingErrors[currentIdx]}
                      />
                    )}
                  </div>
                )}
              </div>
            ) : (
              <div className="grid grid-cols-1 gap-2 sm:gap-2.5">
                {currentQuestion.options.map((option, oIdx) => {
                  const isSelected = selectedIdx === oIdx;
                  // Only the picked option is judged during feedback, and the judgement is
                  // the server's. Comparing against the payload's correctIndex painted a
                  // guest's correct pick rose under a header that said it was right.
                  const isCorrect = isSelected && currentVerdict?.correct === true;
                  // A miss also reveals the right option: the server sends it with the
                  // verdict, so the answer is painted in the same frame as "wrong".
                  const isRevealedCorrect = serverRevealedIndex !== null
                    && currentVerdict?.correct === false
                    && oIdx === serverRevealedIndex;
                  const showFeedback = isAnswersFrozen && !verdictFailed;
                  // The verdict is still in flight. The pick is kept and
                  // highlighted, but nothing is claimed about it yet: rose here
                  // told the learner "wrong" for the moment before the server
                  // answered, and a cross is a verdict the server has not given.
                  const isPending = currentVerdict?.pending === true;
                  const letterBadge = (
                    <span className="flex items-center justify-center w-8 h-8 rounded-full bg-slate-50 dark:bg-slate-800 text-slate-400 dark:text-slate-500 text-xs font-bold border border-slate-100 dark:border-slate-700/50 transition-colors group-hover:border-primary group-hover:text-primary">
                      {optionLabel(oIdx, isAr)}
                    </span>
                  );

                  let optClass = 'border-2 border-slate-200 dark:border-slate-800 bg-slate-50/90 dark:bg-slate-900/60 hover:bg-white dark:hover:bg-slate-800/80 text-slate-950 dark:text-white hover:border-[#007472] dark:hover:border-[#2AC3BB] shadow-xs';

                  if (showFeedback) {
                    if (isDailyQuiz && !isDailyResultVerified) {
                      // Daily quizzes keep the answer key private until the
                      // server verifies the submission. Do not label the
                      // selected option as wrong while correctIndex is -1.
                      optClass = isSelected
                        ? 'border-primary bg-primary/10 text-primary dark:border-primary/70 dark:bg-primary/20 dark:text-primary-light border-2 backdrop-blur-md shadow-md shadow-primary/10'
                        : 'opacity-40 border-slate-100 bg-transparent text-slate-400 dark:border-slate-800 border';
                    } else if (isPending) {
                      optClass = isSelected
                        ? 'border-primary bg-primary/10 text-primary dark:border-primary/70 dark:bg-primary/20 dark:text-primary-light border-2 backdrop-blur-md shadow-md shadow-primary/10'
                        : 'opacity-40 border-slate-100 bg-transparent text-slate-400 dark:border-slate-800 border';
                    } else if (isCorrect || isRevealedCorrect) {
                      optClass = 'border-emerald-500 bg-emerald-50/70 text-emerald-800 dark:bg-emerald-950/40 dark:border-emerald-500/70 dark:text-emerald-300 border-2 backdrop-blur-md shadow-md shadow-emerald-500/10';
                    } else if (isSelected) {
                      optClass = 'border-rose-500 bg-rose-50/70 text-rose-800 dark:bg-rose-950/40 dark:border-rose-500/70 dark:text-rose-300 border-2 backdrop-blur-md shadow-md shadow-rose-500/10';
                    } else {
                      optClass = 'opacity-40 border-slate-100 bg-transparent text-slate-400 dark:border-slate-800 border';
                    }
                    if (isAnswersFrozen && verdictFailed && isSelected) {
                      optClass = 'border-2 border-slate-400 bg-slate-100/70 text-slate-700 dark:border-slate-600 dark:bg-slate-800/60 dark:text-slate-200';
                    }
                  }

                  return (
                    <button
                      key={oIdx}
                      disabled={isAnswersFrozen}
                      onClick={() => handleSelectOption(oIdx)}
                      className={`group relative flex min-h-12 items-center p-3 sm:p-4 rounded-2xl text-sm font-semibold text-right transition-all duration-200 cursor-pointer ${optClass} overflow-hidden shadow-2xs hover:shadow-xs active:scale-[0.99]`}
                    >
                      <div
                        dir={textDir(option)}
                        style={textDir(option) === 'ltr' ? { textAlign: 'left', paddingLeft: '4rem', paddingRight: '0.25rem' } : undefined}
                        className="flex-1 pr-1 pl-10 leading-relaxed font-semibold"
                      >
                        {option}
                      </div>

                      {/* Letter badge or Feedback Icon */}
                      <div className="absolute left-6 flex items-center justify-center">
                        {showFeedback ? (
                          <>
                            {isDailyQuiz && !isDailyResultVerified && isSelected
                              ? <Loader2 className="w-5 h-5 animate-spin text-primary" />
                              : isPending
                                ? isSelected && letterBadge
                                : isCorrect || isRevealedCorrect
                                  ? <CheckCircle2 className="w-5 h-5 text-emerald-500 animate-bounce" />
                                  : isSelected && <XCircle className="w-5 h-5 text-rose-500 shadow-sm" />}
                          </>
                        ) : (
                          letterBadge
                        )}
                      </div>
                    </button>
                  );
                })}
              </div>
            )}

            {/* Interactive Answer explanation segment */}

              {isAnswersFrozen && (
                <div



                  className="pt-4 border-t border-slate-100 dark:border-slate-800 space-y-2.5 text-right sm:pt-6 sm:space-y-3"
                >
                  <div className="flex items-center gap-2 justify-start text-xs font-semibold tracking-wide text-slate-400 dark:text-slate-500 uppercase">
                    <Gem className="w-4 h-4 text-primary" />
                    <span>توضيح الإجابة</span>
                  </div>
                  {showCorrectAnswerLine && (
                    <p className="flex items-start gap-2 rounded-xl bg-emerald-50/80 px-3 py-2 text-sm font-bold text-emerald-800 dark:bg-emerald-950/30 dark:text-emerald-300">
                      <CheckCircle2 className="mt-0.5 h-4 w-4 shrink-0" />
                      <span>{isAr ? 'الإجابة الصحيحة: ' : 'Correct answer: '}{revealedAnswerText}</span>
                    </p>
                  )}
                  <p className="text-sm font-medium text-slate-700 dark:text-slate-300 leading-relaxed">
                    {revealedExplanation || currentQuestion.explanation || (isAr ? 'مفيش شرح محفوظ للسؤال ده.' : 'No explanation is stored for this question.')}
                  </p>

                  {/* AI-powered deeper explanation on demand — same engine used in
                      flashcard mode, wired here so it's available during a normal
                      quiz attempt too, not just review. */}
                  {!hasCosmoAccess ? (
                    <button
                      type="button"
                      onClick={() => {
                        window.location.hash = '#billing';
                        onGoHome();
                      }}
                      className="mt-1 inline-flex items-center gap-1.5 rounded-full border border-amber-400/20 bg-amber-500/10 px-3 py-1.5 text-xs font-bold text-amber-500 transition-colors hover:bg-amber-500/20"
                    >
                      <Lock className="h-3.5 w-3.5" />
                      <span>{isAr ? 'شرح كوزمو للمشتركين فقط — الترقية' : 'Cosmo explanation is for paid members — Upgrade'}</span>
                    </button>
                  ) : aiFlashcardExplanations[currentQuestion.id] ? (
                    <div className="mt-3 space-y-1.5 rounded-xl border border-primary/20 bg-primary/5 p-3">
                      <div className="flex items-center gap-1.5 text-xs font-bold text-primary">
                        <Gem className="h-3.5 w-3.5" />
                        <span>{isAr ? 'شرح كوزمو' : "AI's Explanation"}</span>
                      </div>
                      <p className="whitespace-pre-wrap text-sm leading-relaxed text-slate-700 dark:text-slate-300">
                        {aiFlashcardExplanations[currentQuestion.id]}
                      </p>
                    </div>
                  ) : (
                    <button
                      type="button"
                      onClick={() => handleFetchAiFlashcardExplanation(currentQuestion.id, currentQuestion)}
                      disabled={!!aiFlashcardLoading[currentQuestion.id]}
                      className="mt-1 inline-flex items-center gap-1.5 rounded-full bg-primary/10 px-3 py-1.5 text-xs font-bold text-primary transition-colors hover:bg-primary/20 disabled:opacity-60"
                    >
                      <Gem className={`h-3.5 w-3.5 ${aiFlashcardLoading[currentQuestion.id] ? 'animate-pulse' : ''}`} />
                      {aiFlashcardLoading[currentQuestion.id]
                        ? (isAr ? 'كوزمو بيفكر...' : 'AI is thinking...')
                        : (isAr ? ' اشرحلي أكتر مع كوزمو' : ' Explain more with AI')}
                    </button>
                  )}
                </div>
              )}

          </div>
              </div>

              <QuizCompanionRail
                isAr={isAr}
                quizId={quizId}
                currentIdx={currentIdx}
                phase={companionPhase}
                streak={correctStreak}
                canAdvance={isAnswersFrozen}
                advanceHint={currentQuestion.type === 'essay'
                  ? (isAr ? 'أكّد إجابتك المقالية عشان تكمّل' : 'Confirm your written answer to continue')
                  : undefined}
                isLast={currentIdx + 1 === quiz.questions.length}
                onNext={handleNextQuestion}
                onOpenOverview={() => setIsQuestionsOverviewOpen(true)}
                onToggleZen={() => setIsZenMode(true)}
              />
            </div>


          {/* Action button bar — Fixed to bottom for instant accessibility on mobile and desktop */}
          <div
            style={{ position: 'fixed', bottom: 0, left: 0, right: 0 }}
            className="quiz-action-bar fixed bottom-0 inset-x-0 z-40 bg-white/80 dark:bg-slate-900/80 backdrop-blur-2xl border-t border-white/60 dark:border-white/10 shadow-[0_-8px_30px_rgba(0,0,0,0.08)] dark:shadow-[0_-8px_30px_rgba(0,0,0,0.35)] transition-all print:hidden sticky bottom-2"
          >
            <div className="mx-auto max-w-3xl px-3 sm:px-4 py-2.5 sm:py-3 flex items-center justify-between gap-3">
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => setIsQuestionsOverviewOpen(true)}
                  className="flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-bold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800/80 border border-slate-200/80 dark:border-slate-800 transition-colors cursor-pointer"
                  title={isAr ? 'عرض قائمة الأسئلة' : 'View questions list'}
                >
                  <LayoutGrid className="w-4 h-4 text-primary" />
                  <span>{isAr ? `السؤال ${currentIdx + 1} من ${quiz.questions.length}` : `Question ${currentIdx + 1} of ${quiz.questions.length}`}</span>
                </button>
              </div>

              <div className="flex items-center gap-2">
                {isAnswersFrozen ? (
                  <button
                    onClick={handleNextQuestion}
                    className="flex min-h-12 items-center gap-2 rounded-2xl bg-[#EE8361] hover:brightness-110 px-6 sm:px-8 py-3 text-sm font-black text-[#14100c] shadow-lg shadow-[#EE8361]/25 hover:-translate-y-0.5 active:scale-[0.98] transition-all cursor-pointer"
                  >
                    <span>{currentIdx + 1 === quiz.questions.length ? (isAr ? 'إنهاء وحساب الدرجة' : 'Finish & Calculate Score') : (isAr ? 'السؤال التالي' : 'Next Question')}</span>
                    <ArrowLeft className="w-4 h-4 rtl:rotate-0 ltr:rotate-180" />
                  </button>
                ) : currentQuestion.type === 'essay' ? (
                  // An essay has nothing to choose, so the old line told a student to pick an answer
                  // while the way forward was hidden behind a button they had to find. The footer now
                  // says what to do and shows the next step, disabled until the answer is confirmed.
                  <div className="flex flex-col items-end gap-1.5">
                    <span className="text-xs font-bold text-slate-500 dark:text-slate-400">
                      {quiz?.essayGradingMode === 'ai'
                        ? (isAr ? 'اكتب إجابتك في المساحة فوق، واضغط «إرسال الإجابة وتصحيحها» عشان تكمّل.' : 'Write your answer above, then press "Submit & Grade Answer" to continue.')
                        : (isAr ? 'اكتب إجابتك في المساحة فوق، واضغط «تأكيد وحفظ الإجابة المقالية» عشان تكمّل.' : 'Write your answer above, then press "Confirm & Save Written Answer" to continue.')}
                    </span>
                    <button
                      type="button"
                      disabled
                      className="flex min-h-12 cursor-not-allowed items-center gap-2 rounded-2xl bg-[#EE8361]/40 px-6 py-3 text-sm font-black text-[#14100c]/60 shadow-none"
                    >
                      <span>{currentIdx + 1 === quiz.questions.length ? (isAr ? 'إنهاء وحساب الدرجة' : 'Finish & Calculate Score') : (isAr ? 'السؤال التالي' : 'Next Question')}</span>
                      <ArrowLeft className="w-4 h-4 rtl:rotate-0 ltr:rotate-180" />
                    </button>
                  </div>
                ) : (
                  <div className="flex min-h-12 items-center px-4 py-2 text-xs font-semibold text-slate-400 dark:text-slate-500">
                    <span>{isAr ? 'اختر إجابة للمتابعة' : 'Select an answer to proceed'}</span>
                  </div>
                )}
              </div>
            </div>
          </div>

          </>
          )}
        </div>
      ) : isDailyQuiz && !isDailyResultVerified ? (
        <div className="mx-auto max-w-xl rounded-3xl border border-primary/20 bg-white p-8 text-center shadow-sm dark:bg-slate-900">
          <RefreshCw className="mx-auto h-10 w-10 animate-spin text-primary" />
          <h3 className="mt-4 text-xl font-black text-slate-800 dark:text-slate-100">{isAr ? 'جارٍ تصحيح التحدي اليومي' : 'Verifying your daily challenge'}</h3>
          <p className="mt-2 text-sm leading-relaxed text-slate-500 dark:text-slate-400">{isAr ? 'يتم حساب الدرجة والنقاط على الخادم. لن تظهر الإجابات الصحيحة قبل اعتماد المحاولة.' : 'Your score and rewards are being calculated securely on the server.'}</p>
          {saveError && <div className="mt-5 space-y-3"><p className="text-sm font-semibold text-rose-600">{saveError}</p><button type="button" onClick={() => void handleSaveResult()} disabled={isSubmittingReview} className="rounded-xl bg-primary px-5 py-2.5 text-sm font-bold text-white disabled:opacity-50">{isSubmittingReview ? (isAr ? 'جارٍ إعادة المحاولة...' : 'Retrying...') : (isAr ? 'إعادة محاولة التصحيح' : 'Retry verification')}</button></div>}
        </div>
      ) : (
        /* Completed Results Screen Panel */
        <div className="space-y-8 animate-fade-in print:bg-white print:p-0">
          {attemptSaveError && (
            <div role="alert" className="flex flex-col gap-3 rounded-2xl border border-rose-400/45 bg-rose-500/10 p-4 text-xs font-semibold leading-6 text-rose-700 dark:text-rose-200 sm:flex-row sm:items-center sm:justify-between">
              <p>{attemptSaveError}</p>
              <button
                type="button"
                onClick={() => void (isGuest ? saveGuestAttempt() : handleSaveResult())}
                disabled={isSubmittingReview}
                className="shrink-0 rounded-xl bg-rose-600 px-4 py-2 text-xs font-black text-white transition-colors hover:bg-rose-500 disabled:opacity-50"
              >
                {isSubmittingReview
                  ? (isAr ? 'جارٍ إعادة المحاولة...' : 'Retrying...')
                  : (isAr ? 'أعد المحاولة' : 'Retry saving')}
              </button>
            </div>
          )}

          {/* Circular Graph and scores info card */}
          <div className="relative bg-white dark:bg-slate-800 border border-slate-100 dark:border-slate-800 p-8 sm:p-12 rounded-3xl shadow-sm text-center space-y-6 print:border-none print:shadow-none">
            {/* A burst around the card, not a curtain over the page: the layer is the card plus a
                margin, so the score stays readable through the paper. It unmounts with this
                screen, which is what frees the canvas. */}
            <QuizResultConfetti celebrate={isPassingResult} celebrationKey={celebrationKey} className="-inset-x-6 -top-40 -bottom-20 z-20 print:hidden" />

            <div className="space-y-2">
              {/* The pass check belongs to a pass. A failed attempt used to carry it too, above
                  "0%" and "not enough / retake" - the card congratulating the member it had just
                  marked as failing. Each state now draws its own mark and its own words. */}
              <div className="flex justify-center">
                <CosmoMascot
                  state={
                    resultHeadline.icon === 'pass'
                      ? reportPercent !== null && reportPercent >= 90
                        ? 'success'
                        : 'win'
                      : resultHeadline.icon === 'verifying'
                        ? 'thinking'
                        : resultHeadline.icon === 'pending' || resultHeadline.icon === 'saved'
                          ? 'sleep'
                          : attemptHasNoAnswers
                            ? 'empty'
                            : 'lose'
                  }
                  size={148}
                />
              </div>
              <h3 className="font-display font-extrabold text-2xl text-slate-800 dark:text-slate-100">
                <ShinyText text={resultHeadline.title} speed={3} />
              </h3>
              <p className="text-xs text-slate-500 dark:text-slate-400">"{quiz.title}"</p>
            </div>

            {/* Score circle layout */}
            {hasPendingManualEssay ? (
              <div className="space-y-4">
                <div className="relative mx-auto w-32 h-32 flex items-center justify-center rounded-full bg-amber-500/10 dark:bg-amber-950/20 border-4 border-amber-500">
                  <div className="text-center">
                    <span className="font-display font-black text-2xl text-amber-500 block">
                      <span dir="ltr">{isDisplayedScoreReady ? <CountUp to={displayedScore} duration={1.2} separator="," /> : '—'} / {objectiveQuestionCount}</span>
                    </span>
                    <span className="text-xs text-slate-500 dark:text-slate-400 font-medium block">
                      {isAr ? 'درجة الموضوعي' : 'Objective Score'}
                    </span>
                  </div>
                </div>

                <div className="p-4 rounded-2xl bg-amber-500/10 border border-amber-500/30 text-amber-800 dark:text-amber-200 text-center space-y-1.5 max-w-md mx-auto">
                  <div className="flex items-center justify-center gap-2 font-black text-sm">
                    <span className="text-base">⏳</span>
                    <span>{isAr ? 'حالة النتيجة: بانتظار مراجعة وتصحيح المنشئ' : 'Status: Pending Creator Review'}</span>
                  </div>
                  <p className="text-xs leading-relaxed opacity-95">
                    {isAr
                      ? `تم تسليم الاختبار وحفظ إجاباتك بنجاح. سيقوم صانع الاختبار أو المعلم بمراجعة أسئلتك المقالية ورصد النتيجة النهائية.`
                      : 'Your attempt has been submitted. The creator will review and grade your essay answers.'}
                  </p>
                </div>
              </div>
            ) : (
              <div className="space-y-4">
                <div className="relative mx-auto w-32 h-32 flex items-center justify-center rounded-full bg-primary-light/50 dark:bg-slate-900 border-4 border-primary">
                  <div className="text-center">
                    <span className="font-display font-black text-3xl text-primary block">
                      {isDisplayedScoreReady ? <CountUp to={Math.round((displayedScore / quiz.questions.length) * 100)} suffix="%" duration={1.5} /> : '—'}
                    </span>
                    <span className="text-xs text-slate-500 dark:text-slate-400 font-medium">
                      {isDisplayedScoreReady ? (
                        <>
                          <CountUp to={displayedScore} duration={1} separator="," /> {isAr ? `من أصل ${quiz.questions.length} صحيح` : `of ${quiz.questions.length} correct`}
                        </>
                      ) : attemptHasNoAnswers ? (
                        <>{isAr ? 'لا توجد إجابات محفوظة لهذه المحاولة' : 'No answers were recorded for this attempt'}</>
                      ) : (
                        <>
                          <Loader2 className="mx-auto mb-1 h-3.5 w-3.5 animate-spin text-primary" />
                          {isAr ? 'جارٍ اعتماد الدرجة من الخادم' : 'Final score is being verified by the server'}
                        </>
                      )}
                    </span>
                  </div>
                </div>

                {/* User score assessment feedback banner */}
                <div className="max-w-md mx-auto text-xs text-slate-500 dark:text-slate-400 leading-relaxed">
                  {attemptHasNoAnswers && !isDisplayedScoreReady ? (
                    <span className="p-2 py-1.5 rounded-xl bg-amber-50 dark:bg-amber-500/10 text-amber-700 dark:text-amber-300 font-bold block">{isAr ? 'المحاولة دي محفوظة من غير إجابات، فمفيش درجة تتسجل عليها. اضغط «إعادة الامتحان» تحت عشان تبدأ محاولة جديدة وتتسجل نتيجتها.' : 'This attempt was saved without any answers, so there is no score to record. Use Retake below to start a fresh attempt.'}</span>
                  ) : !isDisplayedScoreReady ? (
                    <span className="p-2 py-1.5 rounded-xl bg-primary-light dark:bg-primary/20 text-primary font-bold block">{isAr ? 'تم حفظ المحاولة، جارٍ اعتماد الدرجة النهائية...' : 'Attempt saved, verifying the final score...'}</span>
                  ) : displayedScore === quiz.questions.length ? (
                    <span className="p-2 py-1.5 rounded-xl bg-emerald-50 dark:bg-emerald-950/20 text-emerald-600 font-bold block">علامة كاملة وممتازة! أنت خبير ومتقن لهذا الموضوع بالكامل. </span>
                  ) : displayedScore >= (quiz.questions.length * 3) / 4 ? (
                    <span className="p-2 py-1.5 rounded-xl bg-primary-light dark:bg-primary/20 text-primary font-bold block">نتيجة مميزة جداً! استمر في التعلم والدراسة لتسجيل الدرجة النهائية. </span>
                  ) : displayedScore >= quiz.questions.length / 2 ? (
                    <span className="p-2 py-1.5 rounded-xl bg-primary-light dark:bg-primary/20 text-primary font-bold block">نتيجة جيدة، راجع الإجابات الخاطئة وكرر المحاولة لتصل للدرجة النهائية. </span>
                  ) : (
                    <span className="p-2 py-1.5 rounded-xl bg-red-50 dark:bg-red-950/20 text-red-600 font-bold block">تحتاج مراجعة: راجع الإجابات الخاطئة وشرحها ثم أعد المحاولة. </span>
                  )}
                </div>
              </div>
            )}

            <button
              type="button"
              onClick={() => setIsReviewMode((current) => !current)}
              className="mx-auto flex w-full max-w-xs items-center justify-center gap-2 rounded-2xl border border-primary/30 bg-primary/10 px-5 py-3 text-sm font-black text-primary transition hover:bg-primary/15 print:hidden"
            >
              <FileText className="h-4 w-4" />
              <span>{isReviewMode ? (isAr ? 'إخفاء المراجعة' : 'Hide review') : (isAr ? 'مراجعة الإجابات وتعديلها' : 'Review and edit answers')}</span>
            </button>

            {isReviewMode && (
              <div className="mx-auto w-full max-w-2xl space-y-4 rounded-3xl border border-primary/15 bg-[color-mix(in_srgb,var(--app-surface-tint)_82%,transparent)] p-4 text-right shadow-sm sm:p-6 print:hidden">
                <div className="flex flex-wrap items-center justify-between gap-2 border-b border-[var(--app-border)] pb-3">
                  <div>
                    <h4 className="text-base font-black text-[var(--app-text)]">{isAr ? 'مراجعة كل الإجابات' : 'Review all answers'}</h4>
                    <p className="mt-1 text-xs theme-muted">{isAr ? 'المراجعة هنا للقراءة فقط بعد حفظ المحاولة.' : 'Review is read-only after the attempt is saved.'}</p>
                  </div>
                  
                </div>
                {quiz.questions.map((question, questionIndex) => (
                  <div key={question.id || questionIndex} className="theme-surface rounded-2xl border p-4 shadow-sm">
                    <div className="mb-3 flex items-start gap-2">
                      <span className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-primary/10 text-xs font-black text-primary">{questionIndex + 1}</span>
                      <p className="text-sm font-bold leading-6 text-[var(--app-text)]">{question.text}</p>
                    </div>
                    {question.type === 'essay' ? (
                      <textarea
                        value={essayAnswers[questionIndex] || ''}
                        onChange={(event) => handleReviewEssay(questionIndex, event.target.value)}
                        rows={3}
                        className="glass-input w-full rounded-xl p-3 text-sm"
                        placeholder={isAr ? 'اكتب إجابتك هنا...' : 'Write your answer here...'}
                      />
                    ) : (
                      <div className="grid gap-2">
                        {(question.options || []).map((option, optionIndex) => (
                          <button
                            key={`${question.id || questionIndex}-${optionIndex}`}
                            type="button"
                            onClick={() => handleReviewChoice(questionIndex, optionIndex)}
                            className={`rounded-xl border px-3 py-2.5 text-right text-xs font-semibold transition ${userAnswers[questionIndex] === optionIndex ? 'border-primary bg-primary/10 text-primary' : 'border-[var(--app-border)] bg-[var(--app-surface-raised)] text-[var(--app-text)] hover:border-primary/40'}`}
                          >
                            {option}
                          </button>
                        ))}
                      </div>
                    )}
                  </div>
                ))}
              </div>
            )}

            {hasRatedQuiz && (
              <button
                type="button"
                onClick={handleFinalSubmitAndExit}
                className="w-full max-w-xs mx-auto py-3 rounded-2xl bg-emerald-600 hover:bg-emerald-500 text-white font-black text-xs flex items-center justify-center gap-2 cursor-pointer transition-all active:scale-95 print:hidden"
              >
                <CheckCircle2 className="w-4 h-4" />
                <span>{isAr ? 'خروج والعودة للصفحة الرئيسية' : 'Exit to home'}</span>
              </button>
            )}

            {/* Print or Direct PDF actions */}
            <div className="flex flex-wrap items-center justify-center gap-3 pt-2 print:hidden">
              <button
                onClick={handleExportPDF}
                disabled={isGeneratingPdf}
                className="flex items-center gap-1.5 px-4.5 py-2.5 rounded-xl bg-primary hover:bg-primary-hover disabled:bg-slate-400 text-white font-bold text-xs shadow-xs transition-with duration-150 cursor-pointer active:scale-95"
              >
                {isGeneratingPdf ? (
                  <>
                    <RefreshCw className="w-4 h-4 animate-spin" />
                    <span>جاري التصدير...</span>
                  </>
                ) : (
                  <>
                    <Download className="w-4 h-4" />
                    <span>تصدير PDF</span>
                  </>
                )}
              </button>

              <button
                onClick={handlePrintQuiz}
                className="flex items-center gap-1.5 px-4.5 py-2.5 rounded-xl bg-slate-50 dark:bg-slate-700 text-slate-600 dark:text-slate-300 font-semibold text-xs border border-slate-200/50 dark:border-slate-600 transition-colors cursor-pointer"
              >
                <Printer className="w-4 h-4" />
                <span>طباعة ورقة الأسئلة</span>
              </button>

              {onShareQuiz && (
                <button
                  onClick={() => onShareQuiz(quiz.id, quiz.title, quiz.description)}
                  className="flex items-center gap-1.5 px-4.5 py-2.5 rounded-xl bg-primary/10 dark:bg-primary-dark/25 text-primary dark:text-primary font-bold text-xs border border-primary/20 transition-colors cursor-pointer hover:bg-primary/20 dark:hover:bg-primary-dark/40"
                  title="نشر ومشاركة"
                >
                  <Share2 className="w-4 h-4" />
                  <span>مشاركة الاختبار ونشره للعامة</span>
                </button>
              )}

              {/* Story Card Modal Trigger */}
              <button
                type="button"
                onClick={() => setIsStoryModalOpen(true)}
                className="flex items-center gap-1.5 px-4.5 py-2.5 rounded-xl bg-[#EE8361] text-[#14100c] font-bold text-xs shadow-md shadow-[#007472]/20 transition-all hover:brightness-110 cursor-pointer active:scale-98"
                title={isAr ? 'مشاركة النتيجة كـ Story' : 'Share as Story'}
              >
                <Gem className="w-4 h-4 text-[#FCF6EE]" />
                <span>{isAr ? 'بطاقة الستوري (Story Card)' : 'Share as Story'}</span>
              </button>
            </div>

          </div>

          {!hasRatedQuiz && !isGuest && (
          <>
          {/* Ratings & Star review submissions panel */}
          <div className="theme-surface border-2 border-primary/20 p-6 sm:p-8 rounded-3xl shadow-lg shadow-primary/10 space-y-6 text-center select-none relative overflow-hidden print:hidden">
            {/* Ambient Background Glows */}
            <div className="absolute top-0 right-0 w-32 h-32 bg-primary/10 rounded-full blur-2xl pointer-events-none" />
            <div className="absolute bottom-0 left-0 w-32 h-32 bg-primary/5 rounded-full blur-2xl pointer-events-none" />

            <div className="space-y-2">
              <div className="inline-flex items-center justify-center w-12 h-12 rounded-full bg-[#EE8361]/15 text-[#EE8361]">
                <Star className="w-6 h-6 fill-[#EE8361] text-[#EE8361]" />
              </div>
              <h4 className="font-display font-black text-lg text-[var(--app-text)] tracking-tight">
                {isAr ? 'شاركنا رأيك في الاختبار (اختياري) ' : 'Share your quiz feedback (optional) '}
              </h4>
              <p className="text-xs theme-muted max-w-md mx-auto leading-relaxed">
                {isAr
                  ? 'تم حفظ الدرجة تلقائياً عند الإجابة عن آخر سؤال. يمكنك إضافة تقييم أو التسليم والإنهاء مباشرة.'
                  : 'Your score was saved automatically after the last answer. Add feedback or submit and finish directly.'}
              </p>
            </div>

            {/* Neon Stars selection */}
            <div className="flex items-center justify-center gap-3.5 py-2">
              {[1, 2, 3, 4, 5].map((star) => {
                const isSelected = star <= selectedRating;
                return (
                  <button

                    onClick={() => {
                      playChimeSound('click');
                      setSaveError(null);
                      setSelectedRating(star);
                    }}
                    className="transform transition-all duration-150 hover:scale-130 active:scale-95 cursor-pointer relative group"
                  >
                    <Star
                      className={`w-9 h-9 sm:w-11 sm:h-11 transition-all duration-300 ${
                        isSelected
                          ? 'text-amber-400 fill-amber-400 filter drop-shadow-[0_0_12px_rgba(245,158,11,0.85)]'
                          : 'text-slate-650 hover:text-[#b175ff]'
                      }`}
                    />
                    {isSelected && (
                      <span className="absolute inset-0 bg-amber-400 rounded-full filter blur-md opacity-25 scale-75 animate-pulse" />
                    )}
                  </button>
                );
              })}
            </div>

            {/* Optional feedback comments for premium depth */}
            <div className="space-y-2 max-w-md mx-auto text-right">
 <label className="text-xs font-black text-[#007472] dark:text-[#2AC3BB] uppercase block" style={{ textAlign: isAr ? 'right' : 'left' }}>
                {isAr ? 'ملاحظاتك الإضافية (اختياري):' : 'Additional Feedback (Optional):'}
              </label>
              <textarea
                rows={2}
                value={feedbackText}
                onChange={(e) => setFeedbackText(e.target.value)}
                placeholder={isAr ? 'اكتب ما فادك أو ما يحتاج للتعديل في الاختبار...' : 'Write what was helpful or what needs improvements...'}
                className="glass-input w-full rounded-2xl p-3 text-xs outline-none transition-all placeholder:text-slate-500"
                style={{ direction: isAr ? 'rtl' : 'ltr', textAlign: isAr ? 'right' : 'left' }}
              />
              {saveError && (
                <div role="alert" className="space-y-2 rounded-2xl border border-rose-400/45 bg-rose-500/10 p-3 text-xs font-semibold leading-6 text-rose-100">
                  <p>{saveError}</p>
                  <button
                    type="button"
                    onClick={() => {
                      if (onQuizLockChange) onQuizLockChange(false);
                      onGoHome();
                    }}
                    className="inline-flex items-center gap-1.5 px-3.5 py-1.5 rounded-xl bg-rose-600/80 hover:bg-rose-500 text-white font-bold text-xs transition-colors cursor-pointer"
                  >
                    <span>{isAr ? 'الخروج للرئيسية وتخطي التقييم ←' : 'Exit to home anyway →'}</span>
                  </button>
                </div>
              )}
            </div>

            {/* Share score to community button */}
            <div className="max-w-xs mx-auto pt-2">
              <button
                type="button"
                onClick={handleShareToCommunity}
                disabled={isSharingCommunity || isSharedToCommunity}
                className={`w-full py-2.5 rounded-2xl font-black text-xs transition-all flex items-center justify-center gap-2 cursor-pointer ${
                  isSharedToCommunity
                    ? 'bg-emerald-500/20 text-emerald-300 border border-emerald-500/30'
                    : 'bg-gradient-to-r from-amber-500/20 to-orange-500/20 text-amber-200 border border-amber-500/40 hover:bg-amber-500/30 active:scale-95'
                }`}
              >
                {isSharedToCommunity ? (
                  <>
                    <CheckCircle2 className="w-4 h-4 text-emerald-400" />
                    <span>{isAr ? 'تم النشر في مجتمع الطلاب بنجاح! ' : 'Posted to Community! '}</span>
                  </>
                ) : isSharingCommunity ? (
                  <>
                    <RefreshCw className="w-4 h-4 animate-spin" />
                    <span>{isAr ? 'جاري النشر في المجتمع...' : 'Publishing to community...'}</span>
                  </>
                ) : (
                  <>
                    <Share2 className="w-4 h-4 text-amber-400" />
                    <span>{isAr ? 'مشاركة نتيجتي في المجتمع للتحدي ' : 'Share Score to Community '}</span>
                  </>
                )}
              </button>
            </div>

            {/* Retake is always available: each run is saved as a separate improvement attempt. */}
            <div className="max-w-xs mx-auto pt-2 space-y-2">
              <button
                type="button"
                onClick={handleRetake}
                disabled={isSubmittingReview}
                className="w-full py-3 rounded-2xl font-black text-xs text-white bg-emerald-600 hover:bg-emerald-500 active:scale-95 transition-all flex items-center justify-center gap-2 cursor-pointer disabled:opacity-50"
              >
                <RefreshCw className="w-4 h-4" />
                <span>{isAr ? 'إعادة الامتحان لتحسين الدرجة' : 'Retake to improve your score'}</span>
              </button>
            </div>

            {/* Forced Button: "إنهاء وخروج" (Finish & Exit) */}
            <div className="max-w-xs mx-auto pt-2">
              <button
                onClick={handleFinalSubmitAndExit}
                disabled={isSubmittingReview}
                className={`w-full py-3.5 rounded-2xl font-black text-xs transition-all duration-300 flex items-center justify-center gap-2 cursor-pointer ${
                  selectedRating > 0
                    ? 'bg-gradient-to-r from-[#2AC3BB] via-primary to-pink-500 text-white shadow-[0_0_25px_rgba(124,58,237,0.5)] hover:scale-102 hover:shadow-[0_0_35px_rgba(124,58,237,0.7)] active:scale-98'
                    : 'bg-primary text-white hover:bg-primary-hover'
                }`}
              >
                {isSubmittingReview ? (
                  <>
                    <RefreshCw className="w-4 h-4 animate-spin" />
                    <span>{isAr ? 'جاري تدوين التقييم...' : 'Saving rating...'}</span>
                  </>
                ) : (
                  <>
                    <CheckCircle2 className="w-4 h-4" />
                    <span>{isAr ? 'تسليم وإنهاء ' : 'Submit & Finish '}</span>
                  </>
                )}
              </button>
            </div>

            <div className="max-w-xs mx-auto pt-1">
              <button
                type="button"
                onClick={() => {
                  if (onQuizLockChange) onQuizLockChange(false);
                  onGoHome();
                }}
                className="text-xs font-bold text-slate-400 hover:text-white transition-colors cursor-pointer underline"
              >
                {isAr ? 'تخطي التقييم والعودة للرئيسية ←' : 'Skip feedback and return home →'}
              </button>
            </div>
          </div>
          </>
          )}

          {/* A guest cannot rate, so the rating panel is never offered to them: the score they
              earned stands on its own, and signing up is an invitation, not a correction. */}
          {isGuest && (
            <div className="theme-surface border-2 border-primary/20 p-6 sm:p-8 rounded-3xl shadow-lg shadow-primary/10 space-y-5 text-center print:hidden">
              <div className="space-y-2">
                <h4 className="font-display font-black text-lg text-[var(--app-text)] tracking-tight">
                  {isAr ? 'نتيجتك محفوظة' : 'Your score is saved'}
                </h4>
                <p className="text-xs theme-muted max-w-md mx-auto leading-relaxed">
                  {isAr
                    ? 'لو حبيت تحتفظ بنتائجك وتتابع تقدمك، تقدر تعمل حساب مجاناً في أي وقت.'
                    : 'If you want to keep your results and track your progress, you can create a free account any time.'}
                </p>
              </div>
              <div className="max-w-xs mx-auto space-y-2">
                <button
                  type="button"
                  onClick={handleRetake}
                  disabled={isSubmittingReview}
                  className="w-full py-3 rounded-2xl font-black text-xs text-white bg-emerald-600 hover:bg-emerald-500 active:scale-95 transition-all flex items-center justify-center gap-2 cursor-pointer disabled:opacity-50"
                >
                  <RefreshCw className="w-4 h-4" />
                  <span>{isAr ? 'إعادة الامتحان لتحسين الدرجة' : 'Retake to improve your score'}</span>
                </button>
                <button
                  type="button"
                  onClick={() => {
                    if (onQuizLockChange) onQuizLockChange(false);
                    onGoHome();
                  }}
                  className="w-full py-3 rounded-2xl font-black text-xs bg-primary text-white hover:bg-primary-hover active:scale-95 transition-all flex items-center justify-center gap-2 cursor-pointer"
                >
                  <CheckCircle2 className="w-4 h-4" />
                  <span>{isAr ? 'العودة للرئيسية' : 'Return home'}</span>
                </button>
              </div>
            </div>
          )}

          {/* Interactive Detailed Academic Answers Report */}
          <QuizDetailedReport
            answerKey={reviewAnswerKey}
            questions={quiz.questions}
            userAnswers={userAnswers}
            essayAnswers={essayAnswers}
            essayAssessments={essayAssessments}
            essayGradingMode={quiz.essayGradingMode}
            lang={lang}
            questionRatings={questionRatings}
            questionRatingErrors={questionRatingErrors}
            onRateQuestion={handleRateQuestion}
          />

          {/* Printable Layout Sheet (Hidden from screen view, only active during native print commands) */}
          <div className="hidden print:block space-y-6 pt-10 text-slate-800 bg-white">
            <div className="border-b-2 border-slate-300 pb-4 text-center">
              <h2 className="text-2xl font-bold">{quiz.title}</h2>
              <p className="text-sm text-slate-500 mt-1">{quiz.description}</p>
              <p className="text-xs text-slate-400 mt-2">الاختبار مطبوع من منصة Quiz Space ومعد من قبل: {quiz.creatorName}</p>
            </div>

            <div className="space-y-6 pt-4">
              {quiz.questions.map((q, idx) => (
                <div  className="space-y-2 border-b border-slate-200 pb-4">
                  <h4 className="text-sm font-bold">س {idx + 1}: {q.text}</h4>

                  {q.type === 'mcq' ? (
                    <div className="grid grid-cols-2 gap-2 pl-6 pt-1 text-xs">
                      {q.options.map((opt, oIdx) => (
                        <div  className="flex items-center gap-2">
                          <div className={`w-3.5 h-3.5 rounded-full border border-slate-400 flex items-center justify-center ${oIdx === q.correctIndex ? 'bg-black' : ''}`} />
                          <span>{opt}</span>
                        </div>
                      ))}
                    </div>
                  ) : (
                    <div className="flex gap-4 pl-6 pt-1 text-xs">
                      <div className="flex items-center gap-1">
                        <div className={`w-3.5 h-3.5 rounded-full border border-slate-400 flex items-center justify-center ${q.correctIndex === 0 ? 'bg-black' : ''}`} />
                        <span>صح</span>
                      </div>
                      <div className="flex items-center gap-1">
                        <div className={`w-3.5 h-3.5 rounded-full border border-slate-400 flex items-center justify-center ${q.correctIndex === 1 ? 'bg-black' : ''}`} />
                        <span>خطأ</span>
                      </div>
                    </div>
                  )}

                  <div className="text-xs text-slate-500 bg-slate-100 p-2 rounded-md mt-2 font-medium">
                    {q.correctIndex >= 0
                      ? `الإجابة الصحيحة المقررة: الخيار رقم ${q.correctIndex + 1} - ${q.options[q.correctIndex]}`
                      : (isAr ? 'تظهر الإجابة الصحيحة بعد حفظ المحاولة.' : 'The correct answer appears once the attempt is saved.')}
                    <br />
                    الشرح والتوضيح: {q.explanation || 'تم إدراج هذا السؤال كاختبار مباشر.'}
                  </div>
                </div>
              ))}
            </div>
          </div>

          {/* Hidden high-fidelity template for PDF generation */}
          <div
            id="quiz-pdf-export-content"
            className="text-right p-12 bg-white text-slate-805 font-sans"
            style={{
              position: 'absolute',
              top: '-9999px',
              left: '-9999px',
              width: '794px',
              direction: 'rtl'
            }}
          >
            {/* Decorative Header Banner */}
            <div className="flex items-center justify-between border-b-2 border-primary pb-6 mb-8 mb-4">
              <div>
                <h1 className="text-2xl font-black text-primary font-display">منصة Quiz Space</h1>
                <p className="text-xs text-slate-500 font-semibold">المنصة الأكاديمية الذكية لإنشاء وحل الاختبارات</p>
              </div>
              <div className="text-left">
                <span className="inline-block px-3.5 py-1.5 bg-primary/10 text-primary rounded-xl font-bold text-xs border border-primary/20">
                  وثيقة تفصيلية معتمدة
                </span>
                <p className="text-xs text-slate-400 mt-1.5 font-mono">{new Date().toLocaleDateString('ar-EG-u-nu-latn', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' })}</p>
              </div>
            </div>

            {/* Title & Introduction */}
            <div className="bg-slate-50 border border-slate-200/60 p-6 rounded-2xl mb-8 space-y-3">
              <div className="flex items-center justify-between">
                <div>
                  <span className="text-xs font-bold text-primary block mb-0.5">تقرير نتائج الطالب:</span>
                  <h2 className="text-xl font-bold text-slate-900 leading-tight">{quiz.title}</h2>
                </div>
                {/* Score box */}
                <div className="text-center px-5 py-3 bg-primary text-white rounded-xl shadow-xs">
                  {scoreClaim.isFinal ? (
                    <span className="block text-2xl font-black leading-none">{isDisplayedScoreReady && scoreClaim.percent !== null ? `${scoreClaim.percent}%` : '—'}</span>
                  ) : (
                    // While anything is pending the sheet prints the graded part in words: a big
                    // number is what a skimming reader takes away, so there is no big number.
                    <span className="block text-base font-black leading-tight">{isDisplayedScoreReady ? scoreClaim.fraction : '—'}</span>
                  )}
                  <span className="text-xs opacity-90 mt-1 block">{scoreClaim.label}</span>
                  {!scoreClaim.isFinal && (
                    <span className="mt-1 block text-[10px] font-bold text-amber-100">{scoreClaim.detail}</span>
                  )}
                </div>
              </div>

              <p className="text-xs text-slate-500 leading-relaxed font-medium">
                {quiz.description || "لا يوجد وصف إضافي متوفر."}
              </p>

              <div className="grid grid-cols-2 sm:grid-cols-4 gap-4 pt-4 border-t border-slate-200/50 text-xs">
                <div>
                  <span className="text-slate-400 block text-xs font-bold">اسم الطالب الممتحن:</span>
                  <span className="text-slate-800 font-bold">{takerName || userName || 'طالب مجهول'}</span>
                </div>
                <div>
                  <span className="text-slate-400 block text-xs font-bold">أستاذ/ناشر الاختبار:</span>
                  <span className="text-slate-800 font-bold">{quiz.creatorName}</span>
                </div>
                <div>
                  <span className="text-slate-400 block text-xs font-bold">الدرجة المحصلة:</span>
                  <span className="text-slate-800 font-bold font-mono">{isDisplayedScoreReady ? `${reportScore} من أصل ${reportBasis}` : '—'}</span>
                </div>
                <div>
                  <span className="text-slate-400 block text-xs font-bold">تقدير التقييم الورقي:</span>
                  <span className={`font-bold ${!isDisplayedScoreReady || hasPendingManualEssay ? 'text-amber-600' : reportScore === reportBasis ? 'text-emerald-600' : reportScore >= reportBasis / 2 ? 'text-primary' : 'text-red-500'}`}>
                    {reportGrade}
                  </span>
                </div>
              </div>
            </div>

            {/* Detailed questions list */}
            <div className="space-y-6">
              <h3 className="text-sm font-bold text-slate-800 border-r-4 border-primary pr-3.5 mb-4">تفاصيل إجابات الأسئلة</h3>
              {quiz.questions.map((q, qIdx) => {
                const userAnswerIdx = userAnswers[qIdx];
                const isEssayCorrect = essayAssessments[qIdx] === true;
                const isCorrect = q.type === 'essay' ? isEssayCorrect : answerCorrectness(qIdx) === true;
                // A written answer nobody has graded yet is pending, not wrong.
                const isEssayPending = q.type === 'essay' && quiz.essayGradingMode !== 'ai' && essayAssessments[qIdx] === undefined;

                return (
                  <div  className="border border-slate-200 rounded-2xl p-5 space-y-4 shadow-2xs break-inside-avoid text-right" dir="rtl">
                    <div className="flex items-start justify-between gap-3 border-b border-light-200 pb-2">
                      <h4 className="text-sm font-bold text-slate-900 leading-relaxed text-right flex-1">
                        س {qIdx + 1}: {q.text}
                      </h4>
                      <span className={`inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-bold shrink-0 ${
                        isEssayPending
                          ? 'bg-amber-50 text-amber-700 border border-amber-200'
                          : isCorrect
                            ? 'bg-emerald-50 text-emerald-700 border border-emerald-105'
                            : 'bg-red-50 text-red-700 border border-red-105'
                      }`}>
                        {isEssayPending ? 'بانتظار مراجعة المنشئ' : isCorrect ? 'إجابة صحيحة ' : 'إجابة غير صحيحة '}
                      </span>
                    </div>

                    {/* Displaying Options with Ticks/Crosses */}
                    {q.type === 'essay' ? (
                      <div className="space-y-3 pl-0 text-xs text-right">
                        <div className="p-3 bg-slate-50 rounded-xl space-y-1 border border-slate-100">
                          <span className="text-xs font-bold text-primary block">كتبت كإجابة ومحاولة:</span>
                          <p className="text-slate-700 dark:text-slate-300 italic whitespace-pre-wrap">{essayAnswers[qIdx] || 'لم يتم تسجيل إجابة مكتوبة.'}</p>
                        </div>
                        <div className="p-3 bg-emerald-50/40 rounded-xl space-y-1 border border-emerald-100/50">
                          <span className="text-xs font-bold text-emerald-800 block">الجواب النموذجي المرصود بالذكاء الاصطناعي:</span>
                          <p className="text-emerald-950 font-semibold whitespace-pre-wrap">{q.correctAnswer || 'لا يوجد إجابة نموذجية مسجلة مسبقاً.'}</p>
                        </div>
                      </div>
                    ) : q.type === 'mcq' ? (
                      <div className="grid grid-cols-2 gap-3 pl-6 text-xs text-right" dir="rtl">
                        {q.options.map((opt, oIdx) => {
                          const isUserSelected = userAnswerIdx === oIdx;
                          const isThisCorrect = oIdx === q.correctIndex;

                          let itemStyle = "border-slate-100 bg-slate-50 text-slate-600";
                          let indicator = "○";
                          if (isThisCorrect) {
                            itemStyle = "border-emerald-300 bg-emerald-50 text-emerald-800 font-semibold";
                            indicator = "";
                          } else if (isUserSelected) {
                            itemStyle = "border-red-300 bg-red-50 text-red-800 font-semibold";
                            indicator = "";
                          }

                          return (
                            <div  className={`flex items-center gap-2 p-2.5 border rounded-xl text-right ${itemStyle}`} style={{ direction: 'rtl' }}>
                              <span className="font-mono text-sm leading-none mr-1">{indicator}</span>
                              <span className="mr-1">{opt}</span>
                            </div>
                          );
                        })}
                      </div>
                    ) : (
                      <div className="grid grid-cols-2 gap-3 pl-6 text-xs text-right" dir="rtl">
                        {/* True/False Options represented beautifully */}
                        {[0, 1].map((oIdx) => {
                          const isUserSelected = userAnswerIdx === oIdx;
                          const isThisCorrect = oIdx === q.correctIndex;
                          const label = oIdx === 0 ? 'صح' : 'خطأ';

                          let itemStyle = "border-slate-100 bg-slate-50 text-slate-600";
                          let indicator = "○";
                          if (isThisCorrect) {
                            itemStyle = "border-emerald-300 bg-emerald-50 text-emerald-800 font-semibold";
                            indicator = "";
                          } else if (isUserSelected) {
                            itemStyle = "border-red-300 bg-red-50 text-red-800 font-semibold";
                            indicator = "";
                          }

                          return (
                            <div  className={`flex items-center gap-2 p-2.5 border rounded-xl text-right ${itemStyle}`} style={{ direction: 'rtl' }}>
                              <span className="font-mono text-sm leading-none mr-1">{indicator}</span>
                              <span className="mr-1">{label}</span>
                            </div>
                          );
                        })}
                      </div>
                    )}

                    {/* Question Info Footer Area */}
                    <div className="text-xs text-slate-600 bg-slate-50 p-3 rounded-xl border border-dashed border-slate-200 text-right">
                      <div className="font-bold text-primary mb-1">الإجابة وبناء التفوق:</div>
                      <p className="leading-relaxed">
                        {q.type === 'essay' ? (
                          <>
                            <span>هذا السؤال من النوع الإنشائي المقالي المفتوح، وتعتمد درجتُه على التقييم الذاتي بمطابقة إجابتك بالجواب الفعلي.</span>
                          </>
                        ) : (
                          <>
                            عملية الاختيار النموذجي تصب في <span className="bg-emerald-100 text-emerald-950 px-1 py-0.5 rounded font-bold">"{q.options[q.correctIndex] || (q.correctIndex === 0 ? 'صح' : 'خطأ')}"</span>.
                          </>
                        )}
                        <br />
                        <span className="text-slate-500 font-medium block mt-1">{q.explanation || 'تم تضمين هذا السؤال لقياس وتوجيه المعرفة المباشرة بمصداقية.'}</span>
                      </p>
                    </div>

                    {/* Rate Question segment */}
                    <div className="flex items-center justify-between pt-3 border-t border-slate-100 dark:border-slate-800 mt-2">
                      <span className="text-xs sm:text-xs text-slate-400 dark:text-slate-500 font-medium">قيم جودة وفائدة هذا السؤال:</span>
                      <div className="flex items-center gap-2">
                        <button
                          onClick={() => handleRateQuestion(q.id || `q-${qIdx}`, q.text, 'like')}
                          className={`flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs sm:text-xs font-semibold cursor-pointer transition-all ${
                            questionRatings[q.id || `q-${qIdx}`] === 'like'
                              ? 'bg-emerald-500 text-white font-bold border border-emerald-600 shadow-xs'
                              : 'bg-slate-50 dark:bg-slate-900 text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800 border border-slate-200/55 dark:border-slate-700/60'
                          }`}
                          title="هذا السؤال مفيد وممتاز"
                        >
                          <ThumbsUp className={`w-3.5 h-3.5 ${questionRatings[q.id || `q-${qIdx}`] === 'like' ? 'fill-white' : ''}`} />
                          <span>أعجبني</span>
                        </button>
                        <button
                          onClick={() => handleRateQuestion(q.id || `q-${qIdx}`, q.text, 'dislike')}
                          className={`flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs sm:text-xs font-semibold cursor-pointer transition-all ${
                            questionRatings[q.id || `q-${qIdx}`] === 'dislike'
                              ? 'bg-red-500 text-white font-bold border border-red-600 shadow-xs'
                              : 'bg-slate-50 dark:bg-slate-900 text-slate-500 hover:bg-slate-100 dark:hover:bg-slate-800 border border-slate-200/55 dark:border-slate-705/60'
                          }`}
                          title="هذا السؤال يحتاج إلى تعديل أو غير واضح"
                        >
                          <ThumbsDown className={`w-3.5 h-3.5 ${questionRatings[q.id || `q-${qIdx}`] === 'dislike' ? 'fill-white' : ''}`} />
                          <span>لم يعجبني</span>
                        </button>
                      </div>
                    </div>
                    {questionRatingErrors[q.id || `q-${qIdx}`] && (
                      <p role="alert" className="mt-2 text-xs font-semibold text-rose-600 dark:text-rose-300">
                        {questionRatingErrors[q.id || `q-${qIdx}`]}
                      </p>
                    )}
                  </div>
                );
              })}
            </div>

            {/* Closing Signature Area */}
            <div className="mt-12 pt-8 border-t border-slate-200 flex items-center justify-between text-slate-400 text-xs">
              <span>رقم التحقق الحسي للرابط: {quiz.id}</span>
              <span>منصة Quiz Space - جميع الحقوق محفوظة لغايات التعليم المستمر</span>
            </div>
          </div>

        </div>
      )}

      {/* Questions Overview Modal / Sheet */}
      {isQuestionsOverviewOpen && (
        <div
          className="fixed inset-0 z-50 flex min-h-[100dvh] items-center justify-center overflow-hidden overscroll-contain bg-slate-950/60 p-4 backdrop-blur-sm animate-fade-in"
          onClick={() => setIsQuestionsOverviewOpen(false)}
        >
          <div
            className="flex max-h-[calc(100dvh-2rem)] min-h-0 w-full max-w-md flex-col overflow-y-auto overscroll-contain rounded-3xl border border-slate-200 bg-white p-5 shadow-2xl dark:border-slate-800 dark:bg-slate-900 sm:p-6"
            onClick={(e) => e.stopPropagation()}
            dir={isAr ? 'rtl' : 'ltr'}
          >
            <div className="mb-4 flex shrink-0 items-center justify-between border-b border-slate-100 pb-3 dark:border-slate-800">
              <div className="flex items-center gap-2">
                <LayoutGrid className="w-5 h-5 text-primary" />
                <h3 className="font-bold text-sm text-slate-800 dark:text-slate-100">
                  {isAr ? 'قائمة وتفاصيل الأسئلة' : 'Questions Overview'}
                </h3>
              </div>
              <button
                type="button"
                onClick={() => setIsQuestionsOverviewOpen(false)}
                className="p-1.5 rounded-xl text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            {/* Questions Grid */}
            <div className="grid shrink-0 grid-cols-5 gap-2 overflow-y-auto p-1 sm:grid-cols-6 sm:max-h-64">
              {quiz.questions.map((_, i) => {
                const isAnswered = isQuestionAnswered(i);
                const isCurrent = i === currentIdx;
                // Exact parity with the old rule when nothing better is known: an essay
                // has no verdict and no key, so it keeps the neutral-and-uncoloured path.
                const isCorrect = answerCorrectness(i) ?? (userAnswers[i] === quiz.questions[i].correctIndex);

                let badgeClass = 'border-slate-200 dark:border-slate-700 bg-slate-50 dark:bg-slate-800/60 text-slate-500 hover:border-slate-400';
                if (isCurrent) {
                  badgeClass = 'border-primary bg-primary text-white font-black shadow-sm ring-2 ring-primary/30';
                } else if (isAnswered) {
                  badgeClass = isCorrect
                    ? 'border-emerald-500/40 bg-emerald-50 dark:bg-emerald-950/30 text-emerald-600 dark:text-emerald-400 font-bold'
                    : 'border-rose-500/40 bg-rose-50 dark:bg-rose-950/30 text-rose-600 dark:text-rose-400 font-bold';
                }

                return (
                  <button
                    key={i}
                    type="button"
                    onClick={() => {
                      if (isFlashcardMode) {
                        setCurrentFlashcardIdx(i);
                        setIsFlipped(false);
                      } else if (i <= currentIdx || isAnswered) {
                        goToQuestion(i);
                      }
                      setIsQuestionsOverviewOpen(false);
                    }}
                    className={`flex flex-col items-center justify-center h-12 rounded-xl border text-xs transition-all cursor-pointer ${badgeClass}`}
                  >
                    <span>{i + 1}</span>
                    {isAnswered && !isCurrent && (
                      <span className="text-xs leading-none mt-0.5">
                        {isCorrect ? '' : ''}
                      </span>
                    )}
                  </button>
                );
              })}
            </div>

            {/* Legend & Summary */}
            <div className="mt-4 flex shrink-0 items-center justify-around border-t border-slate-100 pt-3 text-xs text-slate-500 dark:border-slate-800 dark:text-slate-400">
              <div className="flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-primary" />
                <span>{isAr ? 'السؤال الحالي' : 'Current'}</span>
              </div>
              <div className="flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-emerald-500" />
                <span>{isAr ? 'صحيح' : 'Correct'}</span>
              </div>
              <div className="flex items-center gap-1.5">
                <span className="w-2.5 h-2.5 rounded-full bg-rose-500" />
                <span>{isAr ? 'خاطئ' : 'Wrong'}</span>
              </div>
            </div>
          </div>
        </div>
      )}

      {quiz && (
        <QuizPdfExportDialog
          open={pdfDialogOpen}
          quiz={quiz}
          isAr
          branding={quizPdfProBranding(quiz)}
          onClose={closePdfDialog}
          onExported={handlePdfExported}
          onLegacyExport={handleLegacyExport}
        />
      )}

      {/* Story Card Modal */}
      {quiz && (
        <StoryCardModal
          isOpen={isStoryModalOpen}
          onClose={() => setIsStoryModalOpen(false)}
          quizTitle={quiz.title}
          score={displayedScore}
          totalQuestions={quiz.questions.length}
          objectiveTotal={objectiveQuestionCount}
          pending={!scoreClaim.isFinal}
          userName={takerName || userName}
          lang={lang}
          quizId={quiz.id}
        />
      )}

      {/* Flashcards Review Modal */}
      {quiz && (
        <FlashcardsModal
          isOpen={isFlashcardsOpen}
          onClose={() => setIsFlashcardsOpen(false)}
          questions={quiz.questions}
          quizTitle={quiz.title}
          lang={lang}
          serverAnswers={serverReviewAnswers}
        />
      )}

    </div>
  );
}
