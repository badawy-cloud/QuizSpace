-- Security hardening (audit C1, C2, H1, H2, M3, M4).
--
-- MANUAL APPLY: run this whole file once in the Supabase SQL editor (or via
-- the migration pipeline) as the project owner. It is idempotent: re-running
-- it re-creates the same policies/functions and re-applies the same revokes.
-- Nothing here deletes data.
--
-- After applying, one manual step remains for the coupon bar: coupons are
-- private by default now, so mark the one coupon the games page may
-- advertise, e.g.
--   UPDATE public.coupon_codes SET is_public = true WHERE code = '<CODE>';
-- (admin_save_coupon does not touch is_public, so later admin edits of that
-- coupon keep the flag.)

-- ===========================================================================
-- C1: coupon_codes was SELECT USING (true) -- every code, including private
-- 100% codes, was enumerable by anon. Coupons are private unless the owner
-- explicitly publishes one for the coupon bar; validating a code the user
-- already knows goes through get_coupon_by_code (exact match, below).
-- ===========================================================================

ALTER TABLE public.coupon_codes
  ADD COLUMN IF NOT EXISTS is_public BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE public.coupon_codes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS coupon_codes_read ON public.coupon_codes;
CREATE POLICY coupon_codes_read
  ON public.coupon_codes FOR SELECT TO authenticated
  USING (
    public.current_user_is_admin()
    OR (
      is_public = true
      AND is_active = true
      AND (expiry_date IS NULL OR expiry_date > now())
      AND used_count < max_uses
    )
  );

REVOKE ALL ON TABLE public.coupon_codes FROM anon;
REVOKE SELECT ON TABLE public.coupon_codes FROM PUBLIC;
GRANT SELECT ON TABLE public.coupon_codes TO authenticated;

