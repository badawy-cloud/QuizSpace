-- Unified account security for web (Supabase Auth) and app (Firebase Auth):
-- one TOTP enrollment, real device sessions, number-matching login approval,
-- email-code fallback and scheduled account deletion. Every table here is
-- service-role only: clients never read or write them directly, the
-- account-security Edge Function is the single door (same pattern as
-- mobile_firebase_identity_links). Apply this file once in the Supabase SQL
-- editor; until then the Edge Function answers "security_not_ready" and the
-- clients keep working exactly as before.

CREATE TABLE IF NOT EXISTS public.qs_account_security (
  user_id TEXT PRIMARY KEY REFERENCES public.users(uid) ON DELETE CASCADE,
  -- AES-GCM ciphertext (base64 iv.ciphertext) of the base32 TOTP secret.
  -- The key lives only in the Edge Function environment.
  totp_secret_enc TEXT,
  totp_enabled BOOLEAN NOT NULL DEFAULT false,
  pending_secret_enc TEXT,
  pending_expires_at TIMESTAMPTZ,
  -- SHA-256 hashes of one-time recovery codes; plaintext is shown once.
  recovery_code_hashes TEXT[] NOT NULL DEFAULT '{}',
  failed_attempts INTEGER NOT NULL DEFAULT 0,
  locked_until TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.qs_device_sessions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  -- Client-generated stable id for this browser / phone installation.
  device_id TEXT NOT NULL,
  platform TEXT NOT NULL DEFAULT 'web' CHECK (platform IN ('web', 'android', 'ios')),
  device_name TEXT NOT NULL DEFAULT '',
  user_agent TEXT,
  ip_address TEXT,
  location TEXT,
  -- SHA-256 of the session token the client holds; never the token itself.
  session_token_hash TEXT,
  -- Supabase Auth session id (web), so revoking can kill the refresh token.
  auth_session_id TEXT,
  -- True once this device passed the second factor (or 2FA was off).
  trusted BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  revoked_at TIMESTAMPTZ,
  UNIQUE (user_id, device_id)
);
CREATE INDEX IF NOT EXISTS idx_qs_device_sessions_user
  ON public.qs_device_sessions (user_id, last_seen_at DESC);

CREATE TABLE IF NOT EXISTS public.qs_login_challenges (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  device_session_id UUID NOT NULL REFERENCES public.qs_device_sessions(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('approval', 'email')),
  -- Number-matching: the new device shows match_number, a trusted device
  -- must pick it out of options. Email: only the hash of the code is kept.
  match_number INTEGER,
  options INTEGER[] NOT NULL DEFAULT '{}',
  code_hash TEXT,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'approved', 'denied', 'expired', 'consumed')),
  attempts INTEGER NOT NULL DEFAULT 0,
  requester_device_name TEXT NOT NULL DEFAULT '',
  requester_platform TEXT NOT NULL DEFAULT 'web',
  requester_ip TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ NOT NULL,
  resolved_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_qs_login_challenges_user
  ON public.qs_login_challenges (user_id, status, created_at DESC);

CREATE TABLE IF NOT EXISTS public.qs_account_deletion_requests (
  user_id TEXT PRIMARY KEY REFERENCES public.users(uid) ON DELETE CASCADE,
  requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  delete_after TIMESTAMPTZ NOT NULL,
  status TEXT NOT NULL DEFAULT 'scheduled'
    CHECK (status IN ('scheduled', 'cancelled', 'done'))
);

ALTER TABLE public.qs_account_security ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.qs_device_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.qs_login_challenges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.qs_account_deletion_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.qs_account_security FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.qs_device_sessions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.qs_login_challenges FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.qs_account_deletion_requests FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.qs_account_security TO service_role;
GRANT ALL ON TABLE public.qs_device_sessions TO service_role;
GRANT ALL ON TABLE public.qs_login_challenges TO service_role;
GRANT ALL ON TABLE public.qs_account_deletion_requests TO service_role;

-- Revoking a web session must kill its Supabase refresh token too, not just
-- hide the row. auth.sessions is not reachable through PostgREST, so this
-- narrow SECURITY DEFINER door deletes exactly one session row by id.
-- Service role only.
CREATE OR REPLACE FUNCTION public.qs_revoke_auth_session(p_session_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = auth, pg_temp
AS $$
DECLARE
  v_deleted INTEGER;
BEGIN
  DELETE FROM auth.sessions WHERE id = p_session_id;
  GET DIAGNOSTICS v_deleted = ROW_COUNT;
  RETURN v_deleted > 0;
END;
$$;
REVOKE ALL ON FUNCTION public.qs_revoke_auth_session(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.qs_revoke_auth_session(UUID) TO service_role;
