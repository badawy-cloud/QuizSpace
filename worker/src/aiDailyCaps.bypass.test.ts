import { describe, expect, it } from 'vitest';
import { checkAiDailyCap } from './aiDailyCaps';

const QA = 'd963dbb7-f377-4385-80b4-b89bf5e3f2ef';
const OTHER = '11111111-2222-3333-4444-555555555555';

// No Supabase credentials: the counter cannot be read, which for a fail-closed route refuses.
const envWithoutCounter = {} as any;

describe('AI_CAP_BYPASS_USER_IDS', () => {
  it('lets a listed account past a cap that would otherwise refuse it', async () => {
    const verdict = await checkAiDailyCap({ ...envWithoutCounter, AI_CAP_BYPASS_USER_IDS: QA }, QA, 'generation', { failClosed: true });
    expect(verdict.ok).toBe(true);
  });

  it('accepts a comma-separated list with spaces', async () => {
    const verdict = await checkAiDailyCap({ ...envWithoutCounter, AI_CAP_BYPASS_USER_IDS: ` ${OTHER} , ${QA} ` }, QA, 'generation', { failClosed: true });
    expect(verdict.ok).toBe(true);
  });

  it('leaves every other account exactly as it was', async () => {
    const verdict = await checkAiDailyCap({ ...envWithoutCounter, AI_CAP_BYPASS_USER_IDS: QA }, OTHER, 'generation', { failClosed: true });
    expect(verdict.ok).toBe(false);
    expect(verdict.status).toBe(503);
  });

  it('changes nothing when the variable is absent', async () => {
    const verdict = await checkAiDailyCap(envWithoutCounter, QA, 'generation', { failClosed: true });
    expect(verdict.ok).toBe(false);
  });
});