-- Exact-code lookup for a code the caller already typed. Same signature and
-- return type as the baseline (RETURNS SETOF coupon_codes), so existing
-- clients keep working; only the fields coupon validation needs are filled,
-- created_at/is_public are not disclosed, and there is no pattern matching:
-- the code must match exactly (case-insensitively), never by id or wildcard.
CREATE OR REPLACE FUNCTION public.get_coupon_by_code(p_code TEXT)
RETURNS SETOF public.coupon_codes
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row public.coupon_codes%ROWTYPE;
BEGIN
  IF p_code IS NULL OR trim(p_code) = '' THEN
    RETURN;
  END IF;
  SELECT * INTO v_row
  FROM public.coupon_codes
  WHERE upper(code) = upper(trim(p_code))
  LIMIT 1;
  IF NOT FOUND THEN
    RETURN;
  END IF;
  v_row.created_at := NULL;
  v_row.is_public := false;
  RETURN NEXT v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.get_coupon_by_code(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_coupon_by_code(TEXT) TO anon, authenticated;

-- ===========================================================================
-- C2: approving a diamond request set is_founder = (plan = 'diamond'), and
-- founder membership never expires -- a 30-day diamond payment silently
-- became lifetime. Both approval paths (web + app twin) now always write
-- is_founder = false. Bodies are otherwise verbatim from their latest
-- definitions: approve_premium_request from
-- 20261204120000_trial_eligibility_and_expiry.sql and
-- approve_premium_request_for from 20261214160000_everything_for_the_app.sql.
-- (Existing rows already granted founder this way are NOT touched here;
-- review them manually before revoking anyone's access.)
-- ===========================================================================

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

-- App twin (service_role only, actor passed by the Edge function after it
-- verifies the Firebase token). Verbatim from the everything migration
-- except is_founder.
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
        renewal_date = now() + interval '30 days',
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

-- ===========================================================================
-- H1: premium_requests trusted the client for plan_name, amount and status.
-- A signed-in user could insert an already-'approved' request, name a
-- diamond plan while paying silver, or claim a discount no coupon granted.
-- The trigger now derives everything server-side:
--   * plan_name/plan_price from subscription_plans by plan_id (canonical
--     fallback names/prices only when the catalog row is absent entirely,
--     as before; an inactive catalog plan is rejected),
--   * amount = catalog price minus the coupon's real discount, after
--     checking the coupon is active, unexpired, under its use limit,
--     applicable to the plan, and not already used by this user,
--   * non-admin inserts are forced to status 'pending' with review fields
--     nulled -- except the legitimate 100%-coupon flow, where the coupon
--     was already redeemed server-side (redeem_coupon_for_user*) before the
--     history row is inserted: that insert may stay 'approved' only when a
--     coupon_usages row matches coupon + user + plan + order_id = request id
--     at 100%,
--   * trial markers must name an offer that is currently active, and the
--     trial plan_name is written by the server,
--   * payment_screenshot is length-capped (the app already caps receipts at
--     2,800,000 chars; the web compresses to an 800px JPEG first).
-- Trusted writers keep working: admins, the service_role Edge function
-- (app billing/trial inserts), and direct owner SQL. Their amounts are still
-- recomputed from the catalog/coupon, which matches what they already send.
-- ===========================================================================

ALTER TABLE public.premium_requests
  ADD COLUMN IF NOT EXISTS plan_id TEXT,
  ADD COLUMN IF NOT EXISTS plan_price NUMERIC(12, 2),
  ADD COLUMN IF NOT EXISTS amount NUMERIC(12, 2),
  ADD COLUMN IF NOT EXISTS payment_method TEXT,
  ADD COLUMN IF NOT EXISTS coupon_id TEXT REFERENCES public.coupon_codes(id),
  ADD COLUMN IF NOT EXISTS reviewed_by TEXT,
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS public.trial_offers (
  duration_days smallint PRIMARY KEY CHECK (duration_days IN (7, 14, 30)),
  is_active boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by text
);
ALTER TABLE public.trial_offers ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.validate_premium_request_payment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_jwt_role text;
  v_trusted boolean;
  v_trial_duration smallint;
  v_plan_name text;
  v_plan_price numeric(12, 2);
  v_plan_active boolean;
  v_coupon public.coupon_codes%ROWTYPE;
  v_discount integer := 0;
  v_recorded_usage boolean := false;
  v_legit_free boolean := false;
BEGIN
  -- Receipt cap applies to every writer, trial markers included.
  IF NEW.payment_screenshot IS NOT NULL
     AND char_length(NEW.payment_screenshot) > 2800000 THEN
    RAISE EXCEPTION 'Payment screenshot is too large';
  END IF;

  v_jwt_role := coalesce(
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
    nullif(current_setting('request.jwt.claim.role', true), ''),
    ''
  );
  -- Admins, the service_role Edge function, and direct owner SQL (no JWT)
  -- are trusted; anon/authenticated clients are not. Anon inserts still
  -- fail the premium_requests_insert_own RLS policy afterwards.
  v_trusted := public.current_user_is_admin()
    OR v_jwt_role = 'service_role'
    OR (auth.uid() IS NULL AND v_jwt_role = '');

  IF TG_OP = 'UPDATE' AND NOT v_trusted THEN
    -- Review state is never the client's to move.
    NEW.status := OLD.status;
    NEW.reject_reason := OLD.reject_reason;
    NEW.reviewed_by := OLD.reviewed_by;
    NEW.reviewed_at := OLD.reviewed_at;
  END IF;

  -- A status-only update (admin approve/reject) must not re-validate the
  -- plan/coupon: either may legitimately have been deactivated since the
  -- request was made, and approval has its own checks.
  IF TG_OP = 'UPDATE'
     AND NEW.plan_id IS NOT DISTINCT FROM OLD.plan_id
     AND NEW.coupon_id IS NOT DISTINCT FROM OLD.coupon_id
     AND NEW.payment_screenshot IS NOT DISTINCT FROM OLD.payment_screenshot THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' AND NOT v_trusted
     AND (auth.uid() IS NULL OR NEW.user_id IS DISTINCT FROM auth.uid()::text) THEN
    RAISE EXCEPTION 'Subscription request must belong to the signed-in user'
      USING ERRCODE = '42501';
  END IF;

  -- Trial requests: exact marker, currently active offer, server-written
  -- plan name, no price/coupon. Eligibility (live paid plan / trial already
  -- used) stays with guard_trial_request_insert.
  IF coalesce(NEW.payment_screenshot, '') LIKE 'TRIAL\_OFFER\_%' THEN
    IF NEW.payment_screenshot !~ '^TRIAL_OFFER_(7|14|30)_DAYS$' THEN
      RAISE EXCEPTION 'Invalid trial offer';
    END IF;
    v_trial_duration :=
      (regexp_match(NEW.payment_screenshot, '^TRIAL_OFFER_(7|14|30)_DAYS$'))[1]::smallint;
    IF TG_OP = 'INSERT' AND NOT EXISTS (
      SELECT 1 FROM public.trial_offers
      WHERE duration_days = v_trial_duration AND is_active = true
    ) THEN
      RAISE EXCEPTION 'Trial offer is not active';
    END IF;
    NEW.plan_id := NULL;
    NEW.plan_name := format('باقة تجريبية %s يوماً', v_trial_duration);
    NEW.plan_price := NULL;
    NEW.amount := 0;
    NEW.coupon_id := NULL;
    NEW.payment_method := coalesce(nullif(trim(NEW.payment_method), ''), 'request');
    IF TG_OP = 'INSERT' AND NOT v_trusted THEN
      NEW.status := 'pending';
      NEW.reject_reason := NULL;
      NEW.reviewed_by := NULL;
      NEW.reviewed_at := NULL;
    END IF;
    RETURN NEW;
  END IF;

  IF nullif(trim(coalesce(NEW.plan_id, '')), '') IS NULL THEN
    RAISE EXCEPTION 'A paid premium request must include plan_id';
  END IF;
  NEW.plan_id := lower(trim(NEW.plan_id));

  -- Plan name and price come from the admin-controlled catalog, never the
  -- client. The fallback preserves the three canonical plans if the catalog
  -- has not been seeded in an environment yet.
  SELECT sp.name, sp.price, coalesce(sp.is_active, true)
    INTO v_plan_name, v_plan_price, v_plan_active
  FROM public.subscription_plans AS sp
  WHERE sp.id = NEW.plan_id
  LIMIT 1;

  IF FOUND AND NOT v_plan_active THEN
    RAISE EXCEPTION 'Unknown or inactive subscription plan';
  END IF;

  IF v_plan_price IS NULL THEN
    SELECT f.name, f.price INTO v_plan_name, v_plan_price
    FROM (VALUES
      ('silver', 'Silver Scholar', 150::numeric),
      ('gold', 'Educator Gold', 300::numeric),
      ('diamond', 'Diamond Elite VIP', 1500::numeric)
    ) AS f(id, name, price)
    WHERE f.id = NEW.plan_id;
  END IF;

  IF v_plan_price IS NULL THEN
    RAISE EXCEPTION 'Unknown or inactive subscription plan';
  END IF;

  NEW.plan_name := v_plan_name;
  NEW.plan_price := v_plan_price;

  IF nullif(trim(coalesce(NEW.coupon_id, '')), '') IS NOT NULL THEN
    SELECT * INTO v_coupon
    FROM public.coupon_codes
    WHERE id = trim(NEW.coupon_id)
    FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Coupon not found';
    END IF;
    NEW.coupon_id := v_coupon.id;

    IF v_coupon.discount_percent < 0 OR v_coupon.discount_percent > 100 THEN
      RAISE EXCEPTION 'Invalid coupon discount';
    END IF;

    -- The 100% flow redeems first (usage recorded, used_count already
    -- incremented) and inserts the approved history row second, so a
    -- matching usage row both proves legitimacy and waives the
    -- not-yet-used / under-limit checks that redemption already enforced.
    v_recorded_usage := EXISTS (
      SELECT 1 FROM public.coupon_usages cu
      WHERE cu.coupon_id = v_coupon.id
        AND cu.user_id = NEW.user_id
        AND cu.order_id = NEW.id
        AND cu.plan_id = NEW.plan_id
    );
    v_legit_free := v_recorded_usage
      AND v_coupon.discount_percent = 100
      AND EXISTS (
        SELECT 1 FROM public.coupon_usages cu
        WHERE cu.coupon_id = v_coupon.id
          AND cu.user_id = NEW.user_id
          AND cu.order_id = NEW.id
          AND cu.plan_id = NEW.plan_id
          AND cu.discount_percent = 100
      );

    IF coalesce(nullif(trim(v_coupon.applicable_plans), ''), '') <> ''
       AND NOT EXISTS (
         SELECT 1
         FROM unnest(string_to_array(lower(v_coupon.applicable_plans), ','))
              AS allowed(plan)
         WHERE trim(allowed.plan) = NEW.plan_id
       ) THEN
      RAISE EXCEPTION 'Coupon is not valid for this plan';
    END IF;

    IF NOT v_recorded_usage THEN
      IF NOT v_coupon.is_active THEN
        RAISE EXCEPTION 'Coupon is inactive';
      END IF;
      IF v_coupon.expiry_date IS NOT NULL AND v_coupon.expiry_date <= now() THEN
        RAISE EXCEPTION 'Coupon has expired';
      END IF;
      IF v_coupon.used_count >= v_coupon.max_uses THEN
        RAISE EXCEPTION 'Coupon usage limit reached';
      END IF;
      IF EXISTS (
        SELECT 1 FROM public.coupon_usages cu
        WHERE cu.coupon_id = v_coupon.id AND cu.user_id = NEW.user_id
      ) THEN
        RAISE EXCEPTION 'User has already used this coupon';
      END IF;
    END IF;

    v_discount := v_coupon.discount_percent;
  ELSE
    NEW.coupon_id := NULL;
  END IF;

  -- Amount is always server-computed; the client's number is ignored.
  NEW.amount := round(v_plan_price * (100 - v_discount) / 100.0, 2);

  IF coalesce(nullif(trim(NEW.payment_method), ''), '')
       NOT IN ('instapay', 'vodafone', 'vodafone_cash', 'bank_transfer', 'request') THEN
    RAISE EXCEPTION 'Invalid payment method';
  END IF;

  IF TG_OP = 'INSERT' AND NOT v_trusted THEN
    IF v_legit_free THEN
      NEW.status := 'approved';
    ELSE
      NEW.status := 'pending';
    END IF;
    NEW.reject_reason := NULL;
    NEW.reviewed_by := NULL;
    NEW.reviewed_at := NULL;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.validate_premium_request_payment() FROM PUBLIC;

DROP TRIGGER IF EXISTS validate_premium_request_payment_before_write
  ON public.premium_requests;
CREATE TRIGGER validate_premium_request_payment_before_write
BEFORE INSERT OR UPDATE OF plan_id, coupon_id, payment_screenshot, status
ON public.premium_requests
FOR EACH ROW
EXECUTE FUNCTION public.validate_premium_request_payment();

ALTER TABLE public.premium_requests ENABLE ROW LEVEL SECURITY;

-- ===========================================================================
-- H2: completions could be inserted directly by the taker (forged scores)
-- and award_quiz_completion_rewards was callable by any signed-in user.
-- Completions are written only by the server scoring RPCs / service_role;
-- rating+feedback edits go through update_completion_review. Reads stay.
-- ===========================================================================

DROP POLICY IF EXISTS completions_insert_self ON public.completions;
DROP POLICY IF EXISTS completions_insert_own ON public.completions;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.completions FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.completions FROM PUBLIC;

DO $$
DECLARE
  rec RECORD;
BEGIN
  FOR rec IN
    SELECT p.proname AS fn_name,
           pg_get_function_identity_arguments(p.oid) AS args
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'award_quiz_completion_rewards'
  LOOP
    EXECUTE format(
      'REVOKE ALL ON FUNCTION public.%I(%s) FROM PUBLIC, anon, authenticated',
      rec.fn_name, rec.args);
  END LOOP;
END;
$$;

-- ===========================================================================
-- M3: backup/archive tables and the retired global daily_quiz_slots sat
-- outside RLS with baseline grants. Lock every one that exists; the
-- SECURITY DEFINER functions and service_role that legitimately use
-- daily_quiz_slots are unaffected.
-- ===========================================================================

DO $$
DECLARE
  rec RECORD;
BEGIN
  FOR rec IN
    SELECT c.relname AS table_name
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p')
      AND (
        c.relname IN ('notifications_backup_20261210', 'daily_quiz_slots')
        OR c.relname LIKE 'legacy\_%\_archive\_%'
        OR c.relname LIKE '%\_backup\_%'
      )
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',
                   rec.table_name);
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM PUBLIC, anon, authenticated',
                   rec.table_name);
  END LOOP;
