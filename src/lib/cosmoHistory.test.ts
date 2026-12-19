import { describe, expect, it } from 'vitest';
import { recentHistoryForCosmo } from '../pages/AIChat';

const msg = (n: number, size: number) => ({ role: n % 2 ? 'user' : 'assistant', text: 'x'.repeat(size) });

describe('recentHistoryForCosmo', () => {
  it('keeps the newest turns in order', () => {
    const out = recentHistoryForCosmo([msg(1, 10), msg(2, 10), msg(3, 10)]);
    expect(out).toHaveLength(3);
    expect(out[0].role).toBe('user');
    expect(out[1].role).toBe('model');
  });
  it('stops at twelve messages', () => {
    const many = Array.from({ length: 30 }, (_, i) => msg(i, 5));
    expect(recentHistoryForCosmo(many)).toHaveLength(12);
  });
  it('stops at the character budget and keeps the most recent text when a single message is too long', () => {
    const out = recentHistoryForCosmo([msg(1, 30_000)]);
    expect(out).toHaveLength(1);
    expect(out[0].text.length).toBe(24_000);
  });
  it('never exceeds the budget across several messages', () => {
    const out = recentHistoryForCosmo([msg(1, 15_000), msg(2, 15_000), msg(3, 15_000)]);
    expect(out.reduce((n, m) => n + m.text.length, 0)).toBeLessThanOrEqual(24_000);
  });
});
