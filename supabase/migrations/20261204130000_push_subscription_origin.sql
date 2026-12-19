-- Additive: remember which web origin a push subscription belongs to, so each device gets a push once.
ALTER TABLE public.push_subscriptions ADD COLUMN IF NOT EXISTS origin text;
CREATE TABLE IF NOT EXISTS public.push_subscriptions_backup_20261204 AS SELECT * FROM public.push_subscriptions;
ALTER TABLE public.push_subscriptions_backup_20261204 ENABLE ROW LEVEL SECURITY;

DROP FUNCTION IF EXISTS public.save_push_subscription(TEXT, TEXT, TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.save_push_subscription(
  p_endpoint TEXT, p_p256dh TEXT, p_auth TEXT, p_user_agent TEXT DEFAULT NULL, p_origin TEXT DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid TEXT := auth.uid()::text;
BEGIN
  IF v_uid IS NULL OR p_endpoint IS NULL OR length(p_endpoint) < 10 THEN
    RAISE EXCEPTION 'Invalid push subscription';
  END IF;
  INSERT INTO public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent, origin, updated_at)
  VALUES (v_uid, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 500), left(p_origin, 200), now())
  ON CONFLICT (endpoint) DO UPDATE
    SET user_id = EXCLUDED.user_id, p256dh = EXCLUDED.p256dh, auth = EXCLUDED.auth,
        user_agent = EXCLUDED.user_agent, origin = EXCLUDED.origin, updated_at = now();
END; $$;
REVOKE ALL ON FUNCTION public.save_push_subscription(TEXT, TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_push_subscription(TEXT, TEXT, TEXT, TEXT, TEXT) TO authenticated;
NOTIFY pgrst, 'reload schema';
