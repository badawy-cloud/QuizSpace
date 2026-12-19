import { describe, expect, it } from 'vitest';
import { hasWhiteboardAccess, isEffectivePaidMembership, isGoldOrDiamondPlan } from './access';

const now = Date.parse('2026-12-05T00:00:00.000Z');
const future = '2027-01-05T00:00:00.000Z';
const past = '2026-11-05T00:00:00.000Z';

describe('whiteboard access', () => {
  it('treats a live Gold or Diamond row as paid', () => {
    expect(hasWhiteboardAccess({ isPremium: true, planId: 'gold', renewalDate: future }, now)).toBe(true);
    expect(hasWhiteboardAccess({ isPremium: true, planName: 'Diamond Elite VIP', renewalDate: future }, now)).toBe(true);
    expect(hasWhiteboardAccess({ isPremium: true, planId: 'gold', isLifetime: true }, now)).toBe(true);
  });

  it('refuses Silver, free and lapsed rows', () => {
    expect(hasWhiteboardAccess({ isPremium: true, planId: 'silver', planName: 'Silver', renewalDate: future }, now)).toBe(false);
    expect(hasWhiteboardAccess({ isPremium: false, planId: 'gold', renewalDate: future }, now)).toBe(false);
    expect(hasWhiteboardAccess({ isPremium: true, planId: 'gold', renewalDate: past }, now)).toBe(false);
    expect(hasWhiteboardAccess({ isPremium: true, planId: 'gold', renewalDate: 'not-a-date' }, now)).toBe(false);
    expect(hasWhiteboardAccess(null, now)).toBe(false);
  });

  it('refuses a suspended account even with a live Gold plan', () => {
    expect(hasWhiteboardAccess({ isPremium: true, planId: 'gold', renewalDate: future, isSuspended: true }, now)).toBe(false);
  });

  it('keeps the Worker split between an effective membership and a Gold/Diamond plan', () => {
    expect(isEffectivePaidMembership({ isPremium: true, planId: 'silver', renewalDate: future }, now)).toBe(true);
    expect(isGoldOrDiamondPlan({ isPremium: true, planId: 'silver' })).toBe(false);
    expect(isGoldOrDiamondPlan({ planName: 'الباقة الذهبية' })).toBe(true);
    expect(isGoldOrDiamondPlan({ planName: 'الماسية' })).toBe(true);
  });
});
