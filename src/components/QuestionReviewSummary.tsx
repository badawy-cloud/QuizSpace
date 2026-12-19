import React from 'react';
import { summariseReview } from '../lib/questionReviewState';
import type { Question } from '../types';

/**
 * The one line above the questions after a run: how many rows came back and how many of them
 * need a person. Silent when nothing needs saying, so a clean run does not add noise.
 */
export const QuestionReviewSummary: React.FC<{ questions: Question[] }> = ({ questions }) => {
  const summary = summariseReview(questions);
  if (summary.total === 0) return null;
  const parts: string[] = [];
  if (summary.needsReview > 0) parts.push(`${summary.needsReview} محتاج مراجعة`);
  if (summary.noKey > 0) parts.push(`${summary.noKey} مفيش إجابة محددة`);
  if (summary.fromKeyTable > 0) parts.push(`${summary.fromKeyTable} إجابته من جدول المفاتيح`);
  if (summary.statements > 0) parts.push(`${summary.statements} اتحوّل من جملة لسؤال`);
  if (summary.languageMismatch > 0) parts.push(`${summary.languageMismatch} لغته مختلفة عن الملف`);
  if (summary.unclear > 0) parts.push(`${summary.unclear} النص مش واضح`);
  if (summary.essays > 0) parts.push(`${summary.essays} مقالي`);
  if (parts.length === 0) return null;
  const tone = summary.needsReview > 0 || summary.noKey > 0
    ? 'bg-amber-50/80 dark:bg-amber-500/10 border-amber-200/60 dark:border-amber-500/20 text-amber-700 dark:text-amber-300'
    : 'bg-slate-50/80 dark:bg-slate-800/40 border-slate-200/60 dark:border-slate-700/60 text-slate-600 dark:text-slate-300';
  return (
    <div
      id="question-review-summary"
      className={`p-4 rounded-[20px] border text-xs font-bold text-right shadow-sm backdrop-blur-sm ${tone}`}
      dir="rtl"
    >
      {summary.total} سؤال: {parts.join(' · ')}
    </div>
  );
};
