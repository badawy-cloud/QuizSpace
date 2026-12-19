-- A browser push endpoint belongs to ONE device. When a second account (for example an admin
-- account) signs in on the same browser, the old upsert hit the RLS update policy (the row is
-- owned by the previous user) and failed silently, so that account never got a subscription.
-- This RPC lets the signed-in user take over the endpoint of the device they are using.
CREATE OR REPLACE FUNCTION public.save_push_subscription(
  p_endpoint TEXT,
  p_p256dh TEXT,
  p_auth TEXT,
  p_user_agent TEXT DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_uid TEXT := auth.uid()::text;
BEGIN
  IF v_uid IS NULL OR p_endpoint IS NULL OR length(p_endpoint) < 10 THEN
    RAISE EXCEPTION 'Invalid push subscription';
  END IF;
  INSERT INTO public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent, updated_at)
  VALUES (v_uid, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 500), now())
  ON CONFLICT (endpoint) DO UPDATE
    SET user_id = EXCLUDED.user_id,
        p256dh = EXCLUDED.p256dh,
        auth = EXCLUDED.auth,
        user_agent = EXCLUDED.user_agent,
        updated_at = now();
END;
$$;
REVOKE ALL ON FUNCTION public.save_push_subscription(TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_push_subscription(TEXT, TEXT, TEXT, TEXT) TO authenticated;
