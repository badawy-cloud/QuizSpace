import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

const rail = readFileSync(new URL('./LatestQuizzesRail.tsx', import.meta.url), 'utf8');
const landing = readFileSync(new URL('../../pages/LandingPage.tsx', import.meta.url), 'utf8');
const routes = readFileSync(new URL('../../app/AppRoutes.tsx', import.meta.url), 'utf8');
const creator = readFileSync(new URL('../../pages/QuizCreator.tsx', import.meta.url), 'utf8');

describe('home newest-quizzes rail contract', () => {
  it('shows three cards across a phone and four from the desktop width', () => {
    expect(rail).toContain('w-[calc((100%-1.5rem)/3)]');
    expect(rail).toContain('md:w-[calc((100%-3rem)/4)]');
  });

  it('moves by swipe on touch and by arrow on a pointer', () => {
    expect(rail).toContain('overflow-x-auto');
    expect(rail).toContain('hidden shrink-0 items-center gap-2 sm:flex');
    expect(rail).toContain('track.scrollBy(');
    expect(rail).toContain('railDirectionSign(rtl, direction)');
    // Snapping would fight the drift, so the row moves without it.
    expect(rail).not.toContain('snap-mandatory');
  });

  it('drifts on its own and loops through two copies of the cards', () => {
    expect(rail).toContain('requestAnimationFrame(tick)');
    expect(rail).toContain('railAdvance(driftRef.current, delta, setWidth)');
    // The drift keeps its own fractional position, so slow frames do not round the row to a stop.
    expect(rail).toContain('driftRef.current = railAdvance(');
    expect(rail).toContain('if (Math.abs(actual - driftRef.current) > 2) driftRef.current = actual;');
    expect(rail).toContain('[...newest, ...newest]');
    expect(rail).toContain('aria-hidden={isClone || undefined}');
  });

  it('fades the cards at the content edge instead of cutting them at the screen edge', () => {
    expect(rail).toContain('[--rail-fade:8px]');
    expect(rail).toContain('md:[--rail-fade:12px]');
    expect(rail).toContain('[mask-image:linear-gradient(to_right,transparent_0,black_var(--rail-fade)');
    // The row keeps the page content width: nothing pulls it out to the screen edge.
    expect(rail).not.toContain('-mx-');
    expect(rail).toContain('<section className="mx-auto mb-10 max-w-5xl px-4 sm:px-6 lg:px-8"');
  });

  it('pauses for a finger, a pointer and reduced motion, then picks up where it was left', () => {
    expect(rail).toContain('usePrefersReducedMotion');
    expect(rail).toContain('if (reducedMotion || newest.length < 2) return undefined;');
    expect(rail).toContain('heldRef.current = true');
    expect(rail).toContain('pauseAfterInteraction()');
    expect(rail).toContain('resumeAtRef.current');
    expect(rail).toContain('visibleRef.current');
  });

  it('lets each title set its own direction, so an English title clamps at its end', () => {
    expect(rail).toContain('<span dir="auto" className="line-clamp-2');
  });

  it('keeps the card tap on one handler, so all-cards-to-explore stays a one-line change', () => {
    expect(rail).toContain('onClick={() => onOpenQuiz(quiz.id)}');
    expect(landing).toContain('onOpenQuiz={onStartQuiz}');
  });

  it('sends the button under the row to the explore page', () => {
    expect(rail).toContain('استكشاف الاختبارات الجديدة');
    expect(rail).toContain('onClick={onExplore}');
    expect(routes).toContain("onExplore={() => handleSetTab('explore')}");
  });

  it('reads the question count through the shared helper, not the questions array', () => {
    expect(rail).toContain("import { quizQuestionCount } from '../../lib/quizQuestionCount';");
    expect(rail).toContain('quizQuestionCount(quiz)');
    expect(rail).not.toContain('quiz.questions?.length');
  });

  it('renders on the home page under the stream, and lands the file card on the file flow', () => {
    expect(landing).toContain('<LatestQuizzesRail');
    expect(landing).toContain('<HomeStorySections');
    expect(landing).toContain("localStorage.setItem('quizspace_create_mode', 'ocr')");
    expect(creator).toContain("localStorage.getItem('quizspace_create_mode')");
  });
});
