import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(resolve(process.cwd(), 'src/pages/QuizCreator.tsx'), 'utf8');
const summary = readFileSync(resolve(process.cwd(), 'src/components/QuestionReviewSummary.tsx'), 'utf8');

describe('QuizCreator review states contract', () => {
  it('renders the run summary above the first question row', () => {
    const summaryAt = source.indexOf('<QuestionReviewSummary questions={questions} />');
    const firstRowAt = source.indexOf('{questions.map((question, qIdx) => {');
    expect(summaryAt).toBeGreaterThan(0);
    expect(firstRowAt).toBeGreaterThan(summaryAt);
  });

  it('puts the states on the row itself, from the shared state function', () => {
    expect(source).toContain('const reviewFlags = questionReviewFlags(question);');
    expect(source).toContain('data-review-flag={flag}');
    expect(source).toContain('REVIEW_FLAG_LABELS[flag].ar');
  });

  it('chips are mutually exclusive: needs-review is never also ready', () => {
    expect(source).toContain('const isComplete = hasText && hasValidAnswer && !needsAttention;');
    expect(source).toContain("needsAttention ? ' محتاج مراجعة'");
  });

  it('no giant dark-green transparent scrim above the first card', () => {
    expect(source).not.toContain('h-[140px]');
    expect(source).not.toContain('mt-16 space-y-4 rounded-[28px]');
  });

  it('keeps the summary silent when nothing needs a person', () => {
    expect(summary).toContain('if (summary.total === 0) return null;');
    expect(summary).toContain('if (parts.length === 0) return null;');
  });

  it('says how many rows need a person before it says anything else', () => {
    expect(summary).toContain('محتاج مراجعة');
    expect(summary).toContain('مفيش إجابة محددة');
  });
});
