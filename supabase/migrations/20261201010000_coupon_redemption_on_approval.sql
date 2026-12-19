-- Record coupon usage when a discounted payment is approved.
--
-- Before this migration, discount coupons (<100%) were validated only in the
-- browser and their redemption was never recorded server-side: used_count
-- never moved, max_uses was not enforced, and the admin coupon tab showed
-- zeros. Now the coupon id travels on the premium request, and the approval
-- RPC records the redemption atomically with the approval, under the coupon
-- row lock, so the limit and the one-use-per-user rule hold even under
-- concurrent approvals.

ALTER TABLE public.premium_requests
  ADD COLUMN IF NOT EXISTS coupon_id TEXT REFERENCES public.coupon_codes(id);

CREATE INDEX IF NOT EXISTS idx_premium_requests_coupon_id
  ON public.premium_requests(coupon_id);

-- Admin-scoped counterpart of record_coupon_usage(). record_coupon_usage()
-- requires auth.uid() = p_user_id, so an administrator approving someone
-- else's payment cannot use it. Same lock and checks; the discount percent is
-- read from the coupon row, never trusted from the caller.
CREATE OR REPLACE FUNCTION public.record_coupon_usage_admin(
  p_coupon_id text,
  p_user_id text,
  p_plan_id text DEFAULT NULL,
  p_order_id text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_usage_id text;
  v_coupon public.coupon_codes%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.users
    WHERE uid = auth.uid()::text
      AND is_admin = true
  ) THEN
    RAISE EXCEPTION 'Administrator permission is required to record coupon usage.'
      USING ERRCODE = '42501';
  END IF;

  IF p_coupon_id IS NULL OR p_user_id IS NULL THEN
    RAISE EXCEPTION 'Invalid coupon request';
  END IF;

  SELECT * INTO v_coupon
  FROM public.coupon_codes
  WHERE id = trim(p_coupon_id)
  FOR UPDATE;

  IF NOT FOUND THEN RAISE EXCEPTION 'Coupon not found'; END IF;
  IF NOT v_coupon.is_active THEN RAISE EXCEPTION 'Coupon is inactive'; END IF;
  IF v_coupon.expiry_date IS NOT NULL AND v_coupon.expiry_date < now() THEN
    RAISE EXCEPTION 'Coupon has expired';
  END IF;
  IF v_coupon.used_count >= v_coupon.max_uses THEN
    RAISE EXCEPTION 'Coupon usage limit reached';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.coupon_usages
    WHERE coupon_id = v_coupon.id AND user_id = p_user_id
  ) THEN
    RAISE EXCEPTION 'User has already used this coupon';
  END IF;

  v_usage_id := 'cu_' || extract(epoch from clock_timestamp())::bigint
    || '_' || substr(md5(random()::text), 1, 8);

  INSERT INTO public.coupon_usages (id, coupon_id, user_id, discount_percent, plan_id, order_id)
  VALUES (v_usage_id, v_coupon.id, p_user_id, v_coupon.discount_percent, p_plan_id, p_order_id);

  UPDATE public.coupon_codes
  SET used_count = used_count + 1
  WHERE id = v_coupon.id;

  RETURN v_usage_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_coupon_usage_admin(TEXT,TEXT,TEXT,TEXT)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_coupon_usage_admin(TEXT,TEXT,TEXT,TEXT)
  TO authenticated;

-- approve_premium_request with coupon redemption: identical to the baseline
-- function, plus it reads the request's coupon_id and, after the subscription
-- update, records the redemption. A redemption failure raises and rolls the
-- whole approval back, so a paid approval can never slip through uncounted.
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

  IF v_trial_duration IS NOT NULL
     AND v_user_is_premium = true
     AND coalesce(v_user_plan_name, '') NOT ILIKE '%تجريب%'
     AND coalesce(v_user_plan_name, '') NOT ILIKE '%trial%'
     AND coalesce(v_user_plan_id, '') NOT ILIKE '%trial%' THEN
    RAISE EXCEPTION 'A trial cannot replace an active paid subscription.'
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
        is_founder = v_plan_id = 'diamond',
        renewal_date = now() + interval '30 days',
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

NOTIFY pgrst, 'reload schema';
