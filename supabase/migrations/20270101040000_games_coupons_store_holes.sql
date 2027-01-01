-- 1 Jan 2027 games/coins/stars/coupons/store rotation (Youssef approved:
-- half-hour fixes + full manager/developer). Server holes closed:
--  1. get_coupon_by_code was an anon brute-force oracle for private codes
--     (edge rate cap bypassed via direct PostgREST). Now signed-in only,
--     throttled per member inside the function.
--  2. Offers disclosed expired/used-up coupon codes, and the offers table
--     exposed coupon_id to anon (redeem needs only the id).
--  3. purchase_reward_item plan gate read stale plan_name: a lapsed
--     premium passed min_plan forever. Gate now reads membership_rank
--     (live entitlement). Expired rentals can be re-bought.
--  4. Premium approval always granted 30 days, derived the tier from the
--     plan label, and destroyed lifetime/founder. Now: duration and tier
--     from the request's plan_id in the catalog, lifetime/founder kept.
--  5. Reward-order approval credited the item's current reward_points
--     (not the order snapshot) and credited even when the ledger insert
--     conflicted. Now snapshot amount, credit only on ledger insert.
--  6. Pending-request caps the edge enforces (3) were bypassable through
--     direct PostgREST inserts / the web RPC. Now enforced server-side.
--  7. coupon_usages one-use-per-member gets a unique index (guarded).
-- Idempotent: safe to re-run.

