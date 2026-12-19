import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const resolver = readFileSync(resolve(process.cwd(), 'src/components/QuizResolver.tsx'), 'utf8');
const report = readFileSync(resolve(process.cwd(), 'src/components/QuizDetailedReport.tsx'), 'utf8');
const db = readFileSync(resolve(process.cwd(), 'src/lib/db.ts'), 'utf8');
const reviewMigration = readFileSync(
  resolve(process.cwd(), 'supabase/migrations/20261210210000_review_payload_essay_text.sql'),
  'utf8',
);

// The hidden paper copy is one block: the header/score box, then the question
// list, then the signature footer. Slice the question list out of it by its own
// two boundaries so the badge assertions read the region that holds them.
const paperStart = resolver.indexOf('id="quiz-pdf-export-content"');
const paperQuestionsStart = resolver.indexOf('{/* Detailed questions list */}', paperStart);
const paperEnd = resolver.indexOf('رقم التحقق الحسي للرابط', paperQuestionsStart);
const paperHead = resolver.slice(paperStart, paperQuestionsStart);
const paperQuestions = resolver.slice(paperQuestionsStart, paperEnd);

describe('Result screen: one score, pending essays are not wrong, written answers survive', () => {
  it('derives the summary and the paper copy from the same score and the same denominator', () => {
    expect(resolver).toContain('const reportScore = displayedScore;');
    expect(resolver).toContain('const reportBasis = hasPendingManualEssay ? objectiveQuestionCount : quiz.questions.length;');
    // The summary above it must be the same two values, not an inline copy.
    expect(resolver).toContain('{hasPendingManualEssay ? (');
    expect(resolver).toContain('/ {objectiveQuestionCount}');
    expect(resolver).toContain('score: reportScore,\n    objectiveBasis: objectiveQuestionCount,\n    allQuestionsBasis: quiz.questions.length,\n    hasPendingEssay: hasPendingManualEssay,');
    expect(paperHead).toContain('{scoreClaim.isFinal ? (');
    expect(paperHead).toContain('{isDisplayedScoreReady && scoreClaim.percent !== null ? `${scoreClaim.percent}%` : \'—\'}');
    expect(paperHead).toContain('{isDisplayedScoreReady ? scoreClaim.fraction : \'—\'}');
    expect(paperHead).toContain('{isDisplayedScoreReady ? `${reportScore} من أصل ${reportBasis}` : \'—\'}');
    // The paper report used to divide the raw draft score by every question and
    // print a final grade, which is how it disagreed with the summary above it.
    expect(paperHead).not.toContain('Math.round((score / quiz.questions.length) * 100)');
    expect(paperHead).not.toContain('{score} من أصل {quiz.questions.length}');
  });

  it('never prints a pass or fail grade for an attempt that is still waiting for the creator', () => {
    expect(resolver).toContain(": hasPendingManualEssay\n      ? (isAr ? 'بانتظار مراجعة وتصحيح المنشئ' : 'Pending creator review')");
    expect(paperHead).toContain('{reportGrade}');
  });

  it('renders a pending written answer as pending in both the report and the paper copy', () => {
    expect(report).toContain('const isPendingEssay = (q: Question, idx: number) =>');
    expect(report).toContain('return !isCorrect(q, originalIdx) && !isPendingEssay(q, originalIdx);');
    expect(report).toContain("'بانتظار مراجعة المنشئ' : 'Pending creator review'");
    expect(resolver).toContain("const isEssayPending = q.type === 'essay' && quiz.essayGradingMode !== 'ai' && essayAssessments[qIdx] === undefined;");
    expect(paperQuestions).toContain("isEssayPending ? 'بانتظار مراجعة المنشئ' : isCorrect ? 'إجابة صحيحة ' : 'إجابة غير صحيحة '");
  });

  it('reads the stored written answer back from the server instead of trusting browser state', () => {
    expect(reviewMigration).toContain("'essay_answers', COALESCE(v_completion.essay_answers");
    expect(reviewMigration).toContain("'essay_answers', COALESCE(v_attempt.essay_answers");
    expect(db).toContain('essayAnswers: normalizeStoredEssayAnswers(data?.essay_answers),');
    expect(resolver).toContain('const storedEssays = review?.essayAnswers || {};');
    expect(resolver).toContain('if (next[index].trim()) return;');
  });
});
