-- Renewing must never cost a paying member days they already paid for.
--
-- Both approval paths wrote renewal_date = now() + interval '30 days', so a
-- member who renewed with 10 days left was reset to 30 days from the tap and
-- lost those 10. The gift and reward-box paths already extend correctly with
-- greatest(coalesce(renewal_date, now()), now()) + interval; the paid paths
-- now do the same.
--
-- Lapsed rows behave exactly as before: a past renewal_date makes greatest()
-- return now(), so a late payment still starts a full period.
--
-- Trial grants are untouched: a trial is only approved when the account has no
-- live paid plan (user_has_live_paid_plan), so now() + duration is already the
-- right start and there is nothing to extend.
--
-- Bodies are otherwise verbatim from 20261218150000_security_hardening.sql.
-- Idempotent: re-running recreates the same two functions.

CREATE OR REPLACE FUNCTION public.approve_premium_request(
  p_request_id text,
  p_user_id text
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_request_user_id text;
  v_request_plan_name text;
  v_payment_screenshot text;
  v_request_status text;
  v_request_coupon_id text;
  v_trial_duration smallint;
  v_user_is_premium boolean;
  v_user_plan_name text;
  v_user_plan_id text;
  v_plan_id text;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.users
    WHERE uid = auth.uid()::text
      AND is_admin = true
  ) THEN
    RAISE EXCEPTION 'Administrator permission is required to approve subscriptions.'
      USING ERRCODE = '42501';
  END IF;

  SELECT user_id, plan_name, payment_screenshot, status, coupon_id
    INTO v_request_user_id, v_request_plan_name, v_payment_screenshot, v_request_status, v_request_coupon_id
  FROM public.premium_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_request_user_id IS NULL THEN
    RAISE EXCEPTION 'Subscription request was not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_request_user_id <> p_user_id THEN
    RAISE EXCEPTION 'Subscription request does not belong to the selected user.'
      USING ERRCODE = '42501';
  END IF;

  IF v_request_status IS DISTINCT FROM 'pending' THEN
    RAISE EXCEPTION 'Only pending subscription requests can be approved.'
      USING ERRCODE = 'P0001';
  END IF;

  IF v_payment_screenshot ~ '^TRIAL_OFFER_(7|14|30)_DAYS$' THEN
    v_trial_duration := (regexp_match(v_payment_screenshot, '^TRIAL_OFFER_(7|14|30)_DAYS$'))[1]::smallint;
  END IF;

  SELECT is_premium, plan_name, plan_id
    INTO v_user_is_premium, v_user_plan_name, v_user_plan_id
  FROM public.users
  WHERE uid = p_user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User profile was not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_trial_duration IS NOT NULL AND public.user_has_live_paid_plan(p_user_id) THEN
    RAISE EXCEPTION 'A trial cannot replace an active paid subscription.'
      USING ERRCODE = 'P0001';
  END IF;

  IF v_trial_duration IS NOT NULL AND public.user_has_used_trial(p_user_id) THEN
    RAISE EXCEPTION 'This account already used a free trial.'
      USING ERRCODE = 'P0001';
  END IF;

  PERFORM set_config('app.allow_subscription_update', 'on', true);

  UPDATE public.premium_requests
  SET status = 'approved',
      reject_reason = NULL,
      updated_at = now()
  WHERE id = p_request_id;

  IF v_trial_duration IS NOT NULL THEN
    UPDATE public.users
    SET is_premium = true,
        plan_name = v_request_plan_name,
        plan_id = format('trial_%sd', v_trial_duration),
        is_lifetime = false,
        is_founder = false,
        renewal_date = now() + make_interval(days => v_trial_duration),
        updated_at = now()
    WHERE uid = p_user_id;
  ELSE
    v_plan_id := CASE
      WHEN v_request_plan_name ILIKE '%diamond%' OR v_request_plan_name ILIKE '%ماسي%' THEN 'diamond'
      WHEN v_request_plan_name ILIKE '%gold%' OR v_request_plan_name ILIKE '%ذهبي%' THEN 'gold'
      WHEN v_request_plan_name ILIKE '%silver%' OR v_request_plan_name ILIKE '%فضي%' THEN 'silver'
      ELSE coalesce(v_user_plan_id, 'gold')
    END;

    UPDATE public.users
    SET is_premium = true,
        plan_name = v_request_plan_name,
        plan_id = v_plan_id,
        is_lifetime = false,
        -- C2: a paid diamond month is not founder/lifetime membership.
        is_founder = false,
        renewal_date = greatest(coalesce(renewal_date, now()), now()) + interval '30 days',
        updated_at = now()
    WHERE uid = p_user_id;
  END IF;

  -- Record the coupon redemption atomically with the approval. Any failure
  -- (inactive, expired, over the limit, already used by this user) raises and
  -- rolls back the approval, so counting can never silently drift.
  IF v_request_coupon_id IS NOT NULL THEN
    PERFORM public.record_coupon_usage_admin(
      v_request_coupon_id,
      p_user_id,
      coalesce(v_plan_id, v_request_plan_name),
      p_request_id
    );
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.approve_premium_request(TEXT,TEXT)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_premium_request(TEXT,TEXT)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.approve_premium_request_for(
  p_actor_uid TEXT,
  p_request_id TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT;
  v_plan_name TEXT;
  v_payment_screenshot TEXT;
  v_status TEXT;
  v_coupon_id TEXT;
  v_trial_duration SMALLINT;
  v_user_plan_id TEXT;
  v_plan_id TEXT;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL OR char_length(trim(p_request_id)) = 0
     OR char_length(p_request_id) > 256 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT user_id, plan_name, payment_screenshot, status, coupon_id
    INTO v_user_id, v_plan_name, v_payment_screenshot, v_status, v_coupon_id
  FROM public.premium_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF lower(COALESCE(v_status, '')) <> 'pending' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  IF v_payment_screenshot ~ '^TRIAL_OFFER_(7|14|30)_DAYS$' THEN
    v_trial_duration :=
      (regexp_match(v_payment_screenshot, '^TRIAL_OFFER_(7|14|30)_DAYS$'))[1]::smallint;
  END IF;

  SELECT plan_id INTO v_user_plan_id
  FROM public.users
  WHERE uid = v_user_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;

  IF v_trial_duration IS NOT NULL
     AND public.user_has_live_paid_plan(v_user_id) THEN
    RAISE EXCEPTION 'trial_cannot_replace_paid' USING ERRCODE = 'P0001';
  END IF;
  IF v_trial_duration IS NOT NULL
     AND public.user_has_used_trial(v_user_id) THEN
    RAISE EXCEPTION 'trial_already_used' USING ERRCODE = 'P0001';
  END IF;

  PERFORM set_config('app.allow_subscription_update', 'on', true);

  UPDATE public.premium_requests
  SET status = 'approved',
      reject_reason = NULL,
      reviewed_by = p_actor_uid,
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_request_id;

  IF v_trial_duration IS NOT NULL THEN
    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = format('trial_%sd', v_trial_duration),
        is_lifetime = false,
        is_founder = false,
        renewal_date = now() + make_interval(days => v_trial_duration),
        updated_at = now()
    WHERE uid = v_user_id;
  ELSE
    v_plan_id := CASE
      WHEN v_plan_name ILIKE '%diamond%' OR v_plan_name ILIKE '%ماسي%'
        THEN 'diamond'
      WHEN v_plan_name ILIKE '%gold%' OR v_plan_name ILIKE '%ذهبي%'
        THEN 'gold'
      WHEN v_plan_name ILIKE '%silver%' OR v_plan_name ILIKE '%فضي%'
        THEN 'silver'
      ELSE coalesce(v_user_plan_id, 'gold')
    END;

    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = v_plan_id,
        is_lifetime = false,
        -- C2: a paid diamond month is not founder/lifetime membership.
        is_founder = false,
        renewal_date = greatest(coalesce(renewal_date, now()), now()) + interval '30 days',
        updated_at = now()
    WHERE uid = v_user_id;
  END IF;

  IF v_coupon_id IS NOT NULL THEN
    PERFORM public.record_coupon_usage_admin(
      v_coupon_id,
      v_user_id,
      coalesce(v_plan_id, v_plan_name),
      p_request_id
    );
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.approve_premium_request_for(TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_premium_request_for(TEXT, TEXT)
  TO service_role;