-- ---------------------------------------------------------------------------
-- 1) Coupon lookup throttle + signed-in only.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.coupon_lookup_attempts (
  user_id TEXT NOT NULL,
  attempted_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS coupon_lookup_attempts_user_time_idx
  ON public.coupon_lookup_attempts (user_id, attempted_at DESC);
ALTER TABLE public.coupon_lookup_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.coupon_lookup_attempts FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_coupon_by_code(p_code TEXT)
RETURNS SETOF public.coupon_codes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.coupon_codes%ROWTYPE;
  v_user TEXT := auth.uid()::text;
  v_attempts INTEGER;
BEGIN
  -- Billing/profile coupon entry is a signed-in surface; guests get
  -- nothing, so private codes cannot be enumerated anonymously.
  IF v_user IS NULL OR v_user = '' THEN
    RETURN;
  END IF;
  IF p_code IS NULL OR trim(p_code) = '' OR length(p_code) > 64 THEN
    RETURN;
  END IF;
  -- Throttle inside the function: direct PostgREST calls bypass the
  -- edge function's cap, so the limit has to live here. 20/minute is
  -- far above human typing, far below dictionary speed.
  SELECT count(*) INTO v_attempts
  FROM public.coupon_lookup_attempts
  WHERE user_id = v_user AND attempted_at > now() - interval '1 minute';
  IF v_attempts >= 20 THEN
    RAISE EXCEPTION 'coupon_lookup_rate_limited' USING ERRCODE = 'P0001';
  END IF;
  INSERT INTO public.coupon_lookup_attempts (user_id) VALUES (v_user);
  -- Opportunistic cleanup keeps the table tiny.
  DELETE FROM public.coupon_lookup_attempts
  WHERE user_id = v_user AND attempted_at < now() - interval '1 hour';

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
REVOKE ALL ON FUNCTION public.get_coupon_by_code(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_coupon_by_code(TEXT) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2) Offers: a coupon that expired or used up is not advertised, and its
--    code/id is not handed out. Direct table reads lose coupon_id.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_published_offers()
RETURNS TABLE (
  id UUID, slug TEXT, title_ar TEXT, title_en TEXT, body_ar TEXT, body_en TEXT,
  image_url TEXT, size TEXT, sort_order INTEGER, has_coupon BOOLEAN, discount_percent INTEGER
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT o.id, o.slug, o.title_ar, o.title_en, o.body_ar, o.body_en, o.image_url, o.size,
         o.sort_order,
         (c.id IS NOT NULL AND COALESCE(c.is_active, true)
          AND (c.expiry_date IS NULL OR c.expiry_date > now())
          AND c.used_count < c.max_uses),
         CASE WHEN c.id IS NOT NULL AND COALESCE(c.is_active, true)
               AND (c.expiry_date IS NULL OR c.expiry_date > now())
               AND c.used_count < c.max_uses
              THEN c.discount_percent END
  FROM public.offers o
  LEFT JOIN public.coupon_codes c ON c.id = o.coupon_id
  WHERE o.status = 'published'
  ORDER BY o.sort_order ASC, o.created_at DESC;
$$;

CREATE OR REPLACE FUNCTION public.get_offer_by_slug(p_slug TEXT)
RETURNS TABLE (
  id UUID, slug TEXT, title_ar TEXT, title_en TEXT, body_ar TEXT, body_en TEXT,
  image_url TEXT, size TEXT, coupon_code TEXT, discount_percent INTEGER
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT o.id, o.slug, o.title_ar, o.title_en, o.body_ar, o.body_en, o.image_url, o.size,
         CASE WHEN c.id IS NOT NULL AND COALESCE(c.is_active, true)
               AND (c.expiry_date IS NULL OR c.expiry_date > now())
               AND c.used_count < c.max_uses
              THEN c.code END,
         CASE WHEN c.id IS NOT NULL AND COALESCE(c.is_active, true)
               AND (c.expiry_date IS NULL OR c.expiry_date > now())
               AND c.used_count < c.max_uses
              THEN c.discount_percent END
  FROM public.offers o
  LEFT JOIN public.coupon_codes c ON c.id = o.coupon_id
  WHERE o.status = 'published' AND o.slug = lower(trim(p_slug))
  LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.get_published_offers() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_offer_by_slug(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_published_offers() TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_offer_by_slug(TEXT) TO anon, authenticated;

-- coupon_id alone redeems (redeem_coupon_for_user_v2 takes the id), so
-- the raw table must not expose it. Admin reads go through
-- admin_list_offers (definer), which is unaffected.
REVOKE ALL ON TABLE public.offers FROM PUBLIC, anon, authenticated;
GRANT SELECT (id, slug, title_ar, title_en, body_ar, body_en, image_url,
              size, status, sort_order, notified_at, created_by,
              created_at, updated_at)
  ON public.offers TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3) Store purchase: live-entitlement plan gate + expired rental re-buy.
--    Body otherwise as 20261231220000 (coins charged, locks kept).
-- ---------------------------------------------------------------------------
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
  -- Live entitlement, not the stale label: a lapsed premium row keeps
  -- plan_name='Gold' forever and used to pass min_plan forever
  -- (1 Jan 2027). membership_rank is the same answer the frame-wear
  -- gate already uses; lifetime/founder rank through it too.
  IF public.membership_rank(v_user_id) < public.reward_plan_rank(v_item.min_plan) THEN
    RAISE EXCEPTION 'This item requires a higher membership plan';
  END IF;
  -- Owned means owned now: an expired rental (or deactivated row) can
  -- be bought again instead of answering already_owned forever.
  IF EXISTS (SELECT 1 FROM public.reward_inventory
             WHERE user_id = v_user_id AND item_id = v_item.id AND is_active = true
               AND (expires_at IS NULL OR expires_at > now())) THEN
    RETURN jsonb_build_object('success', false, 'already_owned', true, 'item_id', v_item.id);
  END IF;

  v_subscriber_free := COALESCE(v_item.subscriber_free, false)
    AND (v_user.is_lifetime OR v_user.is_founder OR (v_user.is_premium AND (v_user.renewal_date IS NULL OR v_user.renewal_date >= now())));
  v_coins_price := CASE WHEN v_subscriber_free THEN 0
                        ELSE ceil(coalesce(v_item.price_coins, 0))::integer END;
  v_points_price := CASE WHEN v_subscriber_free OR v_coins_price > 0 THEN 0
                         ELSE coalesce(v_item.price_points, 0) END;
  IF coalesce(v_item.price_egp, 0) > 0 AND v_coins_price = 0
     AND v_points_price = 0 AND NOT v_subscriber_free THEN
    RAISE EXCEPTION 'This item requires a payment order';
  END IF;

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
  VALUES (v_user_id, v_item.id, 1, CASE WHEN v_subscriber_free THEN 'subscriber_benefit' WHEN v_coins_price > 0 THEN 'coins_purchase' ELSE 'points_purchase' END)
  ON CONFLICT (user_id, item_id) DO UPDATE SET
    is_active = true, expires_at = NULL, quantity = 1,
    source = EXCLUDED.source, purchased_at = now();
  RETURN jsonb_build_object('success', true, 'item_id', v_item.id, 'points_spent', v_points_price, 'coins_spent', v_coins_price, 'subscriber_free', v_subscriber_free, 'total_points', v_new_balance, 'total_coins', v_new_coins);
END;
$$;
REVOKE ALL ON FUNCTION public.purchase_reward_item(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.purchase_reward_item(TEXT) TO authenticated;

-- store_items_for owned flag: same live-ownership meaning.
CREATE OR REPLACE FUNCTION public.store_items_for(p_actor_uid text)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce(jsonb_agg(row_to_json(t) ORDER BY t.sort_order, t.id), '[]'::jsonb)
  FROM (
    SELECT i.id, i.item_type, i.name, i.name_ar, i.description, i.description_ar,
           i.price_points, i.price_coins, i.price_egp, i.min_plan,
           i.is_featured, i.image_url, i.css_class, i.sort_order,
           EXISTS (
             SELECT 1 FROM public.reward_inventory v
             WHERE v.user_id = p_actor_uid AND v.item_id = i.id
               AND v.is_active = true
               AND (v.expires_at IS NULL OR v.expires_at > now())
           ) AS owned
    FROM public.reward_store_items i
    WHERE i.is_active
  ) t;
$$;
REVOKE ALL ON FUNCTION public.store_items_for(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.store_items_for(text) TO service_role;

-- ---------------------------------------------------------------------------
-- 4) Premium approval: catalog duration/tier, lifetime/founder preserved.
--    Both twins (web + app). Trial branch unchanged.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.approve_premium_request(
  p_request_id text,
  p_user_id text
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_request_user_id text;
  v_request_plan_name text;
  v_request_plan_id text;
  v_payment_screenshot text;
  v_request_status text;
  v_request_coupon_id text;
  v_trial_duration smallint;
  v_user_plan_id text;
  v_plan_id text;
  v_duration_months integer := 1;
  v_plan_is_lifetime boolean := false;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users
    WHERE uid = auth.uid()::text AND is_admin = true
  ) THEN
    RAISE EXCEPTION 'Administrator permission is required to approve subscriptions.'
      USING ERRCODE = '42501';
  END IF;

  SELECT user_id, plan_name, plan_id, payment_screenshot, status, coupon_id
    INTO v_request_user_id, v_request_plan_name, v_request_plan_id,
         v_payment_screenshot, v_request_status, v_request_coupon_id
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
    v_trial_duration :=
      (regexp_match(v_payment_screenshot, '^TRIAL_OFFER_(7|14|30)_DAYS$'))[1]::smallint;
  END IF;

  SELECT plan_id INTO v_user_plan_id
  FROM public.users WHERE uid = p_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'User profile was not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_trial_duration IS NOT NULL AND public.user_has_live_paid_plan(p_user_id) THEN
    RAISE EXCEPTION 'A trial cannot replace an active paid subscription.'
      USING ERRCODE = 'P0001';
  END IF;
  IF v_trial_duration IS NOT NULL AND public.user_has_used_trial(p_user_id) THEN
    RAISE EXCEPTION 'This account already used a free trial.' USING ERRCODE = 'P0001';
  END IF;

  PERFORM set_config('app.allow_subscription_update', 'on', true);

  UPDATE public.premium_requests
  SET status = 'approved', reject_reason = NULL, updated_at = now()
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
    -- Tier + duration from the catalog row the request actually names
    -- (plan_id snapshot), not substring-matching the label and always
    -- 30 days: an annual/custom plan used to grant one month, and a
    -- lifetime/founder member lost lifetime on approval (1 Jan 2027).
    SELECT id, greatest(1, coalesce(duration_months, 1)), coalesce(is_lifetime, false)
      INTO v_plan_id, v_duration_months, v_plan_is_lifetime
    FROM public.subscription_plans
    WHERE id = nullif(trim(coalesce(v_request_plan_id, '')), '');
    IF v_plan_id IS NULL THEN
      v_plan_id := CASE
        WHEN v_request_plan_name ILIKE '%diamond%' OR v_request_plan_name ILIKE '%ماسي%' THEN 'diamond'
        WHEN v_request_plan_name ILIKE '%gold%' OR v_request_plan_name ILIKE '%ذهبي%' THEN 'gold'
        WHEN v_request_plan_name ILIKE '%silver%' OR v_request_plan_name ILIKE '%فضي%' THEN 'silver'
        ELSE coalesce(v_user_plan_id, 'gold')
      END;
      SELECT greatest(1, coalesce(duration_months, 1)), coalesce(is_lifetime, false)
        INTO v_duration_months, v_plan_is_lifetime
      FROM public.subscription_plans WHERE id = v_plan_id;
      v_duration_months := coalesce(v_duration_months, 1);
      v_plan_is_lifetime := coalesce(v_plan_is_lifetime, false);
    END IF;

    UPDATE public.users
    SET is_premium = true,
        plan_name = v_request_plan_name,
        plan_id = v_plan_id,
        -- A paid month is not founder membership (C2), but an existing
        -- lifetime/founder grant is never destroyed by an approval.
        is_lifetime = is_lifetime OR v_plan_is_lifetime,
        is_founder = is_founder,
        renewal_date = CASE WHEN is_lifetime OR v_plan_is_lifetime THEN renewal_date
                            ELSE greatest(coalesce(renewal_date, now()), now())
                                 + make_interval(months => v_duration_months) END,
        updated_at = now()
    WHERE uid = p_user_id;
  END IF;

  IF v_request_coupon_id IS NOT NULL THEN
    PERFORM public.record_coupon_usage_admin(
      v_request_coupon_id, p_user_id,
      coalesce(v_plan_id, v_request_plan_name), p_request_id
    );
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.approve_premium_request(TEXT,TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.approve_premium_request(TEXT,TEXT) TO authenticated;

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
  v_request_plan_id TEXT;
  v_payment_screenshot TEXT;
  v_status TEXT;
  v_coupon_id TEXT;
  v_trial_duration SMALLINT;
  v_user_plan_id TEXT;
  v_plan_id TEXT;
  v_duration_months INTEGER := 1;
  v_plan_is_lifetime BOOLEAN := false;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL OR char_length(trim(p_request_id)) = 0
     OR char_length(p_request_id) > 256 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT user_id, plan_name, plan_id, payment_screenshot, status, coupon_id
    INTO v_user_id, v_plan_name, v_request_plan_id, v_payment_screenshot, v_status, v_coupon_id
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
  FROM public.users WHERE uid = v_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;

  IF v_trial_duration IS NOT NULL AND public.user_has_live_paid_plan(v_user_id) THEN
    RAISE EXCEPTION 'trial_cannot_replace_paid' USING ERRCODE = 'P0001';
  END IF;
  IF v_trial_duration IS NOT NULL AND public.user_has_used_trial(v_user_id) THEN
    RAISE EXCEPTION 'trial_already_used' USING ERRCODE = 'P0001';
  END IF;

  PERFORM set_config('app.allow_subscription_update', 'on', true);

  UPDATE public.premium_requests
  SET status = 'approved', reject_reason = NULL,
      reviewed_by = p_actor_uid, reviewed_at = now(), updated_at = now()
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
    SELECT id, greatest(1, coalesce(duration_months, 1)), coalesce(is_lifetime, false)
      INTO v_plan_id, v_duration_months, v_plan_is_lifetime
    FROM public.subscription_plans
    WHERE id = nullif(trim(coalesce(v_request_plan_id, '')), '');
    IF v_plan_id IS NULL THEN
      v_plan_id := CASE
        WHEN v_plan_name ILIKE '%diamond%' OR v_plan_name ILIKE '%ماسي%' THEN 'diamond'
        WHEN v_plan_name ILIKE '%gold%' OR v_plan_name ILIKE '%ذهبي%' THEN 'gold'
        WHEN v_plan_name ILIKE '%silver%' OR v_plan_name ILIKE '%فضي%' THEN 'silver'
        ELSE coalesce(v_user_plan_id, 'gold')
      END;
      SELECT greatest(1, coalesce(duration_months, 1)), coalesce(is_lifetime, false)
        INTO v_duration_months, v_plan_is_lifetime
      FROM public.subscription_plans WHERE id = v_plan_id;
      v_duration_months := coalesce(v_duration_months, 1);
      v_plan_is_lifetime := coalesce(v_plan_is_lifetime, false);
    END IF;

    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = v_plan_id,
        is_lifetime = is_lifetime OR v_plan_is_lifetime,
        is_founder = is_founder,
        renewal_date = CASE WHEN is_lifetime OR v_plan_is_lifetime THEN renewal_date
                            ELSE greatest(coalesce(renewal_date, now()), now())
                                 + make_interval(months => v_duration_months) END,
        updated_at = now()
    WHERE uid = v_user_id;
  END IF;

  IF v_coupon_id IS NOT NULL THEN
    PERFORM public.record_coupon_usage_admin_for(
      p_actor_uid, v_coupon_id, v_user_id,
      coalesce(v_plan_id, v_plan_name), p_request_id
    );
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.approve_premium_request_for(TEXT,TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_premium_request_for(TEXT,TEXT)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 5) Reward-order approval: order snapshot amount, credit gated on the
--    ledger insert actually landing. Both twins.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_review_reward_order(
  p_order_id UUID, p_status TEXT, p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_admin public.users%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
  v_new_balance INTEGER;
  v_rows INTEGER := 0;
  v_points INTEGER;
BEGIN
  SELECT * INTO v_admin FROM public.users WHERE uid = auth.uid()::text AND is_admin = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Admin access required'; END IF;
  IF p_status NOT IN ('approved', 'rejected') THEN RAISE EXCEPTION 'Invalid review status'; END IF;
  IF p_note IS NOT NULL AND length(p_note) > 1000 THEN RAISE EXCEPTION 'Note is too long'; END IF;
  SELECT * INTO v_order FROM public.reward_store_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Order not found'; END IF;
  IF v_order.status <> 'pending' THEN RETURN jsonb_build_object('success', false, 'status', v_order.status); END IF;
  UPDATE public.reward_store_orders SET status = p_status, notes = NULLIF(p_note, ''), approved_by = v_admin.uid, updated_at = now() WHERE id = p_order_id;
  IF p_status = 'rejected' THEN RETURN jsonb_build_object('success', true, 'status', 'rejected'); END IF;

  v_points := coalesce(v_order.amount_points, 0);
  INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (v_order.user_id, v_points, 'points_purchase', 'reward_order:' || v_order.id::text, v_order.id::text,
          jsonb_build_object('item_id', v_order.item_id, 'payment_method', v_order.payment_method, 'amount_egp', v_order.amount_egp))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 AND v_points > 0 THEN
    INSERT INTO public.user_reward_balances (user_id, points, level)
    VALUES (v_order.user_id, v_points, public.reward_level_for_points(v_points))
    ON CONFLICT (user_id) DO UPDATE
      SET points = public.user_reward_balances.points + v_points,
          level = public.reward_level_for_points(public.user_reward_balances.points + v_points),
          updated_at = now()
    RETURNING points INTO v_new_balance;
  ELSE
    SELECT points INTO v_new_balance FROM public.user_reward_balances WHERE user_id = v_order.user_id;
    v_points := 0;
  END IF;
  RETURN jsonb_build_object('success', true, 'status', 'approved', 'points_added', v_points, 'total_points', coalesce(v_new_balance, 0));
END;
$$;
REVOKE ALL ON FUNCTION public.admin_review_reward_order(UUID,TEXT,TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_review_reward_order(UUID,TEXT,TEXT) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_review_reward_order_for(
  p_actor_uid TEXT, p_order_id UUID, p_status TEXT, p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.reward_store_orders%ROWTYPE;
  v_new_balance INTEGER;
  v_approved_by TEXT;
  v_rows INTEGER := 0;
  v_points INTEGER;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_order_id IS NULL OR p_status NOT IN ('approved', 'rejected')
     OR char_length(COALESCE(p_note, '')) > 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_order FROM public.reward_store_orders
  WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002'; END IF;
  IF v_order.status <> 'pending' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  SELECT uid INTO v_approved_by FROM public.users WHERE uid = p_actor_uid;

  UPDATE public.reward_store_orders
  SET status = p_status, notes = NULLIF(trim(COALESCE(p_note, '')), ''),
      approved_by = v_approved_by, updated_at = now()
  WHERE id = p_order_id;

  IF p_status = 'rejected' THEN
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
  END IF;

  v_points := coalesce(v_order.amount_points, 0);
  INSERT INTO public.reward_points_ledger
    (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (v_order.user_id, v_points, 'points_purchase',
          'reward_order:' || v_order.id::text, v_order.id::text,
          jsonb_build_object('item_id', v_order.item_id,
                             'payment_method', v_order.payment_method,
                             'amount_egp', v_order.amount_egp,
                             'reviewed_by', p_actor_uid))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows > 0 AND v_points > 0 THEN
    INSERT INTO public.user_reward_balances (user_id, points, level)
    VALUES (v_order.user_id, v_points, public.reward_level_for_points(v_points))
    ON CONFLICT (user_id) DO UPDATE
      SET points = public.user_reward_balances.points + v_points,
          level = public.reward_level_for_points(
            public.user_reward_balances.points + v_points),
          updated_at = now()
    RETURNING points INTO v_new_balance;
  ELSE
    SELECT points INTO v_new_balance FROM public.user_reward_balances
    WHERE user_id = v_order.user_id;
    v_points := 0;
  END IF;

  RETURN jsonb_build_object('success', true, 'status', 'approved',
                            'points_added', v_points,
                            'total_points', coalesce(v_new_balance, 0));
END;
$$;
REVOKE ALL ON FUNCTION public.admin_review_reward_order_for(TEXT,UUID,TEXT,TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_review_reward_order_for(TEXT,UUID,TEXT,TEXT)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 6) Pending caps server-side (edge already caps app path at 3 pending;
--    direct PostgREST / web RPC bypassed it). Admin inserts unaffected.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cap_pending_premium_requests()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF coalesce(NEW.status, 'pending') = 'pending'
     AND NOT EXISTS (SELECT 1 FROM public.users
                     WHERE uid = auth.uid()::text AND is_admin = true)
     AND (SELECT count(*) FROM public.premium_requests
          WHERE user_id = NEW.user_id AND status = 'pending') >= 3 THEN
    RAISE EXCEPTION 'too_many_pending_requests' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_cap_pending_premium_requests ON public.premium_requests;
CREATE TRIGGER trg_cap_pending_premium_requests
  BEFORE INSERT ON public.premium_requests
  FOR EACH ROW EXECUTE FUNCTION public.cap_pending_premium_requests();

CREATE OR REPLACE FUNCTION public.create_reward_points_order(
  p_item_id TEXT, p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL, p_receipt_url TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_item public.reward_store_items%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_item_id IS NULL OR length(trim(p_item_id)) = 0 OR length(p_item_id) > 100 THEN RAISE EXCEPTION 'Invalid store item'; END IF;
  IF p_payment_method NOT IN ('vodafone_cash', 'instapay') THEN RAISE EXCEPTION 'Unsupported payment method'; END IF;
  IF p_payment_reference IS NOT NULL AND length(trim(p_payment_reference)) > 200 THEN RAISE EXCEPTION 'Payment reference is too long'; END IF;
  IF p_receipt_url IS NOT NULL AND length(p_receipt_url) > 1500000 THEN RAISE EXCEPTION 'Receipt is too large'; END IF;
  IF (SELECT count(*) FROM public.reward_store_orders
      WHERE user_id = v_user_id AND status = 'pending') >= 3 THEN
    RAISE EXCEPTION 'too_many_pending_orders' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true AND item_type = 'points_bundle';
  IF NOT FOUND THEN RAISE EXCEPTION 'Points bundle not found'; END IF;
  INSERT INTO public.reward_store_orders (user_id, item_id, order_type, amount_points, amount_egp, payment_method, payment_reference, receipt_url)
  VALUES (v_user_id, v_item.id, 'points_purchase', v_item.reward_points, v_item.price_egp, p_payment_method, NULLIF(trim(p_payment_reference), ''), p_receipt_url)
  RETURNING * INTO v_order;
  RETURN jsonb_build_object('success', true, 'order_id', v_order.id, 'status', v_order.status, 'amount_egp', v_order.amount_egp, 'reward_points', v_item.reward_points);
END;
$$;
REVOKE ALL ON FUNCTION public.create_reward_points_order(TEXT,TEXT,TEXT,TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_reward_points_order(TEXT,TEXT,TEXT,TEXT) TO authenticated;

-- App twin: same cap (after the idempotent-retry return, so a retry of
-- an existing order still answers instead of raising).
CREATE OR REPLACE FUNCTION public.create_reward_points_order_for(
  p_actor_uid TEXT, p_item_id TEXT, p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL, p_receipt_url TEXT DEFAULT NULL,
  p_client_request_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_item public.reward_store_items%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NULLIF(trim(COALESCE(p_client_request_id, '')), '') IS NOT NULL THEN
    SELECT * INTO v_order FROM public.reward_store_orders
    WHERE user_id = p_actor_uid AND client_request_id = trim(p_client_request_id);
    IF FOUND THEN
      RETURN jsonb_build_object('success', true, 'order_id', v_order.id,
        'status', v_order.status, 'amount_egp', v_order.amount_egp,
        'reward_points', v_order.amount_points, 'deduplicated', true);
    END IF;
  END IF;
  IF p_item_id IS NULL OR length(trim(p_item_id)) = 0 OR length(p_item_id) > 100 THEN
    RAISE EXCEPTION 'Invalid store item';
  END IF;
  IF p_payment_method NOT IN ('vodafone_cash', 'instapay') THEN
    RAISE EXCEPTION 'Unsupported payment method';
  END IF;
  IF p_payment_reference IS NOT NULL AND length(trim(p_payment_reference)) > 200 THEN
    RAISE EXCEPTION 'Payment reference is too long';
  END IF;
  IF p_receipt_url IS NOT NULL AND length(p_receipt_url) > 1500000 THEN
    RAISE EXCEPTION 'Receipt is too large';
  END IF;
  IF (SELECT count(*) FROM public.reward_store_orders
      WHERE user_id = p_actor_uid AND status = 'pending') >= 3 THEN
    RAISE EXCEPTION 'too_many_pending_orders' USING ERRCODE = 'P0001';
  END IF;
  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true AND item_type = 'points_bundle';
  IF NOT FOUND THEN RAISE EXCEPTION 'Points bundle not found'; END IF;
  INSERT INTO public.reward_store_orders
    (user_id, item_id, order_type, amount_points, amount_egp, payment_method,
     payment_reference, receipt_url, client_request_id)
  VALUES (p_actor_uid, v_item.id, 'points_purchase', v_item.reward_points,
          v_item.price_egp, p_payment_method,
          NULLIF(trim(p_payment_reference), ''), p_receipt_url,
          NULLIF(trim(COALESCE(p_client_request_id, '')), ''))
  RETURNING * INTO v_order;
  RETURN jsonb_build_object('success', true, 'order_id', v_order.id,
    'status', v_order.status, 'amount_egp', v_order.amount_egp,
    'reward_points', v_item.reward_points);
END;
$$;
REVOKE ALL ON FUNCTION public.create_reward_points_order_for(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_reward_points_order_for(TEXT,TEXT,TEXT,TEXT,TEXT,TEXT)
  TO service_role;

-- ---------------------------------------------------------------------------
-- 7) One coupon use per member, enforced by the database itself (every
--    path already locks the coupon row; this makes it structural).
--    Guarded: skipped if historical duplicates exist.
-- ---------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.coupon_usages
    GROUP BY coupon_id, user_id HAVING count(*) > 1
  ) THEN
    CREATE UNIQUE INDEX IF NOT EXISTS coupon_usages_coupon_user_unique
      ON public.coupon_usages (coupon_id, user_id);
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';

-- ---------------------------------------------------------------------------
-- 8) Games mint holes (surface A audit, 1 Jan 2027). Surgical patches to
--    live function bodies via pg_get_functiondef: each anchor must exist
--    or the migration fails loud instead of silently skipping. Idempotent:
--    a patch whose marker is already present is skipped.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  v_def TEXT;
  v_new TEXT;
BEGIN
  -- 8a. Daily reward box: gate on today's claim row too. claim_daily_gift
  -- writes daily_gift_claims + last_daily_claim but not last_daily_claim_at,
  -- so gift-then-box rolled prizes repeatedly: frame/membership grants
  -- committed before the claim-row conflict returned claimed=false.
  FOR v_def IN
    SELECT pg_get_functiondef(p.oid)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('claim_daily_reward_box', 'claim_daily_reward_box_for')
  LOOP
    IF position('daily_gift_claims dc' IN v_def) > 0 THEN
      CONTINUE;
    END IF;
    v_new := replace(v_def,
      'IF v_last_at IS NOT NULL AND v_last >= v_today THEN',
      'IF (v_last_at IS NOT NULL AND v_last >= v_today) OR EXISTS (SELECT 1 FROM public.daily_gift_claims dc WHERE dc.user_id = v_user_id AND dc.claim_date >= v_today) THEN');
    IF v_new = v_def THEN
      RAISE EXCEPTION 'box gate anchor not found';
    END IF;
    EXECUTE v_new;
  END LOOP;

  -- 8b. Stars only for level games: spin_wheel/mystery_box/arbitrary
  -- strings minted stars (3 stars = 60 coins via exchange) bypassing
  -- the one-shot daily paths.
  FOR v_def IN
    SELECT pg_get_functiondef(p.oid)
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('award_game_stars', 'mobile_award_game_stars')
  LOOP
    IF position('missing_letters' IN v_def) > 0 THEN
      CONTINUE;
    END IF;
    v_new := replace(v_def,
      'if v_game is null or length(v_game) > 40 then',
      'if v_game is null or v_game not in (''secret_word'', ''cosmic_match'', ''word_hunter'', ''missing_letters'', ''sequence_challenge'') then');
    IF v_new = v_def THEN
      RAISE EXCEPTION 'stars game anchor not found';
    END IF;
    EXECUTE v_new;
  END LOOP;

  -- 8c. Secret-word stage score clamp: 1,000,000 client score paid
  -- 250,000 coins per stage. Legit score is 25/word + 150 - hints;
  -- 1600 is the same ceiling every mini-game already uses.
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'secret_word_clear_stage_for'
  LIMIT 1;
  IF v_def IS NOT NULL AND position('1000000' IN v_def) > 0 THEN
    EXECUTE replace(v_def, 'least(coalesce(p_score, 0), 1000000)',
                           'least(coalesce(p_score, 0), 1600)');
  END IF;

  -- 8d. Referral monthly cap: count-then-insert raced. Lock per referrer.
  SELECT pg_get_functiondef(p.oid) INTO v_def
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'attach_referral_for'
  LIMIT 1;
  IF v_def IS NOT NULL AND position('referral-cap:' IN v_def) = 0 THEN
    v_new := replace(v_def,
      'select count(*) into v_month_count',
      'perform pg_advisory_xact_lock(hashtext(''referral-cap:'' || p_referrer_id)); select count(*) into v_month_count');
    IF v_new = v_def THEN
      RAISE EXCEPTION 'referral anchor not found';
    END IF;
    EXECUTE v_new;
  END IF;
END $$;

-- 8e. Direct table writes that pay or burn claims: mini_game_plays insert
-- paid coins/XP via trigger without the claim RPC; user_streaks own-row
-- FOR ALL let a member set streak=29; referrals/lucky/mystery claim
-- inserts burned once-ever claims. Reads stay; writes are RPC-only.
REVOKE INSERT, UPDATE, DELETE ON TABLE public.mini_game_plays FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS "insert own mini game plays" ON public.mini_game_plays;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_streaks FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.referrals FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.lucky_spin_claims FROM PUBLIC, anon, authenticated;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.mystery_box_claims FROM PUBLIC, anon, authenticated;

-- 8f. Legacy one-shot paths stacked on the current ones (wheel stars +
-- legacy spin points + mini spin coins, three payouts a day). No UI
-- caller remains for these two; the current paths stay.
REVOKE ALL ON FUNCTION public.claim_lucky_spin() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_mystery_box() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_lucky_spin() TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_mystery_box() TO service_role;

-- 8g. spin_wheel once-a-day as a database fact, not check-then-insert.
-- Guarded: skipped if historical duplicate days exist.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.mini_game_plays
    WHERE game_id = 'spin_wheel'
    GROUP BY user_id, played_on HAVING count(*) > 1
  ) THEN
    CREATE UNIQUE INDEX IF NOT EXISTS mini_game_plays_spin_wheel_day_unique
      ON public.mini_game_plays (user_id, played_on)
      WHERE game_id = 'spin_wheel';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';