END;
$$;

-- ===========================================================================
-- M4: retired RPCs kept PUBLIC execute (the baseline revoked only
-- authenticated, which PUBLIC silently re-granted). Revoke PUBLIC/anon/
-- authenticated on every retired function that exists, by exact name so
-- live successors (claim_lucky_spin, claim_daily_reward_box, *_for twins,
-- reset_legacy_daily_quiz_slot, ...) are untouched. add_referral is still
-- called by the web client, so it keeps authenticated execute -- only the
-- anonymous PUBLIC grant goes.
-- ===========================================================================

DO $$
DECLARE
  rec RECORD;
BEGIN
  FOR rec IN
    SELECT p.proname AS fn_name,
           pg_get_function_identity_arguments(p.oid) AS args
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'claim_brain_challenge',
        'claim_referral_reward',
        'claim_weekly_achievement',
        'spin_lucky_wheel',
        'get_daily_quiz_slot',
        'claim_daily_quiz_refresh',
        'finalize_daily_quiz_refresh',
        'release_daily_quiz_refresh'
      )
  LOOP
    EXECUTE format(
      'REVOKE ALL ON FUNCTION public.%I(%s) FROM PUBLIC, anon, authenticated',
      rec.fn_name, rec.args);
  END LOOP;

  FOR rec IN
    SELECT p.proname AS fn_name,
           pg_get_function_identity_arguments(p.oid) AS args
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'add_referral'
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%I(%s) FROM PUBLIC, anon',
                   rec.fn_name, rec.args);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO authenticated',
                   rec.fn_name, rec.args);
  END LOOP;
END;
$$;

NOTIFY pgrst, 'reload schema';
