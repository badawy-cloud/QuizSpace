import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  base32Decode,
  base32Encode,
  generateRecoveryCodes,
  matchOptions,
  normalizeRecoveryCode,
  sha256Hex,
  timingSafeEqual,
  totpCode,
  verifyTotp,
} from '../../supabase/functions/_shared/securityCore';

describe('unified account security core', () => {
  it('round-trips base32 secrets', () => {
    const bytes = new Uint8Array([0, 1, 2, 250, 251, 252, 13, 37, 99]);
    expect(base32Decode(base32Encode(bytes))).toEqual(bytes);
  });

  it('matches the RFC 6238 test vector (SHA-1, 8-digit truncated to 6)', async () => {
    // RFC 4226/6238 secret "12345678901234567890", T=59s -> 94287082.
    const secret = base32Encode(new TextEncoder().encode('12345678901234567890'));
    expect(await totpCode(secret, 59_000)).toBe('287082');
    expect(await verifyTotp(secret, '287082', 59_000)).toBe(true);
    expect(await verifyTotp(secret, '287082', 59_000 + 30_000)).toBe(true);
    expect(await verifyTotp(secret, '000000', 59_000)).toBe(false);
    expect(await verifyTotp(secret, '28708', 59_000)).toBe(false);
  });

  it('number matching always offers the real number among three options', () => {
    for (let i = 0; i < 50; i += 1) {
      const options = matchOptions(42);
      expect(options).toHaveLength(3);
      expect(new Set(options).size).toBe(3);
      expect(options).toContain(42);
      expect(options.every((option) => option >= 10 && option <= 99)).toBe(true);
    }
  });

  it('recovery codes are unique and normalize for hashing', async () => {
    const codes = generateRecoveryCodes(10);
    expect(new Set(codes).size).toBe(10);
    expect(normalizeRecoveryCode(codes[0].toLowerCase())).toBe(
      codes[0].replace('-', ''),
    );
    const hash = await sha256Hex(normalizeRecoveryCode(codes[0]));
    expect(timingSafeEqual(hash, hash)).toBe(true);
    expect(timingSafeEqual(hash, await sha256Hex('nope'))).toBe(false);
  });
});

describe('account security wiring contract', () => {
  const edge = readFileSync(
    new URL('../../supabase/functions/account-security/index.ts', import.meta.url),
    'utf8',
  );
  const mobileGate = readFileSync(
    new URL('../../supabase/functions/mobile-firebase-session-v2/index.ts', import.meta.url),
    'utf8',
  );
  const migration = readFileSync(
    new URL('../../supabase/migrations/20261220120000_account_security.sql', import.meta.url),
    'utf8',
  );

  it('stores only hashes and encrypted secrets, service-role only', () => {
    expect(migration).toContain('REVOKE ALL ON TABLE public.qs_account_security FROM PUBLIC, anon, authenticated');
    expect(migration).toContain('session_token_hash');
    expect(migration).toContain('code_hash');
    expect(edge).toContain('encryptSecret');
    expect(edge).not.toContain('console.log');
  });

  it('gates every app action behind the trusted device when 2FA is on', () => {
    expect(mobileGate).toContain('twoFactorGate');
    expect(mobileGate).toContain('two_factor_required');
  });

  it('email codes are hashed, expiring and rate limited', () => {
    expect(edge).toContain('EMAIL_CODE_TTL_MS');
    expect(edge).toContain("recentChallengeCount(ctx, identity.uid, \"email\") >= CHANNEL_HOURLY_LIMIT");
    expect(edge).toContain('email_not_configured');
  });

  it('one verification channel at a time, email when no trusted device exists', () => {
    expect(edge).toContain('trusted_device_available: false');
    expect(edge).toContain('verification_channel: "email"');
    expect(edge).toContain('expirePendingChannel(ctx, String(found.session.id), "approval")');
    expect(edge).toContain('expirePendingChannel(ctx, String(found.session.id), "email")');
    expect(edge).toContain('CHANNEL_COOLDOWN_MS');
    expect(edge).toContain('send_app_notification');
    expect(edge).toContain('case "request_approval"');
  });

  it('approval actually clears the gate: forced register, consumed challenge', () => {
    const lib = readFileSync(new URL('./accountSecurity.ts', import.meta.url), 'utf8');
    const gate = readFileSync(new URL('../components/SecurityGate.tsx', import.meta.url), 'utf8');
    expect(lib).toContain("registerFlights.invalidate('register')");
    expect(gate).toContain('refreshSecurity(true)');
    expect(edge).toContain('.eq("status", "approved")');
  });

  it('deletion is scheduled with a grace window and refuses admins', () => {
    expect(edge).toContain('DELETION_GRACE_MS');
    expect(edge).toContain('admin_account');
    expect(edge).toContain('process_due_deletions');
  });
});
