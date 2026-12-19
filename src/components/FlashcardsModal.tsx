import React, { useState, useEffect } from 'react';
import { X, ChevronLeft, ChevronRight, RotateCw, Star, CheckCircle2, HelpCircle } from 'lucide-react';
import type { Question } from '../types';

/**
 * One question's answer as the server revealed it after an attempt. The card back is
 * built only from this: the quiz payload carries no answer once the key lives in the
 * private table, and reading one off the payload would hand the key back one card at
 * a time.
 */
export interface FlashcardsServerAnswer {
  correctAnswer?: string;
  correctIndex?: number;
  explanation?: string;
}

export interface FlashcardsModalProps {
  isOpen: boolean;
  onClose: () => void;
  questions: Question[];
  quizTitle?: string;
  lang?: 'ar' | 'en';
  serverAnswers?: Record<string, FlashcardsServerAnswer>;
}

export const FlashcardsModal: React.FC<FlashcardsModalProps> = ({
  isOpen,
  onClose,
  questions,
  quizTitle = '',
  lang = 'ar',
  serverAnswers,
}) => {
  const [currentIndex, setCurrentIndex] = useState(0);
  const [isFlipped, setIsFlipped] = useState(false);
  const isAr = lang === 'ar';

  useEffect(() => {
    if (!isOpen) {
      setCurrentIndex(0);
      setIsFlipped(false);
    }
  }, [isOpen]);

  useEffect(() => {
    if (!isOpen) return;

    const handleKeyDown = (e: KeyboardEvent) => {
      if (e.key === ' ' || e.code === 'Space') {
        e.preventDefault();
        setIsFlipped((prev) => !prev);
      } else if (e.key === 'ArrowRight') {
        if (isAr) handlePrev();
        else handleNext();
      } else if (e.key === 'ArrowLeft') {
        if (isAr) handleNext();
        else handlePrev();
      } else if (e.key === 'Escape') {
        onClose();
      }
    };

    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, [isOpen, isAr, currentIndex, questions.length]);

  if (!isOpen || questions.length === 0) return null;

  const currentQ = questions[currentIndex];
  // The server's answer for this question, and nothing else. Before an attempt there is
  // no entry, and the back face says the answer unlocks after the quiz instead of
  // showing it.
  const servedAnswer: FlashcardsServerAnswer | undefined = currentQ?.id
    ? serverAnswers?.[currentQ.id]
    : undefined;
  let correctAnswerText = '';
  if (currentQ && servedAnswer) {
    const servedIndex = typeof servedAnswer.correctIndex === 'number' && servedAnswer.correctIndex >= 0
      ? servedAnswer.correctIndex
      : null;
    if (currentQ.type === 'mcq') {
      correctAnswerText = String(servedAnswer.correctAnswer || '')
        || (servedIndex !== null ? String(currentQ.options?.[servedIndex] || '') : '');
    } else if (currentQ.type === 'tf') {
      const isTrue = servedIndex === 0 || String(servedAnswer.correctAnswer || '').toLowerCase() === 'true';
      correctAnswerText = isTrue ? (isAr ? 'صح' : 'True') : (isAr ? 'خطأ' : 'False');
    } else {
      correctAnswerText = String(servedAnswer.correctAnswer || '');
    }
  }
  const answerRevealed = correctAnswerText !== '';
  const explanationText = answerRevealed ? String(servedAnswer?.explanation || '') : '';

  const handleNext = () => {
    setIsFlipped(false);
    setCurrentIndex((prev) => (prev < questions.length - 1 ? prev + 1 : 0));
  };

  const handlePrev = () => {
    setIsFlipped(false);
    setCurrentIndex((prev) => (prev > 0 ? prev - 1 : questions.length - 1));
  };

  return (
    <div
      dir={isAr ? 'rtl' : 'ltr'}
      className="fixed inset-0 z-[100] flex items-center justify-center bg-black/85 p-4 backdrop-blur-md overflow-y-auto"
    >
      <div className="relative my-auto flex flex-col items-center max-w-xl w-full">
        {/* Header Bar */}
        <div className="flex w-full items-center justify-between text-[#FCF6EE] mb-4 px-2">
          <div className="flex items-center gap-2">
            <span className="flex h-8 w-8 items-center justify-center rounded-xl bg-[#007472]/30 text-[#2AC3BB] border border-[#2AC3BB]/20">
              <Star className="h-4 w-4" />
            </span>
            <div>
              <h3 className="text-sm font-black line-clamp-1">{quizTitle || (isAr ? 'البطاقات التعليمية' : 'Flashcards')}</h3>
              <p className="text-xs text-[#8BAEAD]">
                <span dir="ltr">{currentIndex + 1} / {questions.length}</span>
              </p>
            </div>
          </div>
          <button
            aria-label={isAr ? 'إغلاق' : 'Close'}
            type="button"
            onClick={onClose}
            className="flex h-9 w-9 items-center justify-center rounded-xl bg-white/10 text-white transition hover:bg-white/20"
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        {/* 3D Flip Card */}
        <div
          onClick={() => setIsFlipped((prev) => !prev)}
          className="relative w-full aspect-[4/3] min-h-[300px] cursor-pointer [perspective:1000px] select-none"
        >
          <div
            className={`relative h-full w-full rounded-[28px] border border-[#2AC3BB]/30 transition-transform duration-500 [transform-style:preserve-3d] shadow-2xl ${
              isFlipped ? '[transform:rotateY(180deg)]' : ''
            }`}
          >
            {/* FRONT SIDE (Question) */}
            <div className="absolute inset-0 flex flex-col justify-between rounded-[28px] bg-gradient-to-b from-[#072424] to-[#031717] p-7 text-[#FCF6EE] [backface-visibility:hidden]">
              <div className="flex items-center justify-between text-xs text-[#8BAEAD]">
                <span className="rounded-lg bg-[#007472]/30 px-2.5 py-1 text-xs font-black text-[#2AC3BB]">
                  {isAr ? 'السؤال' : 'QUESTION'}
                </span>
                <span className="flex items-center gap-1 text-xs">
                  <RotateCw className="h-3 w-3" />
                  {isAr ? 'اضغط للقلب' : 'Click to flip'}
                </span>
              </div>

              <div className="my-auto text-center py-4">
                <p className="text-lg sm:text-xl font-black leading-relaxed text-[#FCF6EE]">
                  {currentQ?.text}
                </p>
              </div>

              <div className="text-center text-xs text-[#8BAEAD]">
                {isAr ? 'مسافة (Space) لقلب البطاقة' : 'Press Space to flip'}
              </div>
            </div>

            {/* BACK SIDE (Answer + Explanation) */}
            <div className="absolute inset-0 flex flex-col justify-between rounded-[28px] bg-gradient-to-b from-[#004847] to-[#031717] p-7 text-[#FCF6EE] [backface-visibility:hidden] [transform:rotateY(180deg)] border border-[#EE8361]/40">
              <div className="flex items-center justify-between text-xs text-[#8BAEAD]">
                <span className="rounded-lg bg-[#EE8361]/25 px-2.5 py-1 text-xs font-black text-[#EE8361]">
                  {answerRevealed
                    ? (isAr ? 'الإجابة الصحيحة' : 'CORRECT ANSWER')
                    : (isAr ? 'الإجابة بعد الحل' : 'ANSWER LOCKED')}
                </span>
                {answerRevealed && (
                  <span className="flex items-center gap-1 text-xs">
                    <CheckCircle2 className="h-3.5 w-3.5 text-[#2AC3BB]" />
                    {isAr ? 'تم التحقق' : 'Verified'}
                  </span>
                )}
              </div>

              <div className="my-auto text-center space-y-3 py-2 overflow-y-auto max-h-[180px]">
                {answerRevealed ? (
                  <>
                    <p className="text-xl sm:text-2xl font-black text-[#FCF6EE]">
                      {correctAnswerText}
                    </p>
                    {explanationText && (
                      <p className="text-xs text-[#8BAEAD] leading-relaxed max-w-md mx-auto bg-black/30 p-3 rounded-xl border border-white/5">
                        {explanationText}
                      </p>
                    )}
                  </>
                ) : (
                  <p className="text-sm sm:text-base font-black leading-relaxed text-[#FCF6EE] max-w-md mx-auto">
                    {isAr
                      ? 'الإجابة تظهر بعد أن تحل الاختبار. اطلب من كوزمو أن يشرح لك هذا السؤال الآن.'
                      : 'The answer unlocks after you finish the quiz. Ask Cosmo to explain this question instead.'}
                  </p>
                )}
              </div>

              <div className="text-center text-xs text-[#8BAEAD]">
                {isAr ? 'انقر للعودة للسؤال' : 'Click to flip back'}
              </div>
            </div>
          </div>
        </div>

        {/* Bottom Controls */}
        <div className="mt-5 flex w-full items-center justify-between px-2">
          <button
            type="button"
            onClick={handlePrev}
            className="flex min-h-11 items-center gap-1.5 rounded-2xl bg-white/10 px-4 py-2.5 text-xs font-black text-[#FCF6EE] backdrop-blur-md transition hover:bg-white/20 active:scale-95"
          >
            <ChevronRight className="h-4 w-4" />
            <span>{isAr ? 'السابق' : 'Previous'}</span>
          </button>

          <button
            type="button"
            onClick={() => setIsFlipped((prev) => !prev)}
            className="flex min-h-11 items-center gap-2 rounded-2xl bg-[#007472] px-6 py-2.5 text-xs font-black text-[#FCF6EE] shadow-lg shadow-[#007472]/30 transition hover:bg-[#005e5c] active:scale-95"
          >
            <RotateCw className={`h-4 w-4 ${isFlipped ? 'rotate-180' : ''} transition-transform`} />
            <span>{isFlipped ? (isAr ? 'عرض السؤال' : 'Show Question') : (isAr ? 'قلب الإجابة' : 'Flip Answer')}</span>
          </button>

          <button
            type="button"
            onClick={handleNext}
            className="flex min-h-11 items-center gap-1.5 rounded-2xl bg-white/10 px-4 py-2.5 text-xs font-black text-[#FCF6EE] backdrop-blur-md transition hover:bg-white/20 active:scale-95"
          >
            <span>{isAr ? 'التالي' : 'Next'}</span>
            <ChevronLeft className="h-4 w-4" />
          </button>
        </div>
      </div>
    </div>
  );
};

export default FlashcardsModal;
