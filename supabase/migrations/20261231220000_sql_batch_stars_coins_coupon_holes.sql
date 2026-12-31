-- 31 Dec 2026 SQL batch (Youssef approved): stars uncapped, coins charged,
-- coupon-order approval from the app, permissions holes closed.
-- Idempotent: safe to re-run.

create or replace function public.award_game_stars(
  p_game text,
  p_level integer,
  p_stars integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_game text := nullif(btrim(coalesce(p_game, '')), '');
  v_level integer := coalesce(p_level, 1);
  v_key text;
  v_stars integer;
  v_rows integer := 0;
  v_total integer := 0;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;
  if v_game is null or length(v_game) > 40 then
    raise exception 'Invalid game';
  end if;
  if v_level < 1 or v_level > 9999 then
    raise exception 'Invalid level';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0));
  end if;

  -- No daily cap for any game (Youssef, 31 Dec 2026): every completed
  -- level pays, replay included. Per-award key, as the level games had.
  v_key := 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text
    || ':' || gen_random_uuid()::text;
  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'game_stars', v_key, null, jsonb_build_object('stars', v_stars, 'level', v_level, 'game', v_game))
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  insert into public.user_reward_balances (user_id, points, coins, stars, level)
  values (v_user, 0, 0, case when v_rows > 0 then v_stars else 0 end, 1)
  on conflict (user_id) do update set
    stars = public.user_reward_balances.stars + case when v_rows > 0 then v_stars else 0 end,
    updated_at = now();

  select stars into v_total from public.user_reward_balances where user_id = v_user;
  return jsonb_build_object('stars_awarded', case when v_rows > 0 then v_stars else 0 end, 'total_stars', coalesce(v_total, 0));
end;
$$;

create or replace function public.mobile_award_game_stars(
  p_user text,
  p_game text,
  p_level integer,
  p_stars integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_game text := nullif(btrim(coalesce(p_game, '')), '');
  v_level integer := coalesce(p_level, 1);
  v_key text;
  v_stars integer;
  v_rows integer := 0;
  v_total integer := 0;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if v_game is null or length(v_game) > 40 then
    raise exception 'invalid_game';
  end if;
  if v_level < 1 or v_level > 9999 then
    raise exception 'invalid_level';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0));
  end if;

  -- No daily cap for any game (Youssef, 31 Dec 2026): every completed
  -- level pays, replay included. Per-award key, as the level games had.
  v_key := 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text
    || ':' || gen_random_uuid()::text;
  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'game_stars', v_key, null, jsonb_build_object('stars', v_stars, 'level', v_level, 'game', v_game))
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  insert into public.user_reward_balances (user_id, points, coins, stars, level)
  values (v_user, 0, 0, case when v_rows > 0 then v_stars else 0 end, 1)
  on conflict (user_id) do update set
    stars = public.user_reward_balances.stars + case when v_rows > 0 then v_stars else 0 end,
    updated_at = now();

  select stars into v_total from public.user_reward_balances where user_id = v_user;
  return jsonb_build_object('stars_awarded', case when v_rows > 0 then v_stars else 0 end, 'total_stars', coalesce(v_total, 0));
end;
$$;

