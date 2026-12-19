-- Additive: per-user toggle for offer emails (default on; every offer email carries a one-click unsubscribe).
ALTER TABLE public.user_notification_preferences ADD COLUMN IF NOT EXISTS offer_emails BOOLEAN NOT NULL DEFAULT TRUE;
