/**
 * أجنحة سطح المكتب لصفحة حل الاختبار (≥1024px بس).
 *
 * على الكمبيوتر كان السؤال قاعد في عمود ضيّق في النص وحواليه فراغ كبير
 * على الناحيتين. الجناحين دول بيستغلوا الفراغ من غير ما يزحموا السؤال:
 *  - جناح التقدم: نسبة الإنجاز، الوقت، وخريطة أسئلة قابلة للتنقل
 *    (بنفس قاعدة نافذة القائمة: مفيش قفز لقدام لسؤال لسه ما اتحلش).
 *  - جناح الرفيق: الماسكوت الدائري، ملاحظات خاصة بكل سؤال محفوظة على
 *    الجهاز ده بس، وإجراءات (التالي / القائمة / وضع التركيز).
 *
 * على الموبايل الجناحين مخفيين تمامًا (CSS) والتخطيط زي ما هو بالظبط.
 * المكوّن ده عرض بس: مفيش حالة حل هنا، وكل حاجة جاية من QuizResolver.
 */
import React from 'react';
import { ArrowLeft, CheckCircle2, Clock, LayoutGrid, Maximize2, NotebookPen, XCircle } from 'lucide-react';
import { CosmoMascot, type MascotState } from './mascot/CosmoMascot';
import type { CompanionPhase } from './mascot/QuizCompanion';
import './QuizDesktopRails.css';

export interface QuestionMapEntry {
  answered: boolean;
  /** true/false لما الحكم معروف، وnull لما لسه مش معروف (مقالي/يومي/معلّق). */
  correct: boolean | null;
}

function formatClock(totalSeconds: number): string {
  const safe = Math.max(0, Math.floor(totalSeconds));
  const hours = Math.floor(safe / 3600);
  const minutes = Math.floor((safe % 3600) / 60);
  const seconds = safe % 60;
  const mm = hours > 0 ? String(minutes).padStart(2, '0') : String(minutes);
  const ss = String(seconds).padStart(2, '0');
  return hours > 0 ? `${hours}:${mm}:${ss}` : `${mm}:${ss}`;
}

