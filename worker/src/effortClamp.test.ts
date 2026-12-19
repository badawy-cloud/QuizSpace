import { describe, expect, it } from 'vitest';
import { resolveAccountReasoningEffort } from './auth';

const future = new Date(Date.now() + 86_400_000 * 10).toISOString();
const past = new Date(Date.now() - 86_400_000).toISOString();
const plan = (plan_id: string, plan_name: string, renewal_date = future) => ({ is_premium: true, plan_id, plan_name, renewal_date });

describe('resolveAccountReasoningEffort with a client request', () => {
  it('diamond can pick any level and defaults to high', () => {
    const p = plan('diamond', 'Diamond');
    expect(resolveAccountReasoningEffort(p)).toBe('high');
    expect(resolveAccountReasoningEffort(p, Date.now(), 'low')).toBe('low');
    expect(resolveAccountReasoningEffort(p, Date.now(), 'medium')).toBe('medium');
  });
  it('gold is capped at medium', () => {
    const p = plan('gold', 'Gold');
    expect(resolveAccountReasoningEffort(p, Date.now(), 'high')).toBe('medium');
    expect(resolveAccountReasoningEffort(p, Date.now(), 'low')).toBe('low');
  });
  it('silver and expired plans are low only', () => {
    expect(resolveAccountReasoningEffort(plan('silver', 'Silver'), Date.now(), 'high')).toBe('low');
    expect(resolveAccountReasoningEffort(plan('diamond', 'Diamond', past), Date.now(), 'high')).toBe('low');
    expect(resolveAccountReasoningEffort(null, Date.now(), 'high')).toBe('low');
  });
  it('a live free trial counts like Gold', () => {
    const t = plan('trial_7d', 'باقة تجريبية 7 يوماً');
    expect(resolveAccountReasoningEffort(t, Date.now(), 'high')).toBe('medium');
    expect(resolveAccountReasoningEffort(t, Date.now(), 'low')).toBe('low');
  });
  it('ignores junk requests', () => {
    expect(resolveAccountReasoningEffort(plan('gold', 'Gold'), Date.now(), 'ultra')).toBe('medium');
  });
});
