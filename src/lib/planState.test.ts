import { describe, expect, it } from 'vitest';
import { planLabel, planStateOf } from './planState';

// The three states exist because a plan that has not been read is not a Free
// plan. On the live site the four second profile budget expired on a device with
// nothing cached, and a Diamond member was shown «الخطة المجانية».
describe('the plan has three states', () => {
  it('an unread plan is unknown, never free', () => {
    expect(planStateOf(false, false)).toBe('unknown');
    expect(planStateOf(undefined, false)).toBe('unknown');
    expect(planLabel(planStateOf(false, false), undefined, true)).not.toBe('الخطة المجانية');
    expect(planLabel(planStateOf(false, false), undefined, true)).toBe('بنتأكد من خطتك…');
  });

  it('a read plan is paid or free, and only a read one says free', () => {
    expect(planStateOf(true, true)).toBe('paid');
    expect(planStateOf(false, true)).toBe('free');
    expect(planStateOf(false, undefined)).toBe('free');
    expect(planLabel(planStateOf(true, true), 'Diamond', true)).toBe('خطة Diamond');
    expect(planLabel(planStateOf(false, true), 'Free', true)).toBe('الخطة المجانية');
  });

  it('a paid plan with no name still reads as paid', () => {
    expect(planLabel(planStateOf(true, true), undefined, true)).toBe('خطة مدفوعة');
    expect(planLabel(planStateOf(true, true), undefined, false)).toBe('Paid plan');
  });
});
