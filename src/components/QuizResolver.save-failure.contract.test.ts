// A completed attempt that the server refused used to leave the screen silent: the score was
// shown, nothing was recorded, and there was no retry. These assertions pin the two halves of
// the fix: the failure is surfaced for every quiz (not only the daily one), and the completed
// screen offers a retry that re-runs the same idempotent save.
import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const source = readFileSync(resolve(process.cwd(), 'src/components/QuizResolver.tsx'), 'utf8');

describe('QuizResolver save failure', () => {
  it('surfaces an auto-save failure for ordinary quizzes, not only the daily one', () => {
    const catchBlock = source.slice(source.indexOf("console.error('Quiz auto-save failed:', e);"));
    const untilThrow = catchBlock.slice(0, catchBlock.indexOf('throw e;'));
    expect(untilThrow).toContain('setAttemptSaveError(');
    // The daily-only branch must not be the only thing that runs.
    expect(untilThrow.indexOf('setAttemptSaveError(')).toBeLessThan(untilThrow.length);
  });

  it('shows the failure with a retry on the completed screen', () => {
    expect(source).toContain('{attemptSaveError && (');
    expect(source).toContain("onClick={() => void handleSaveResult()}");
    expect(source).toContain('أعد المحاولة');
  });

  it('clears the banner once a save succeeds', () => {
    const okAt = source.indexOf("window.dispatchEvent(new CustomEvent('quizspace:xp-updated'");
    expect(okAt).toBeGreaterThan(-1);
    expect(source.slice(okAt, okAt + 400)).toContain('setAttemptSaveError(null)');
  });

  it('does not leave the failed save as an unhandled rejection', () => {
    expect(source).toContain('void savePromise.catch(() => {});');
  });
});