export function QuizProgressRail({
  isAr,
  total,
  currentIdx,
  progressPercent,
  entries,
  timeLeft,
  timeLimit,
  onJump,
}: {
  isAr: boolean;
  total: number;
  currentIdx: number;
  progressPercent: number;
  entries: QuestionMapEntry[];
  timeLeft: number;
  timeLimit?: number | null;
  onJump: (index: number) => void;
}) {
  const answeredCount = entries.filter((entry) => entry.answered).length;
  const remainingCount = Math.max(0, total - answeredCount);
  const timeLow = Boolean(timeLimit) && timeLeft > 0 && timeLeft <= 60;

  return (
    <aside className="quiz-rail quiz-rail--progress" aria-label={isAr ? 'تقدمك وخريطة الأسئلة' : 'Your progress and question map'}>
      <div className="quiz-rail__card">
        <div className="quiz-rail__progress-head">
          <div
            className="quiz-rail__ring"
            style={{ '--quiz-progress': `${progressPercent}%` } as React.CSSProperties}
            role="img"
            aria-label={isAr ? `أنجزت ${progressPercent}٪ من الاختبار` : `${progressPercent}% of the quiz done`}
          >
            <span dir="ltr">{progressPercent}%</span>
          </div>
          <div className="quiz-rail__progress-copy">
            <h2>{isAr ? 'تقدمك' : 'Your progress'}</h2>
            <p>
              {isAr
                ? `السؤال ${currentIdx + 1} من ${total}`
                : `Question ${currentIdx + 1} of ${total}`}
            </p>
            <p className="quiz-rail__muted">
              {isAr
                ? `اتحل ${answeredCount} · فاضل ${remainingCount}`
                : `${answeredCount} answered · ${remainingCount} left`}
            </p>
          </div>
        </div>

        <div className={`quiz-rail__time${timeLow ? ' is-low' : ''}`}>
          <Clock aria-hidden="true" />
          {timeLimit ? (
            <>
              <span>{isAr ? 'الوقت المتبقي' : 'Time left'}</span>
              <strong dir="ltr">{formatClock(timeLeft)}</strong>
            </>
          ) : (
            <span>{isAr ? 'من غير حد للوقت — خد وقتك' : 'No time limit — take your time'}</span>
          )}
        </div>

        <h3 className="quiz-rail__map-title">
          <LayoutGrid aria-hidden="true" />
          {isAr ? 'خريطة الأسئلة' : 'Question map'}
        </h3>
        <div className="quiz-rail__map" role="list" aria-label={isAr ? 'أسئلة الاختبار' : 'Quiz questions'}>
          {entries.map((entry, index) => {
            const isCurrent = index === currentIdx;
            const canJump = index <= currentIdx || entry.answered;
            const stateClass = isCurrent
              ? 'is-current'
              : entry.answered
                ? entry.correct === true
                  ? 'is-correct'
                  : entry.correct === false
                    ? 'is-wrong'
                    : 'is-answered'
                : '';
            const stateLabel = isCurrent
              ? isAr ? 'السؤال الحالي' : 'current question'
              : entry.answered
                ? entry.correct === true
                  ? isAr ? 'إجابة صحيحة' : 'answered correctly'
                  : entry.correct === false
                    ? isAr ? 'إجابة خاطئة' : 'answered incorrectly'
                    : isAr ? 'اتحل' : 'answered'
                : isAr ? 'لسه ما اتحلش' : 'not answered yet';
            return (
              <button
                key={index}
                type="button"
                role="listitem"
                className={`quiz-rail__map-cell ${stateClass}`}
                disabled={!canJump}
                aria-current={isCurrent ? 'true' : undefined}
                aria-label={isAr ? `السؤال ${index + 1} — ${stateLabel}` : `Question ${index + 1} — ${stateLabel}`}
                title={isAr ? `السؤال ${index + 1}` : `Question ${index + 1}`}
                onClick={() => onJump(index)}
              >
                <span>{index + 1}</span>
                {entry.answered && !isCurrent && entry.correct === true && <CheckCircle2 aria-hidden="true" />}
                {entry.answered && !isCurrent && entry.correct === false && <XCircle aria-hidden="true" />}
              </button>
            );
          })}
        </div>
        <ul className="quiz-rail__legend">
          <li><span className="quiz-rail__dot is-current" />{isAr ? 'الحالي' : 'Current'}</li>
          <li><span className="quiz-rail__dot is-correct" />{isAr ? 'صح' : 'Correct'}</li>
          <li><span className="quiz-rail__dot is-wrong" />{isAr ? 'غلط' : 'Wrong'}</li>
          <li><span className="quiz-rail__dot" />{isAr ? 'لسه' : 'To do'}</li>
        </ul>
      </div>
    </aside>
  );
}

const MASCOT_STATE_FOR_PHASE: Record<CompanionPhase, MascotState> = {
  working: 'thinking',
  stopped: 'thinking',
  analysing: 'thinking',
  resting: 'idle',
  right: 'celebrate',
  wrong: 'wrong',
  failed: 'error',
};

function companionLine(isAr: boolean, phase: CompanionPhase, streak: number): string {
  if (phase === 'right') {
    return streak >= 3
      ? (isAr ? 'سلسلة صح ورا بعض — كمّل كده!' : 'A streak of correct answers — keep going!')
      : (isAr ? 'صح! يلا على اللي بعده.' : 'Correct! On to the next one.');
  }
  if (phase === 'wrong') return isAr ? 'مش مشكلة، اقرا التوضيح وكمّل.' : 'No worries — read the explanation and continue.';
  if (phase === 'failed') return isAr ? 'مش قادر أتأكد من الإجابة دلوقتي، اختيارك محفوظ.' : "I can't verify that answer right now; your pick is kept.";
  if (phase === 'analysing' || phase === 'stopped') return isAr ? 'براجع اختيارك…' : 'Checking your pick…';
  if (phase === 'resting') return isAr ? 'اتسجّلت إجابتك. جاهز للي بعده؟' : 'Your answer is recorded. Ready for the next?';
  return isAr ? 'ركّز في السؤال ده، أنا معاك.' : "Focus on this one — I'm with you.";
}

