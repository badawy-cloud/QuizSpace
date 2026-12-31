-- Login-approval push to a killed app (Youssef, 31 Dec): an FCM token is
-- bound to the account-security device session that registered it, so the
-- account-security Edge Function can send a number-matching approval
-- request only to devices that are trusted at send time and never to the
-- requesting device. Legacy tokens keep a NULL binding and receive no
-- approval push until the updated app re-registers them.
--
-- device_tokens was created live before migrations tracked it; the CREATE
-- below only matters for a fresh project and matches the live shape
-- (user_id TEXT -> users(uid), token unique).
CREATE TABLE IF NOT EXISTS public.device_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  token TEXT NOT NULL UNIQUE,
  platform TEXT NOT NULL DEFAULT 'android',
  app_version TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.device_tokens
  ADD COLUMN IF NOT EXISTS security_device_id TEXT;

CREATE INDEX IF NOT EXISTS idx_device_tokens_user_security_device
  ON public.device_tokens (user_id, security_device_id);

-- Tokens are written only by Edge Functions resolving the caller's
-- identity server-side; clients never touch the table directly.
ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.device_tokens FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.device_tokens TO service_role;
