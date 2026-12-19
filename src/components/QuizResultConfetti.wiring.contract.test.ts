import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

// A file that is not there yet reads as empty, so these fail on the assertion that matters
// rather than on a missing-file error.
const read = (path: string) => {
  try {
    return readFileSync(resolve(process.cwd(), path), 'utf8');
  } catch {
    return '';
  }
};

const resolverSource = read('src/components/QuizResolver.tsx');
const confettiSource = read('src/components/QuizResultConfetti.tsx');
const barrelSource = read('src/components/reactbits/index.ts');

describe('the result screen confetti stays off the quiz bundle', () => {
  it('imports the React Bits component dynamically and never statically', () => {
    expect(confettiSource).toContain("import('./reactbits/PaperConfetti')");
    expect(confettiSource).not.toMatch(/^import\s+PaperConfetti\s+from\s+'\.\/reactbits\/PaperConfetti'/m);
    // The quiz route imports the wrapper, which is small; the WebGL code behind it is not in
    // that graph until the dynamic import runs.
    expect(resolverSource).not.toMatch(/from '\.\/reactbits\/PaperConfetti'/);
  });

  it('keeps the component out of the reactbits barrel that other components import from', () => {
    // Anything exported here is pulled in by whichever component touches the barrel first,
    // which is how the quiz and Explore bundles would get it back.
    expect(barrelSource).not.toContain('PaperConfetti');
  });

  it('asks for the chunk only after the result is known to be worth celebrating', () => {
    // The gate is decided in the effect that runs before the import effect, so a failed or
    // already-celebrated result never requests the chunk.
    expect(confettiSource).toContain('setActive(celebrate && !prefersReducedMotion() && claimQuizResultCelebration(celebrationKey))');
    expect(confettiSource).toContain('if (!active) return undefined;');
  });
});

describe('the result screen decides a celebration the way it decides a pass', () => {
  it('reads the same score, basis and readiness the grade line prints', () => {
    expect(resolverSource).toContain('const isPassingResult = isPassingQuizResult({');
    expect(resolverSource).toContain('score: reportScore,');
    expect(resolverSource).toContain('basis: reportBasis,');
    expect(resolverSource).toContain('scoreReady: isDisplayedScoreReady,');
    expect(resolverSource).toContain('pendingManualEssay: hasPendingManualEssay,');
  });

  it('renders it on the completed result card only', () => {
    expect(resolverSource).toContain('<QuizResultConfetti celebrate={isPassingResult} celebrationKey={celebrationKey}');
    const renderIndex = resolverSource.indexOf('<QuizResultConfetti celebrate={isPassingResult}');
    const completedPanelIndex = resolverSource.indexOf('/* Completed Results Screen Panel */');
    expect(completedPanelIndex).toBeGreaterThan(-1);
    expect(renderIndex).toBeGreaterThan(completedPanelIndex);
  });

  it('lets a retake celebrate again instead of staying silent for the same score', () => {
    const retakeIndex = resolverSource.indexOf('const handleRetake = () => {');
    expect(retakeIndex).toBeGreaterThan(-1);
    const retakeBody = resolverSource.slice(retakeIndex, retakeIndex + 1600);
    expect(retakeBody).toContain('releaseQuizResultCelebration(celebrationKey);');
  });

  it('does not burst on every click on the result screen', () => {
    expect(confettiSource).toContain('fireOnClick={false}');
    // The component's own intro would fire a second burst 350ms after mount.
    expect(confettiSource).toContain('intro={false}');
  });
});