/** ملاحظات كل سؤال على الجهاز ده بس، من غير ما تطلع لأي سيرفر. */
function useQuestionNotes(quizId: string, questionIdx: number) {
  const storageKey = `quiz-space:question-notes:${quizId}`;
  const [notes, setNotes] = React.useState<Record<number, string>>(() => {
    try {
      const raw = window.localStorage.getItem(storageKey);
      const parsed = raw ? JSON.parse(raw) : null;
      return parsed && typeof parsed === 'object' ? parsed : {};
    } catch {
      return {};
    }
  });

  const setNote = React.useCallback((value: string) => {
    setNotes((prev) => {
      const next = { ...prev, [questionIdx]: value };
      if (!value.trim()) delete next[questionIdx];
      try {
        window.localStorage.setItem(storageKey, JSON.stringify(next));
      } catch {
        // التخزين المحلي ممكن يكون مقفول؛ الملاحظة تفضل في الذاكرة للجلسة دي.
      }
      return next;
    });
  }, [questionIdx, storageKey]);

  return { note: notes[questionIdx] ?? '', setNote };
}

export function QuizCompanionRail({
  isAr,
  quizId,
  currentIdx,
  phase,
  streak,
  canAdvance,
  advanceHint,
  isLast,
  onNext,
  onOpenOverview,
  onToggleZen,
}: {
  isAr: boolean;
  quizId: string;
  currentIdx: number;
  phase: CompanionPhase;
  streak: number;
  canAdvance: boolean;
  advanceHint?: string;
  isLast: boolean;
  onNext: () => void;
  onOpenOverview: () => void;
  onToggleZen: () => void;
}) {
  const { note, setNote } = useQuestionNotes(quizId, currentIdx);
  const mascotState: MascotState = phase === 'right' && streak >= 3 ? 'streak' : MASCOT_STATE_FOR_PHASE[phase];

  return (
    <aside className="quiz-rail quiz-rail--companion" aria-label={isAr ? 'رفيقك وملاحظاتك وإجراءاتك' : 'Your companion, notes and actions'}>
      <div className="quiz-rail__card">
        <div className="quiz-rail__mascot">
          <CosmoMascot key={`${currentIdx}-${mascotState}`} state={mascotState} size={112} circular />
          <p aria-live="polite">{companionLine(isAr, phase, streak)}</p>
        </div>

        <label className="quiz-rail__notes">
          <span>
            <NotebookPen aria-hidden="true" />
            {isAr ? `ملاحظاتك على السؤال ${currentIdx + 1}` : `Your notes on question ${currentIdx + 1}`}
          </span>
          <textarea
            value={note}
            onChange={(event) => setNote(event.target.value)}
            rows={4}
            placeholder={isAr ? 'اكتب هنا أي فكرة أو قانون عايز تفتكره…' : 'Jot down an idea or formula to remember…'}
          />
          <small>{isAr ? 'بتتحفظ على الجهاز ده بس.' : 'Saved on this device only.'}</small>
        </label>

        <div className="quiz-rail__actions">
          <button type="button" className="quiz-rail__next" disabled={!canAdvance} onClick={onNext}>
            <span>
              {isLast
                ? (isAr ? 'إنهاء وحساب الدرجة' : 'Finish & Calculate Score')
                : (isAr ? 'السؤال التالي' : 'Next Question')}
            </span>
            <ArrowLeft aria-hidden="true" />
          </button>
          {!canAdvance && (
            <p className="quiz-rail__hint">{advanceHint ?? (isAr ? 'اختر إجابة عشان تكمّل' : 'Pick an answer to continue')}</p>
          )}
          <div className="quiz-rail__secondary-actions">
            <button type="button" onClick={onOpenOverview}>
              <LayoutGrid aria-hidden="true" />
              {isAr ? 'قائمة الأسئلة' : 'Questions'}
            </button>
            <button type="button" onClick={onToggleZen}>
              <Maximize2 aria-hidden="true" />
              {isAr ? 'وضع التركيز' : 'Focus'}
            </button>
          </div>
        </div>
      </div>
    </aside>
  );
}
