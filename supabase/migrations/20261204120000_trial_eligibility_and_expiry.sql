-- Trial eligibility: additive only. No data is deleted.
-- Rule 1: a live paid subscriber (lifetime, founder, or premium with a missing/future
--         renewal date, and not a trial plan) cannot request or receive a trial.
-- Rule 2: an account that already had an approved trial never gets another one.

CREATE OR REPLACE FUNCTION public.user_has_live_paid_plan(p_uid text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT coalesce((
    SELECT (u.is_lifetime = true OR u.is_founder = true
            OR (u.is_premium = true AND (u.renewal_date IS NULL OR u.renewal_date > now())))
           AND coalesce(u.plan_name,'') NOT ILIKE '%تجريب%'
           AND coalesce(u.plan_name,'') NOT ILIKE '%trial%'
           AND coalesce(u.plan_id,'') NOT ILIKE '%trial%'
    FROM public.users u WHERE u.uid = p_uid
  ), false);
$$;

CREATE OR REPLACE FUNCTION public.user_has_used_trial(p_uid text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.premium_requests r
                 WHERE r.user_id = p_uid AND r.status = 'approved'
                   AND r.payment_screenshot LIKE 'TRIAL\_OFFER\_%')
      OR EXISTS (SELECT 1 FROM public.users u
                 WHERE u.uid = p_uid AND coalesce(u.plan_id,'') LIKE 'trial\_%');
$$;
GRANT EXECUTE ON FUNCTION public.user_has_live_paid_plan(text), public.user_has_used_trial(text) TO authenticated;

-- Block creating trial requests (server side).
CREATE OR REPLACE FUNCTION public.guard_trial_request_insert()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF coalesce(NEW.payment_screenshot,'') LIKE 'TRIAL\_OFFER\_%' THEN
    IF public.user_has_live_paid_plan(NEW.user_id) THEN
      RAISE EXCEPTION 'Trial not available: you already have an active paid subscription.' USING ERRCODE='P0001';
    END IF;
    IF public.user_has_used_trial(NEW.user_id) THEN
      RAISE EXCEPTION 'Trial not available: this account already used a free trial.' USING ERRCODE='P0001';
    END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS guard_trial_request_insert ON public.premium_requests;
CREATE TRIGGER guard_trial_request_insert BEFORE INSERT ON public.premium_requests
  FOR EACH ROW EXECUTE FUNCTION public.guard_trial_request_insert();

-- approve_premium_request: replace the stale "is_premium flag" lock with the live-plan check
-- and add the "already took a trial" check. (Rest of the function unchanged; see
-- 20261201010000_coupon_redemption_on_approval.sql.) Applied via CREATE OR REPLACE in the
-- migration file in the repo.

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


-- One-off cleanup: close (not delete) pending/needs_info trial requests that are now ineligible.
UPDATE public.premium_requests r
SET status = 'rejected',
    reject_reason = 'تم إغلاق الطلب تلقائياً: الحساب غير مؤهل للتجربة (لديه اشتراك مدفوع فعّال أو استخدم تجربة سابقة).',
    updated_at = now()
WHERE r.payment_screenshot LIKE 'TRIAL\_OFFER\_%'
  AND r.status IN ('pending','needs_info')
  AND (public.user_has_live_paid_plan(r.user_id) OR public.user_has_used_trial(r.user_id));

NOTIFY pgrst, 'reload schema';
-- Applied live 2026-12-04 (expiry part below).
CREATE TABLE IF NOT EXISTS public.users_expiry_backup_20261204 AS
SELECT uid, is_premium, plan_name, plan_id, renewal_date, is_lifetime, is_founder, now() AS backed_up_at
FROM public.users
WHERE is_premium = true AND renewal_date IS NOT NULL AND renewal_date <= now()
  AND coalesce(is_lifetime,false) = false AND coalesce(is_founder,false) = false;
ALTER TABLE public.users_expiry_backup_20261204 ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.expire_lapsed_subscriptions()
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n integer;
BEGIN
  PERFORM set_config('app.allow_subscription_update', 'on', true);
  UPDATE public.users SET is_premium = false, updated_at = now()
  WHERE is_premium = true AND renewal_date IS NOT NULL AND renewal_date <= now()
    AND coalesce(is_lifetime,false) = false AND coalesce(is_founder,false) = false;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.expire_lapsed_subscriptions() FROM PUBLIC, anon, authenticated;

SELECT public.expire_lapsed_subscriptions();

GRANT EXECUTE ON FUNCTION public.expire_lapsed_subscriptions() TO service_role;
