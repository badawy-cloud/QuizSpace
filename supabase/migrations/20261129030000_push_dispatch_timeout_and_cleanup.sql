-- 1) Failure counter so endpoints that keep failing are pruned.
ALTER TABLE public.push_subscriptions ADD COLUMN IF NOT EXISTS fail_count INTEGER NOT NULL DEFAULT 0;

-- 2) Keep only the newest 5 subscriptions per user (one-time cleanup).
DELETE FROM public.push_subscriptions ps USING (
  SELECT id, row_number() OVER (PARTITION BY user_id ORDER BY updated_at DESC) AS rn FROM public.push_subscriptions
) x WHERE ps.id = x.id AND x.rn > 5;

-- 3) save_push_subscription: take over the endpoint, reset failures, keep newest 5 per user.
CREATE OR REPLACE FUNCTION public.save_push_subscription(
  p_endpoint TEXT, p_p256dh TEXT, p_auth TEXT, p_user_agent TEXT DEFAULT NULL
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid TEXT := auth.uid()::text;
BEGIN
  IF v_uid IS NULL OR p_endpoint IS NULL OR length(p_endpoint) < 10 THEN
    RAISE EXCEPTION 'Invalid push subscription';
  END IF;
  INSERT INTO public.push_subscriptions (user_id, endpoint, p256dh, auth, user_agent, updated_at, fail_count)
  VALUES (v_uid, p_endpoint, p_p256dh, p_auth, left(p_user_agent, 500), now(), 0)
  ON CONFLICT (endpoint) DO UPDATE
    SET user_id = EXCLUDED.user_id, p256dh = EXCLUDED.p256dh, auth = EXCLUDED.auth,
        user_agent = EXCLUDED.user_agent, updated_at = now(), fail_count = 0;
  DELETE FROM public.push_subscriptions
  WHERE user_id = v_uid AND id NOT IN (
    SELECT id FROM public.push_subscriptions WHERE user_id = v_uid ORDER BY updated_at DESC LIMIT 5);
END;$$;
REVOKE ALL ON FUNCTION public.save_push_subscription(TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_push_subscription(TEXT, TEXT, TEXT, TEXT) TO authenticated;

-- 4) Trigger: longer pg_net timeout.
CREATE OR REPLACE FUNCTION public.push_dispatch_on_notification()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions AS $$
DECLARE v_url TEXT; v_secret TEXT;
BEGIN
  IF NEW.user_id IS NULL THEN RETURN NEW; END IF;
  SELECT dispatch_url, dispatch_secret INTO v_url, v_secret FROM public.app_push_config WHERE id = 1;
  IF v_url IS NULL OR v_url = '' OR v_secret IS NULL OR v_secret = '' THEN RETURN NEW; END IF;
  BEGIN
    PERFORM net.http_post(
      url := v_url,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-dispatch-secret', v_secret),
      body := jsonb_build_object('notification_id', NEW.id),
      timeout_milliseconds := 20000
    );
  EXCEPTION WHEN OTHERS THEN NULL;
  END;
  RETURN NEW;
END;$$;

-- 5) Detach a device's endpoint from the signed-in account on logout.
CREATE OR REPLACE FUNCTION public.remove_push_subscription(p_endpoint TEXT)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  DELETE FROM public.push_subscriptions WHERE endpoint = p_endpoint AND user_id = auth.uid()::text;
$$;
REVOKE ALL ON FUNCTION public.remove_push_subscription(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_push_subscription(TEXT) TO authenticated;

-- 6) Clean up: admin_alert rows must belong to admins only.
DELETE FROM public.notifications n WHERE n.type = 'admin_alert'
  AND NOT EXISTS (SELECT 1 FROM public.users u WHERE u.uid = n.user_id AND u.is_admin = true);
