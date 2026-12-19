/**
 * What a result may claim about itself. A quiz with an essay the creator has not graded yet has no
 * final score, so nothing may print one: the paper export printed «100% النسبة المحققة» for a quiz
 * whose only graded question was right and whose essays were still pending.
 */
export interface ScoreClaimInput {
  score: number;
  /** Questions that already have a final verdict: everything except a pending essay. */
  objectiveBasis: number;
  allQuestionsBasis: number;
  hasPendingEssay: boolean;
  isAr: boolean;
}

export interface ScoreClaim {
  /** A percentage only when the result is final; null while anything is still pending. */
  percent: number | null;
  /** The honest number while pending: the graded part as a fraction, in words. */
  fraction: string;
  label: string;
  detail: string;
  /** True only when every question has a final score. */
  isFinal: boolean;
}

export function describeScoreClaim(input: ScoreClaimInput): ScoreClaim {
  const { score, objectiveBasis, allQuestionsBasis, hasPendingEssay, isAr } = input;
  if (hasPendingEssay) {
    // No percentage at all while anything is pending: the big number is what a skimming reader
    // takes away, so it must not exist until every question has a verdict.
    return {
      percent: null,
      fraction: objectiveBasis > 0
        ? (isAr ? `${score} من ${objectiveBasis} في الجزء الموضوعي` : `${score} of ${objectiveBasis} in the objective part`)
        : (isAr ? 'مفيش جزء موضوعي متصحح' : 'No objective part graded yet'),
      label: isAr ? 'الجزء الموضوعي فقط' : 'Objective part only',
      detail: isAr ? 'النتيجة النهائية بانتظار تصحيح المنشئ' : 'Final result pending the creator’s grading',
      isFinal: false,
    };
  }
  return {
    percent: allQuestionsBasis > 0 ? Math.round((score / allQuestionsBasis) * 100) : null,
    fraction: '',
    label: isAr ? 'النسبة المحققة' : 'Achieved score',
    detail: '',
    isFinal: true,
  };
}
