// The result screen's heading, kept out of the screen so the copy can be tested on its own.
//
// The heading used to congratulate every completed attempt, so a 0% attempt carried a pass
// checkmark and "Congratulations! Quiz Completed" directly above "0%" and "not enough /
// retake". The heading now reads the same facts the grade line and the confetti read: a pass
// congratulates, a verified failure says what happened, and a result nobody has verified yet
// claims nothing.

export type QuizResultHeadlineKey = 'no-answers' | 'pending-essay' | 'verifying' | 'pass' | 'fail';

/** Which mark the heading draws: the pass check belongs to a pass and to nothing else. */
export type QuizResultHeadlineIcon = 'saved' | 'pending' | 'verifying' | 'pass' | 'review';

export interface QuizResultHeadlineFacts {
  /** The attempt was saved with no answers at all; there is no result to describe. */
  hasNoAnswers: boolean;
  /** False while the server is still verifying the score. */
  scoreReady: boolean;
  /** True while a written answer is still waiting for the creator to grade it. */
  pendingManualEssay: boolean;
  /** The screen's pass rule, from isPassingQuizResult - the same one the confetti uses. */
  isPassing: boolean;
  isAr: boolean;
}

export interface QuizResultHeadline {
  key: QuizResultHeadlineKey;
  title: string;
  icon: QuizResultHeadlineIcon;
}

export function quizResultHeadline({
  hasNoAnswers,
  scoreReady,
  pendingManualEssay,
  isPassing,
  isAr,
}: QuizResultHeadlineFacts): QuizResultHeadline {
  if (hasNoAnswers) {
    return {
      key: 'no-answers',
      icon: 'saved',
      title: isAr ? 'محاولة محفوظة من غير إجابات' : 'Saved attempt without answers',
    };
  }
  if (pendingManualEssay) {
    return {
      key: 'pending-essay',
      icon: 'pending',
      title: isAr ? 'أكملت الاختبار، وبانتظار مراجعة المنشئ' : "Quiz completed, awaiting the creator's review",
    };
  }
  if (!scoreReady) {
    return {
      key: 'verifying',
      icon: 'verifying',
      title: isAr ? 'أكملت الاختبار، وجارٍ اعتماد درجتك' : 'Quiz completed, verifying your score',
    };
  }
  if (isPassing) {
    return {
      key: 'pass',
      icon: 'pass',
      title: isAr ? 'تهانينا! لقد أكملت الاختبار بنجاح' : 'Congratulations! Quiz Completed',
    };
  }
  return {
    key: 'fail',
    icon: 'review',
    title: isAr ? 'أكملت الاختبار، لكن هذه المحاولة لم تنجح' : 'Quiz completed, but this attempt did not pass',
  };
}
