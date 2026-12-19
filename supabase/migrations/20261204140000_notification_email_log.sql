-- Additive: dedupe log for feature emails (new quiz, weekly report). Service role only.
CREATE TABLE IF NOT EXISTS public.notification_email_log (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  ref_id TEXT NOT NULL,
  sent_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (user_id, kind, ref_id)
);
ALTER TABLE public.notification_email_log ENABLE ROW LEVEL SECURITY;
CREATE INDEX IF NOT EXISTS notification_email_log_kind_sent_idx ON public.notification_email_log (kind, sent_at DESC);
