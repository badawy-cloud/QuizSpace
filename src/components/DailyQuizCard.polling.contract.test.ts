import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const source = readFileSync(new URL('./DailyQuizCard.tsx', import.meta.url), 'utf8');

describe('the daily quiz card polling', () => {
  it('reduces polling on a stable slot and avoids a tight generation loop', () => {
    expect(source).not.toMatch(/setInterval\(\s*sync\s*,\s*5_?000\s*\)/);
    expect(source).toContain('useVisibilityPolling(pollSlot, isGenerating ? 15_000 : 300_000)');
  });

  it('polls through useVisibilityPolling, which stops while the tab is hidden', () => {
    expect(source).toContain('useVisibilityPolling(pollSlot,');
    expect(source).toContain("import { useVisibilityPolling } from '../hooks/useVisibilityPolling';");
  });
});