CREATE OR REPLACE FUNCTION public.purchase_reward_item(p_item_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_item public.reward_store_items%ROWTYPE;
  v_user public.users%ROWTYPE;
  v_balance INTEGER;
  v_new_balance INTEGER;
  v_coins_balance INTEGER;
  v_new_coins INTEGER;
  v_points_price INTEGER;
  v_coins_price INTEGER;
  v_subscriber_free BOOLEAN := false;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; END IF;
  IF p_item_id IS NULL OR length(trim(p_item_id)) = 0 OR length(p_item_id) > 100 THEN RAISE EXCEPTION 'Invalid store item' USING ERRCODE = '22023'; END IF;

  SELECT * INTO v_item
  FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Store item not found' USING ERRCODE = 'P0002'; END IF;
  IF v_item.item_type NOT IN ('frame', 'cosmetic') THEN RAISE EXCEPTION 'This item requires a payment order'; END IF;

  SELECT * INTO v_user FROM public.users WHERE uid = v_user_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'User profile not found'; END IF;
  IF public.reward_plan_rank(v_user.plan_name) < public.reward_plan_rank(v_item.min_plan)
     AND NOT (v_user.is_lifetime OR v_user.is_founder) THEN
    RAISE EXCEPTION 'This item requires a higher membership plan';
  END IF;
  IF EXISTS (SELECT 1 FROM public.reward_inventory WHERE user_id = v_user_id AND item_id = v_item.id AND is_active = true) THEN
    RETURN jsonb_build_object('success', false, 'already_owned', true, 'item_id', v_item.id);
  END IF;

  v_subscriber_free := COALESCE(v_item.subscriber_free, false)
    AND (v_user.is_lifetime OR v_user.is_founder OR (v_user.is_premium AND (v_user.renewal_date IS NULL OR v_user.renewal_date >= now())));
  -- Coins price wins over points, exactly as both clients display it
  -- (31 Dec 2026: price_coins was never charged, coins items were free).
  v_coins_price := CASE WHEN v_subscriber_free THEN 0
                        ELSE ceil(coalesce(v_item.price_coins, 0))::integer END;
  v_points_price := CASE WHEN v_subscriber_free OR v_coins_price > 0 THEN 0
                         ELSE coalesce(v_item.price_points, 0) END;
  IF coalesce(v_item.price_egp, 0) > 0 AND v_coins_price = 0
     AND v_points_price = 0 AND NOT v_subscriber_free THEN
    RAISE EXCEPTION 'This item requires a payment order';
  END IF;

  -- Ensure + lock the balance row so deduction is atomic under concurrency.
  INSERT INTO public.user_reward_balances (user_id) VALUES (v_user_id)
  ON CONFLICT (user_id) DO NOTHING;
  SELECT points, coins INTO v_balance, v_coins_balance
  FROM public.user_reward_balances WHERE user_id = v_user_id FOR UPDATE;
  v_balance := COALESCE(v_balance, 0);
  v_coins_balance := COALESCE(v_coins_balance, 0);
  IF v_points_price > v_balance THEN RAISE EXCEPTION 'Not enough points'; END IF;
  IF v_coins_price > v_coins_balance THEN RAISE EXCEPTION 'Not enough coins'; END IF;

  UPDATE public.user_reward_balances
  SET points = points - v_points_price,
      coins = coins - v_coins_price,
      level = public.reward_level_for_points(points - v_points_price),
      updated_at = now()
  WHERE user_id = v_user_id
  RETURNING points, coins INTO v_new_balance, v_new_coins;

  IF v_points_price > 0 OR v_coins_price > 0 THEN
    INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
    VALUES (v_user_id, -v_points_price, 'store_purchase',
            'store_purchase:' || gen_random_uuid()::text, v_item.id,
            jsonb_build_object('item_id', v_item.id, 'item_name', v_item.name,
                               'points_spent', v_points_price, 'coins_spent', v_coins_price));
  END IF;
  INSERT INTO public.reward_inventory (user_id, item_id, quantity, source)
  VALUES (v_user_id, v_item.id, 1, CASE WHEN v_subscriber_free THEN 'subscriber_benefit' WHEN v_coins_price > 0 THEN 'coins_purchase' ELSE 'points_purchase' END);
  RETURN jsonb_build_object('success', true, 'item_id', v_item.id, 'points_spent', v_points_price, 'coins_spent', v_coins_price, 'subscriber_free', v_subscriber_free, 'total_points', v_new_balance, 'total_coins', v_new_coins);
END;
$$;

CREATE OR REPLACE FUNCTION public.record_coupon_usage_admin_for(
  p_actor_uid text, p_coupon_id text, p_user_id text,
  p_plan_id text DEFAULT NULL, p_order_id text DEFAULT NULL
) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_usage_id text; v_coupon public.coupon_codes%ROWTYPE;
BEGIN
  -- App path twin of record_coupon_usage_admin: the app has no Supabase JWT
  -- (Firebase identity verified by the edge function, service-role client),
  -- so auth.uid() is null there and the original always raised, rolling back
  -- every coupon-order approval from the app (31 Dec 2026).
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_coupon_id IS NULL OR p_user_id IS NULL THEN
    RAISE EXCEPTION 'Invalid coupon request';
  END IF;
  SELECT * INTO v_coupon FROM public.coupon_codes
  WHERE id = trim(p_coupon_id) FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Coupon not found'; END IF;
  IF NOT v_coupon.is_active THEN RAISE EXCEPTION 'Coupon is inactive'; END IF;
  IF v_coupon.expiry_date IS NOT NULL AND v_coupon.expiry_date < now() THEN
    RAISE EXCEPTION 'Coupon has expired';
  END IF;
  IF v_coupon.used_count >= v_coupon.max_uses THEN
    RAISE EXCEPTION 'Coupon usage limit reached';
  END IF;
  IF EXISTS (SELECT 1 FROM public.coupon_usages
             WHERE coupon_id = v_coupon.id AND user_id = p_user_id) THEN
    RAISE EXCEPTION 'User has already used this coupon';
  END IF;
  v_usage_id := 'cu_' || extract(epoch from clock_timestamp())::bigint
    || '_' || substr(md5(random()::text), 1, 8);
  INSERT INTO public.coupon_usages (id, coupon_id, user_id, discount_percent, plan_id, order_id)
  VALUES (v_usage_id, v_coupon.id, p_user_id, v_coupon.discount_percent, p_plan_id, p_order_id);
  UPDATE public.coupon_codes SET used_count = used_count + 1 WHERE id = v_coupon.id;
  RETURN v_usage_id;
END; $$;
REVOKE ALL ON FUNCTION public.record_coupon_usage_admin_for(TEXT,TEXT,TEXT,TEXT,TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_coupon_usage_admin_for(TEXT,TEXT,TEXT,TEXT,TEXT)
  TO service_role;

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
    PERFORM public.record_coupon_usage_admin_for(
      p_actor_uid,
      v_coupon_id,
      v_user_id,
      coalesce(v_plan_id, v_plan_name),
      p_request_id
    );
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.award_game_stars(text, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mobile_award_game_stars(text, text, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_premium_request_for(TEXT, TEXT) TO service_role;

-- ---------------------------------------------------------------------------
-- 4) Classroom: a member may join as a student only. The insert-own policy
--    had no role constraint, so anyone who knew a class_id could insert
--    themselves as co-moderator (31 Dec 2026 permissions rotation).
--    Creator inserts (classroom_students_admin_write) are untouched.
-- ---------------------------------------------------------------------------
-- Self-join only via join_classroom_by_code (definer) / edge service_role;
-- direct inserts are teacher/admin only, role constrained either way.
DROP POLICY IF EXISTS classroom_students_insert_scoped ON public.classroom_students;
DROP POLICY IF EXISTS classroom_students_insert_own ON public.classroom_students;
DROP POLICY IF EXISTS classroom_students_admin_write ON public.classroom_students;
DROP POLICY IF EXISTS classroom_students_insert_teacher_or_admin ON public.classroom_students;
CREATE POLICY classroom_students_insert_teacher_or_admin
  ON public.classroom_students FOR INSERT TO authenticated
  WITH CHECK (
    (EXISTS (SELECT 1 FROM public.classrooms c
             WHERE c.id = class_id AND c.created_by = auth.uid()::text)
     OR public.current_user_is_admin())
    AND (role IS NULL OR role IN ('student','co-moderator'))
  );

-- ---------------------------------------------------------------------------
-- 5) Verification badge: freeze the admin-grant flag and the worn badge
--    against direct member updates. set_active_verification_badge (which
--    checks entitlement) opts in via app.allow_badge_update; admins and the
--    service role are untouched, and trg_track_verification_badge_source
--    still records admin grants after this trigger runs.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_privileged_user_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_is_admin BOOLEAN;
  v_is_service_role BOOLEAN;
  v_badge_update_allowed BOOLEAN;
  v_subscription_update_allowed BOOLEAN;
  v_progression_update_allowed BOOLEAN;
  v_auth_uid TEXT;
  v_auth_email TEXT;
BEGIN
  v_is_service_role := (auth.jwt() ->> 'role') = 'service_role';
  v_auth_uid := auth.uid()::TEXT;
  IF v_is_service_role OR v_auth_uid IS NULL THEN RETURN NEW; END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.uid IS DISTINCT FROM v_auth_uid THEN RAISE EXCEPTION 'Users may only create their own profile'; END IF;
    SELECT email INTO v_auth_email FROM auth.users WHERE id::TEXT = v_auth_uid;
    NEW.email := v_auth_email;
    NEW.is_premium := FALSE; NEW.plan_id := NULL; NEW.plan_name := 'Free';
    NEW.is_lifetime := FALSE; NEW.is_founder := FALSE; NEW.is_suspended := FALSE;
    NEW.is_admin := FALSE; NEW.category_id := NULL; NEW.renewal_date := NULL;
    NEW.premium_until := NULL; NEW.xp := 0; NEW.level := 1;
    NEW.badge_tier := 'none'; NEW.name_color := 'default';
    NEW.badge_symbol := ''; NEW.badge_color := ''; NEW.active_frame_id := NULL;
    NEW.active_verification_badge_id := NULL;
    NEW.active_quiz_frame_id := NULL;
    NEW.verification_badge_granted_by_admin := FALSE;
    RETURN NEW;
  END IF;

  SELECT is_admin INTO v_is_admin FROM public.users WHERE uid = v_auth_uid;
  NEW.email := OLD.email;
  NEW.is_admin := OLD.is_admin;
  NEW.is_suspended := OLD.is_suspended;
  NEW.category_id := OLD.category_id;
  NEW.created_at := OLD.created_at;

  v_subscription_update_allowed := COALESCE(current_setting('app.allow_subscription_update',TRUE),'') = 'on';
  v_progression_update_allowed := COALESCE(current_setting('app.allow_progression_update',TRUE),'') = 'on';

  IF NOT COALESCE(v_is_admin,FALSE) THEN
    IF NOT v_progression_update_allowed THEN
      NEW.xp := OLD.xp;
      NEW.level := OLD.level;
    END IF;
    IF NOT v_subscription_update_allowed THEN
      NEW.is_premium := OLD.is_premium;
      NEW.plan_id := OLD.plan_id;
      NEW.plan_name := OLD.plan_name;
      NEW.is_lifetime := OLD.is_lifetime;
      NEW.is_founder := OLD.is_founder;
      NEW.renewal_date := OLD.renewal_date;
      NEW.premium_until := OLD.premium_until;
    END IF;
    -- The admin-grant flag is the admin's to set, never the member's.
    NEW.verification_badge_granted_by_admin := OLD.verification_badge_granted_by_admin;
  END IF;

  v_badge_update_allowed := COALESCE(current_setting('app.allow_badge_update',TRUE),'') = 'on';
  IF NOT v_badge_update_allowed THEN
    NEW.badge_tier := OLD.badge_tier;
    NEW.name_color := OLD.name_color;
    NEW.badge_color := OLD.badge_color;
    NEW.badge_symbol := OLD.badge_symbol;
    IF NOT COALESCE(v_is_admin,FALSE) THEN
      NEW.active_verification_badge_id := OLD.active_verification_badge_id;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- The entitled badge save opts in to the freeze above.
CREATE OR REPLACE FUNCTION public.set_active_verification_badge(p_badge_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;

  IF p_badge_id IS NOT NULL THEN
    IF NOT coalesce((public.membership_entitlements(auth.uid()::text) ->> 'verification_badge')::boolean, false) THEN
      RAISE EXCEPTION 'A paid plan is required to wear a verification badge' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.verification_badges WHERE id = p_badge_id AND is_active = true
    ) THEN
      RAISE EXCEPTION 'Verification badge is not available';
    END IF;
  END IF;

  PERFORM set_config('app.allow_badge_update', 'on', true);
  UPDATE public.users SET active_verification_badge_id = p_badge_id, updated_at = now()
  WHERE uid = auth.uid()::text;
  PERFORM set_config('app.allow_badge_update', 'off', true);
  RETURN FOUND;
END;
$$;
REVOKE ALL ON FUNCTION public.set_active_verification_badge(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_active_verification_badge(UUID) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 6) Bot pseudo-account: no hardcoded super-admin bypass. The Cosmo admin
--    row stays as DM sender identity; the fixed uid alone grants nothing.
--    Cosmo gateway auth is token-based and does not use this uid.
-- ---------------------------------------------------------------------------
-- Verified live 31 Dec: bot row exists, no auth.users row for it, one real
-- admin besides it, co-moderators 0, badge grants 0. The row stays as DM
-- sender identity only, explicitly not an admin.
UPDATE public.users SET is_admin = false
WHERE uid = '00000000-0000-4000-8000-000000000001' AND is_admin IS DISTINCT FROM false;

CREATE OR REPLACE FUNCTION public.admin_actor_is_admin(p_actor_uid TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT p_actor_uid IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.users WHERE uid = p_actor_uid AND is_admin = true
  );
$$;
REVOKE ALL ON FUNCTION public.admin_actor_is_admin(TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_actor_is_admin(TEXT) TO service_role;

CREATE OR REPLACE FUNCTION public.admin_quiz_actor_is_admin(p_actor text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT p_actor IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.users u WHERE u.uid = p_actor AND u.is_admin = true
  );
$$;

CREATE OR REPLACE FUNCTION public.community_actor_is_admin(p_actor_uid TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.users WHERE uid = p_actor_uid AND is_admin = true
  );
$$;

CREATE OR REPLACE FUNCTION public.community_is_super_admin()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT public.current_user_is_admin();
$$;

NOTIFY pgrst, 'reload schema';
