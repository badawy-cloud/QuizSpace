import { describe, expect, it, vi } from 'vitest';
import { getMobileBootstrap, getUserId, isEffectivePaidMembership, isUnconfirmedEmailIdentity, SupabaseConfigurationError } from './auth';
import type { Env } from './platform';

const env = {
  SUPABASE_URL: 'https://placeholder.supabase.co',
  SUPABASE_ANON_KEY: 'test-anon-key',
  ALLOWED_ORIGIN: 'https://quiz-space-app.pages.dev',
  EXTRACTION_JOBS: { send: vi.fn(async () => undefined) },
} as unknown as Env;

describe('Supabase authentication configuration', () => {
  it('fails closed instead of returning placeholder-user', async () => {
    const request = new Request('https://worker.test/api/ai/generate', {
      headers: { Authorization: 'Bearer test-token' },
    });

    await expect(getUserId(request, env)).rejects.toBeInstanceOf(SupabaseConfigurationError);
    await expect(getUserId(request, env)).rejects.toThrow('Supabase is not configured');
  });

  it('still treats an unauthenticated request as a guest before configuration lookup', async () => {
    const request = new Request('https://worker.test/api/ai/generate');
    await expect(getUserId(request, env)).resolves.toBeNull();
  });
});


describe('effective paid membership for AI access', () => {
  const now = Date.parse('2026-11-10T12:00:00.000Z');

  it('does not grant access from a stale premium plan label alone', () => {
    expect(isEffectivePaidMembership({
      is_premium: false,
      plan_name: 'Diamond Elite VIP',
      renewal_date: '2026-12-10T12:00:00.000Z',
    }, now)).toBe(false);
  });

  it('allows active monthly, lifetime, and founder memberships', () => {
    expect(isEffectivePaidMembership({ is_premium: true, renewal_date: '2026-12-10T12:00:00.000Z' }, now)).toBe(true);
    expect(isEffectivePaidMembership({ is_premium: true, is_lifetime: true }, now)).toBe(true);
    expect(isEffectivePaidMembership({ is_premium: true, is_founder: true }, now)).toBe(true);
  });

  it('rejects expired and invalid expiry dates', () => {
    expect(isEffectivePaidMembership({ is_premium: true, renewal_date: '2026-11-09T12:00:00.000Z' }, now)).toBe(false);
    expect(isEffectivePaidMembership({ is_premium: true, renewal_date: 'not-a-date' }, now)).toBe(false);
  });

  it('does not grant paid access to a premium row with no expiry date', () => {
    // A missing renewal_date used to read as "paid forever". Only lifetime and founder are
    // permanent; a plain premium row has to carry a date that is still in the future.
    expect(isEffectivePaidMembership({ is_premium: true, plan_name: 'Gold' }, now)).toBe(false);
    expect(isEffectivePaidMembership({ is_premium: true, renewal_date: '' }, now)).toBe(false);
    expect(isEffectivePaidMembership({ is_premium: true, renewal_date: null }, now)).toBe(false);
  });
});

import { isGoldOrDiamondMembership } from './auth';
describe('isGoldOrDiamondMembership', () => {
  const now = Date.parse('2026-11-27T00:00:00Z');
  it('allows active gold and diamond only', () => {
    expect(isGoldOrDiamondMembership({ is_premium: true, plan_id: 'gold', renewal_date: '2026-12-10T12:00:00.000Z' }, now)).toBe(true);
    expect(isGoldOrDiamondMembership({ is_premium: true, plan_name: 'Diamond Elite VIP', renewal_date: '2026-12-10T12:00:00.000Z' }, now)).toBe(true);
    // No expiry date is not a membership any more, whatever the plan name says.
    expect(isGoldOrDiamondMembership({ is_premium: true, plan_id: 'gold' }, now)).toBe(false);
    expect(isGoldOrDiamondMembership({ is_premium: true, plan_id: 'silver', plan_name: 'Silver' }, now)).toBe(false);
    expect(isGoldOrDiamondMembership({ is_premium: false, plan_id: 'gold' }, now)).toBe(false);
    expect(isGoldOrDiamondMembership({ is_premium: true, plan_id: 'gold', renewal_date: '2026-01-01' }, now)).toBe(false);
    expect(isGoldOrDiamondMembership(null, now)).toBe(false);
  });
});

describe('the identity bridge', () => {
  // The session function refuses a member with two-factor on unless the call
  // names this device and its session, so the worker has to forward the
  // handshake the app sent it. Without this the worker resolved a signed-in
  // member as a guest and his Cosmo question was refused with "Sign in to
  // create quizzes or chat with Cosmo" (Youssef, 22 Dec 12:17).
  const bridgeEnv = {
    SUPABASE_URL: 'https://project.supabase.co',
    SUPABASE_ANON_KEY: 'test-anon-key',
  } as unknown as Env;

  it('forwards the device id and session token to the bootstrap', async () => {
    const calls: Array<{ url: string; init: RequestInit }> = [];
    const original = globalThis.fetch;
    globalThis.fetch = (async (url: unknown, init: unknown) => {
      calls.push({ url: String(url), init: init as RequestInit });
      return new Response(JSON.stringify({ app_user_uid: 'uid-1' }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }) as typeof fetch;
    try {
      const request = new Request('https://worker.test/api/ai/chat', {
        method: 'POST',
        headers: {
          Authorization: 'Bearer firebase-token',
          'x-qs-device-id': 'android-abc123',
          'x-qs-device-token': 'session-token-xyz',
        },
      });
      const bootstrap = await getMobileBootstrap(request, bridgeEnv);
      expect(bootstrap?.app_user_uid).toBe('uid-1');
      expect(calls).toHaveLength(1);
      expect(calls[0].url).toContain('/functions/v1/mobile-firebase-session-v2');
      expect(JSON.parse(String(calls[0].init.body))).toEqual({
        action: 'bootstrap',
        device_id: 'android-abc123',
        device_session_token: 'session-token-xyz',
      });
    } finally {
      globalThis.fetch = original;
    }
  });

  it('still asks for a bootstrap when the app sent no handshake', async () => {
    const calls: Array<RequestInit> = [];
    const original = globalThis.fetch;
    globalThis.fetch = (async (_url: unknown, init: unknown) => {
      calls.push(init as RequestInit);
      return new Response(JSON.stringify({ app_user_uid: 'uid-2' }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }) as typeof fetch;
    try {
      const request = new Request('https://worker.test/api/ai/chat', {
        headers: { Authorization: 'Bearer firebase-token' },
      });
      await getMobileBootstrap(request, bridgeEnv);
      expect(JSON.parse(String(calls[0].body))).toEqual({ action: 'bootstrap' });
    } finally {
      globalThis.fetch = original;
    }
  });
});

describe('unconfirmed email identity', () => {
  it('blocks email/password accounts that never confirmed, allows confirmed and OAuth', () => {
    expect(isUnconfirmedEmailIdentity({ app_metadata: { provider: 'email' } })).toBe(true);
    expect(isUnconfirmedEmailIdentity({ identities: [{ provider: 'email' }] })).toBe(true);
    expect(isUnconfirmedEmailIdentity({ app_metadata: { provider: 'email' }, email_confirmed_at: '2026-12-01T00:00:00Z' })).toBe(false);
    expect(isUnconfirmedEmailIdentity({ app_metadata: { provider: 'google' } })).toBe(false);
    expect(isUnconfirmedEmailIdentity(null)).toBe(false);
  });
});
