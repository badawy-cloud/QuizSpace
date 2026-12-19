import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const source = readFileSync('src/pages/QuizCreator.tsx', 'utf8');

describe('free AI attempts are given back when a run fails', () => {
  it('refunds the file, topic and pasted-text counters on their failure paths', () => {
    expect(source).toContain('const refundFreeUse = (kind:');
    expect(source).toContain("refundFreeUse('file')");
    expect(source).toContain("refundFreeUse('sentence')");
    expect(source).toContain("refundFreeUse('book')");
  });
  it('never refunds paid plans and caps at the daily allowance', () => {
    expect(source).toMatch(/refundFreeUse[\s\S]{0,200}userPlan === 'Gold' \|\| userPlan === 'Diamond' \|\| userPlan === 'Silver'\) return/);
    expect(source).toContain('Math.min(3, current + 1)');
  });
});
