import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';

const resolver = readFileSync(resolve(process.cwd(), 'src/components/QuizResolver.tsx'), 'utf8');
const rails = readFileSync(resolve(process.cwd(), 'src/components/QuizDesktopRails.tsx'), 'utf8');
const css = readFileSync(resolve(process.cwd(), 'src/components/QuizDesktopRails.css'), 'utf8');

describe('quiz desktop three-column layout', () => {
  it('wires both rails around the question only while solving', () => {
    expect(resolver).toContain("!isQuizCompleted && !isFlashcardMode && !isZenMode ? 'quiz-solving-desktop'");
    expect(resolver).toContain('<QuizProgressRail');
    expect(resolver).toContain('<QuizCompanionRail');
    expect(resolver.indexOf('<QuizProgressRail')).toBeLessThan(resolver.indexOf('quiz-desktop-center'));
    expect(resolver.indexOf('quiz-desktop-center')).toBeLessThan(resolver.indexOf('<QuizCompanionRail'));
  });

  it('keeps the rails hidden below desktop width so mobile is unchanged', () => {
    expect(css).toMatch(/\.quiz-rail \{\s*display: none;/);
    expect(css).toContain('@media (min-width: 1024px)');
    expect(css).toContain('grid-template-columns: 12rem minmax(0, 42rem) 13rem');
    // The bottom action bar and inline companion step aside only on desktop,
    // where the rails carry those jobs instead.
    const desktopBlock = css.slice(css.indexOf('@media (min-width: 1024px)'));
    expect(desktopBlock).toContain('.quiz-solving-desktop .quiz-action-bar');
    expect(desktopBlock).toContain('.quiz-solving-desktop .quiz-companion-inline');
  });

  it('respects reduced motion and print', () => {
    expect(css).toContain('@media (prefers-reduced-motion: reduce)');
    expect(css).toContain('@media print');
  });

  it('never lets the question map jump ahead to an unanswered question', () => {
    expect(rails).toContain('const canJump = index <= currentIdx || entry.answered;');
    expect(rails).toContain('disabled={!canJump}');
    expect(resolver).toContain('if (i > currentIdx && !answered) return;');
  });

  it('keeps notes on the device and the mascot circular', () => {
    expect(rails).toContain('window.localStorage');
    expect(rails).toContain('بتتحفظ على الجهاز ده بس');
    expect(rails).toContain('<CosmoMascot');
    expect(rails).toContain('circular');
  });
});
