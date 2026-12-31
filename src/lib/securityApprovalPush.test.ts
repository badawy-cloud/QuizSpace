import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  approvalDeepLink,
  buildApprovalFcmMessage,
  buildGeneralFcmMessage,
  parseFcmServiceAccount,
  selectTrustedApprovalTokens,
  validatePushTokenRegistration,
} from '../../supabase/functions/_shared/fcmPush';

const NOW = Date.parse('2026-12-31T12:00:00.000Z');
const CHALLENGE = '123e4567-e89b-12d3-a456-426614174000';

describe('approval FCM payload', () => {
  it('is high-priority notification+data with the challenge deep link', () => {
    const payload = buildApprovalFcmMessage({
      token: 'token-abc',
      challengeId: CHALLENGE,
      requesterDeviceName: 'Android · تطبيق Quiz Space',
      expiresAt: new Date(NOW + 5 * 60_000).toISOString(),
      nowMs: NOW,
    }) as { message: Record<string, any> };
    const message = payload.message;
    expect(message.token).toBe('token-abc');
    expect(message.notification.title).toContain('تسجيل دخول');
    expect(message.data).toMatchObject({
      type: 'security_approval',
      category: 'security',
      challenge_id: CHALLENGE,
      link: approvalDeepLink(CHALLENGE),
    });
    expect(message.android.priority).toBe('HIGH');
    expect(message.android.ttl).toBe('300s');
    expect(message.android.collapse_key).toBe(`security-approval-${CHALLENGE}`);
    expect(message.android.notification.channel_id).toBe('quizspace_security');
    expect(message.android.notification.visibility).toBe('PRIVATE');
    expect(message.apns.headers['apns-priority']).toBe('10');
  });

  it('never carries the match number or the options', () => {
    const payload = buildApprovalFcmMessage({
      token: 'token-abc',
      challengeId: CHALLENGE,
      requesterDeviceName: 'phone',
      expiresAt: new Date(NOW + 60_000).toISOString(),
      nowMs: NOW,
    });
    const serialized = JSON.stringify(payload);
    expect(serialized).not.toContain('match_number');
    expect(serialized).not.toContain('options');
  });

  it('refuses to send for an expired challenge and caps the TTL', () => {
    expect(buildApprovalFcmMessage({
      token: 'token-abc',
      challengeId: CHALLENGE,
      requesterDeviceName: 'phone',
      expiresAt: new Date(NOW - 1_000).toISOString(),
      nowMs: NOW,
    })).toBeNull();
    const payload = buildApprovalFcmMessage({
      token: 'token-abc',
      challengeId: CHALLENGE,
      requesterDeviceName: 'phone',
      expiresAt: new Date(NOW + 24 * 3600_000).toISOString(),
      nowMs: NOW,
    }) as { message: Record<string, any> };
    expect(payload.message.android.ttl).toBe('3600s');
  });
});

describe('trusted-token selection', () => {
  const rows = [
    { id: '1', token: 'trusted-token', security_device_id: 'phone-a' },
    { id: '2', token: 'requester-token', security_device_id: 'phone-b' },
    { id: '3', token: 'untrusted-token', security_device_id: 'phone-c' },
    { id: '4', token: 'legacy-token', security_device_id: null },
    { id: '5', token: 'trusted-token', security_device_id: 'phone-a' },
  ];

  it('keeps only currently-trusted, bound, non-requester tokens, deduped', () => {
    const selected = selectTrustedApprovalTokens(rows, ['phone-a', 'phone-b'], 'phone-b');
    expect(selected.map((row) => row.id)).toEqual(['1']);
  });

  it('a revoked device stops receiving: it leaves the trusted set', () => {
    expect(selectTrustedApprovalTokens(rows, [], 'phone-b')).toEqual([]);
  });
});

