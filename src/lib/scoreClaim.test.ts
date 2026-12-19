import { describe, expect, it } from 'vitest';
import { describeScoreClaim } from './scoreClaim';

describe('describeScoreClaim', () => {
  it('never calls a score final while an essay is pending', () => {
    const claim = describeScoreClaim({ score: 1, objectiveBasis: 1, allQuestionsBasis: 3, hasPendingEssay: true, isAr: true });
    expect(claim.isFinal).toBe(false);
    expect(claim.percent).toBeNull();
    expect(claim.label).toBe('الجزء الموضوعي فقط');
    expect(claim.detail).toContain('بانتظار تصحيح المنشئ');
  });

  it('prints the graded part as a fraction in words instead of a percentage', () => {
    const claim = describeScoreClaim({ score: 1, objectiveBasis: 1, allQuestionsBasis: 3, hasPendingEssay: true, isAr: true });
    expect(claim.percent).toBeNull();
    expect(claim.fraction).toBe('1 من 1 في الجزء الموضوعي');
  });

  it('says so plainly when nothing objective has been graded', () => {
    const claim = describeScoreClaim({ score: 0, objectiveBasis: 0, allQuestionsBasis: 2, hasPendingEssay: true, isAr: true });
    expect(claim.fraction).toBe('مفيش جزء موضوعي متصحح');
  });

  it('is final when every question has a score', () => {
    const claim = describeScoreClaim({ score: 3, objectiveBasis: 3, allQuestionsBasis: 3, hasPendingEssay: false, isAr: true });
    expect(claim).toMatchObject({ percent: 100, fraction: '', label: 'النسبة المحققة', isFinal: true });
  });

  it('shows no number at all when there is nothing graded', () => {
    const claim = describeScoreClaim({ score: 0, objectiveBasis: 0, allQuestionsBasis: 2, hasPendingEssay: true, isAr: false });
    expect(claim.percent).toBeNull();
    expect(claim.fraction).toBe('No objective part graded yet');
    expect(claim.isFinal).toBe(false);
  });
});
