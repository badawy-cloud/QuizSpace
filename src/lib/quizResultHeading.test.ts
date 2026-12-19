import { describe, expect, it } from 'vitest';
import { quizResultHeadline } from './quizResultHeading';

const PASS_TITLE_AR = 'تهانينا! لقد أكملت الاختبار بنجاح';

describe('the heading above the score', () => {
  it('congratulates a verified pass, with the pass check', () => {
    const headline = quizResultHeadline({
      hasNoAnswers: false,
      scoreReady: true,
      pendingManualEssay: false,
      isPassing: true,
      isAr: true,
    });
    expect(headline.key).toBe('pass');
    expect(headline.icon).toBe('pass');
    expect(headline.title).toBe(PASS_TITLE_AR);
  });

  it('never congratulates a verified failure', () => {
    // The deployed screen showed a checkmark and "Congratulations! Quiz Completed" above 0%
    // and "not enough / retake". A failed attempt has to hear what it actually did.
    const headline = quizResultHeadline({
      hasNoAnswers: false,
      scoreReady: true,
      pendingManualEssay: false,
      isPassing: false,
      isAr: true,
    });
    expect(headline.key).toBe('fail');
    expect(headline.icon).toBe('review');
    expect(headline.icon).not.toBe('pass');
    expect(headline.title).not.toContain('تهانينا');
    expect(headline.title).not.toContain('بنجاح');
    expect(headline.title).toContain('لم تنجح');
  });

  it('says the same thing in English, without the congratulation', () => {
    const pass = quizResultHeadline({
      hasNoAnswers: false,
      scoreReady: true,
      pendingManualEssay: false,
      isPassing: true,
      isAr: false,
    });
    const fail = quizResultHeadline({
      hasNoAnswers: false,
      scoreReady: true,
      pendingManualEssay: false,
      isPassing: false,
      isAr: false,
    });
    expect(pass.title).toBe('Congratulations! Quiz Completed');
    expect(fail.title).not.toMatch(/congratulat/i);
    expect(fail.title).not.toMatch(/success/i);
    expect(fail.title).toContain('did not pass');
  });

  it('claims nothing before the server has verified the score', () => {
    for (const isAr of [true, false]) {
      const headline = quizResultHeadline({
        hasNoAnswers: false,
        scoreReady: false,
        pendingManualEssay: false,
        isPassing: false,
        isAr,
      });
      expect(headline.key).toBe('verifying');
      expect(headline.icon).not.toBe('pass');
      expect(headline.title).not.toMatch(/congratulat|تهانينا/i);
    }
  });

  it('claims nothing while an essay is still with the creator', () => {
    for (const isAr of [true, false]) {
      const headline = quizResultHeadline({
        hasNoAnswers: false,
        scoreReady: true,
        pendingManualEssay: true,
        isPassing: false,
        isAr,
      });
      expect(headline.key).toBe('pending-essay');
      expect(headline.icon).not.toBe('pass');
      expect(headline.title).not.toMatch(/congratulat|تهانينا/i);
    }
  });

  it('describes a saved attempt with no answers as such', () => {
    const headline = quizResultHeadline({
      hasNoAnswers: true,
      scoreReady: false,
      pendingManualEssay: false,
      isPassing: false,
      isAr: true,
    });
    expect(headline.key).toBe('no-answers');
    expect(headline.icon).not.toBe('pass');
    expect(headline.title).toBe('محاولة محفوظة من غير إجابات');
  });

  it('draws the pass check for a pass only', () => {
    const facts = [
      { hasNoAnswers: true, scoreReady: false, pendingManualEssay: false, isPassing: false },
      { hasNoAnswers: false, scoreReady: false, pendingManualEssay: false, isPassing: false },
      { hasNoAnswers: false, scoreReady: true, pendingManualEssay: true, isPassing: false },
      { hasNoAnswers: false, scoreReady: true, pendingManualEssay: false, isPassing: false },
      { hasNoAnswers: false, scoreReady: true, pendingManualEssay: false, isPassing: true },
    ];
    const withPassIcon = facts
      .map((fact) => quizResultHeadline({ ...fact, isAr: true }))
      .filter((headline) => headline.icon === 'pass');
    expect(withPassIcon).toHaveLength(1);
  });
});