describe('token registration validation', () => {
  it('accepts a plausible token and platform', () => {
    expect(validatePushTokenRegistration({ token: 'a'.repeat(64), platform: 'android' }))
      .toEqual({ token: 'a'.repeat(64), platform: 'android' });
    expect(validatePushTokenRegistration({ token: 'b'.repeat(64), platform: 'ios' })?.platform)
      .toBe('ios');
  });

  it('refuses short, spaced or platform-less registrations', () => {
    expect(validatePushTokenRegistration({ token: 'short', platform: 'android' })).toBeNull();
    expect(validatePushTokenRegistration({ token: `${'a'.repeat(30)} ${'b'.repeat(30)}`, platform: 'android' })).toBeNull();
    expect(validatePushTokenRegistration({ token: 'a'.repeat(64), platform: 'web' })).toBeNull();
    expect(validatePushTokenRegistration({})).toBeNull();
  });
});

describe('service account parsing', () => {
  it('accepts only a real service-account shape', () => {
    const good = JSON.stringify({
      project_id: 'quiz--space',
      client_email: 'firebase-adminsdk@example.iam.gserviceaccount.com',
      private_key: '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n',
    });
    expect(parseFcmServiceAccount(good)?.project_id).toBe('quiz--space');
    expect(parseFcmServiceAccount('')).toBeNull();
    expect(parseFcmServiceAccount(undefined)).toBeNull();
    expect(parseFcmServiceAccount('not json')).toBeNull();
    // A Supabase service-role JWT or shared secret is not an FCM credential.
    expect(parseFcmServiceAccount(JSON.stringify({ project_id: 'x' }))).toBeNull();
  });
});

describe('general payload stays on the default channel', () => {
  it('builds the existing shape', () => {
    const payload = buildGeneralFcmMessage({
      token: 't', title: 'hi', body: 'there', link: '/#/rewards',
      category: 'reward', notificationId: 'n1',
    }) as { message: Record<string, any> };
    expect(payload.message.android.notification.channel_id).toBe('quizspace_default');
    expect(payload.message.data).toEqual({
      link: '/#/rewards', category: 'reward', notification_id: 'n1',
    });
  });
});

describe('approval push wiring contract', () => {
  const edge = readFileSync(
    new URL('../../supabase/functions/account-security/index.ts', import.meta.url), 'utf8');
  const dispatch = readFileSync(
    new URL('../../supabase/functions/dispatch-notification-push/index.ts', import.meta.url), 'utf8');
  const migration = readFileSync(
    new URL('../../supabase/migrations/20261231153000_trusted_device_approval_push.sql', import.meta.url), 'utf8');

  it('account-security sends targeted approval push and binds tokens', () => {
    expect(edge).toContain('selectTrustedApprovalTokens');
    expect(edge).toContain('buildApprovalFcmMessage');
    expect(edge).toContain('case "register_push_token"');
    expect(edge).toContain('case "unregister_push_token"');
    expect(edge).toContain('security_device_id: str(found.session.device_id, 128)');
    // Both challenge-creation paths notify.
    expect(edge.match(/notifyApprovalRequest\(ctx, identity\.uid, challenge/g)).toHaveLength(2);
  });

  it('generic dispatch cannot duplicate or leak the approval push', () => {
    expect(dispatch).toContain("notification.type === 'security'");
    expect(dispatch).toContain('security_targeted_elsewhere');
  });

  it('migration binds tokens to security devices, service-role only', () => {
    expect(migration).toContain('ADD COLUMN IF NOT EXISTS security_device_id TEXT');
    expect(migration).toContain('REVOKE ALL ON TABLE public.device_tokens FROM PUBLIC, anon, authenticated');
  });

  it('rate limits and one-channel rules are untouched', () => {
    expect(edge).toContain('CHANNEL_HOURLY_LIMIT = 5');
    expect(edge).toContain('CHANNEL_COOLDOWN_MS = 60_000');
    expect(edge).toContain('expirePendingChannel(ctx, String(found.session.id), "approval")');
    expect(edge).toContain('expirePendingChannel(ctx, String(found.session.id), "email")');
  });
});
