import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const source = readFileSync(join(__dirname, 'QuizResolver.tsx'), 'utf8');

describe('the result screen heading is wired to the headline, not hard-coded', () => {
  it('builds the heading from quizResultHeadline', () => {
    expect(source).toMatch(/quizResultHeadline\(\{/);
    expect(source).toMatch(/<ShinyText text=\{resultHeadline\.title\}/);
  });

  it('no longer contains the congratulation inline, so it cannot be shown unconditionally', () => {
    // The literal lives in src/lib/quizResultHeading.ts, on the pass branch only.
    expect(source).not.toContain('تهانينا! لقد أكملت الاختبار بنجاح');
    expect(source).not.toContain('Congratulations! Quiz Completed');
  });

  it('draws the celebrating mascot only for the pass state', () => {
    const passBranch = source.indexOf("resultHeadline.icon === 'pass'");
    const nextBranch = source.indexOf("resultHeadline.icon === 'verifying'", passBranch);
    expect(passBranch).toBeGreaterThan(-1);
    expect(nextBranch).toBeGreaterThan(passBranch);
    // Cosmo celebrates (success/win) inside the pass branch only; the
    // branches after it think, wait or grieve — never celebrate a failure.
    const passSlice = source.slice(passBranch, nextBranch);
    expect(passSlice).toContain("'success'");
    expect(passSlice).toContain("'win'");
    const rest = source.slice(nextBranch, source.indexOf('<ShinyText text={resultHeadline.title}', nextBranch));
    expect(rest).not.toContain("'success'");
    expect(rest).not.toContain("'win'");
    expect(rest).toContain("'thinking'");
    expect(rest).toContain("'waiting'");
    expect(rest).toContain("'lose'");
    expect(source).toContain('<CosmoMascot');
  });
});
