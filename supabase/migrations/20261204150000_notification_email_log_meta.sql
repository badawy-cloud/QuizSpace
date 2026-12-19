-- Additive: lets the weekly report remember last week's rank to show the change.
ALTER TABLE public.notification_email_log ADD COLUMN IF NOT EXISTS meta JSONB;
