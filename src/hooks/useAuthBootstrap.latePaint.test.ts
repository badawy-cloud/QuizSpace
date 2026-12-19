import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';

// Seen live as QA Agent Test at 21:27: three cold loads in a row rendered Lv.—, "— نقطة",
// "— عملة" and "—/100 XP", with BOOTSTRAP_TIMEOUT:request in the console. The stats read was given
// 800 ms on the paint path, and the catch threw its result away and asked again through a retry
// ladder whose attempts were answered with the single-flight's previous rejection.

const source = readFileSync(new URL('./useAuthBootstrap.ts', import.meta.url), 'utf8');

describe('a slow stats read paints late instead of being thrown away', () => {
  it('names the read in the console instead of the default "request" label', () => {
    expect(source).toContain("'profile-stats'");
  });

  it('starts the read once and keeps the promise for the late paint', () => {
    expect(source).toMatch(/const statsRead = shouldReadStats \? getUserProfileStats\(user\.id\) : null/);
    expect(source).toMatch(/void statsRead\.then\(\(late\) => \{/);
  });

  it('lets a newer auth event win over an older promise', () => {
    expect(source).toContain('if (!late || generation !== authSyncGeneration) return;');
  });

  it('does not re-enter the single-flight from the catch', () => {
    const catchStart = source.indexOf('Error getting user profile stats');
    expect(catchStart).toBeGreaterThan(-1);
    const catchBody = source.slice(catchStart, catchStart + 2_600);
    expect(catchBody).not.toContain('withRetryBudget(() => getUserProfileStats');
  });
});
