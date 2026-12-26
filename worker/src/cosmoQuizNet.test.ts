import { describe, expect, it } from 'vitest';
import { shouldForceQuiz } from './cosmoToolTurn';

/**
 * On a study site «الأسئلة» appears in most file requests, so the quiz net cannot key on the word. What
 * decides is what the member asked for: a file turn stays a file turn even when it says "questions".
 */
describe('the quiz net yields to a file request', () => {
  it('stands down when the turn asks for a file, even with «الأسئلة» in it', () => {
    expect(shouldForceQuiz('اقرأ الملف المرفق واعمل منه ملف PDF فيه نسخة مختصرة من الأسئلة', 'probe.pdf')).toBe(false);
    expect(shouldForceQuiz('لخّص محتوى الملف المرفق في ملف PDF جديد', 'probe.pdf')).toBe(false);
  });

  it('still fires when the member actually wants a quiz', () => {
    expect(shouldForceQuiz('اعمل لي اختبار من الملف ده', 'probe.pdf')).toBe(true);
    expect(shouldForceQuiz('عايز 20 سؤال من الفصل الأول')).toBe(true);
  });
});
