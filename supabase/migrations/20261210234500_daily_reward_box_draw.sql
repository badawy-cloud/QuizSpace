-- The daily box draws a random prize across three rarities and pays it.
--
-- Additive. The web's claim_daily_gift() and the app's mobile_claim_daily_gift()
-- are untouched; they still pay the old fixed table for anyone still calling
-- them, and daily_gift_claims' UNIQUE (user_id, claim_date) is what stops both
-- paths paying the same day. This adds the draw the box now asks for.
--
-- Rarity: ordinary 70, gold 25, diamond 5. The seventh consecutive day rolls at
-- least gold, which is the streak boost: the roll happens inside the gold and
-- diamond slice only, so a day-seven box cannot come back ordinary.
--
-- Frame prizes come from reward_store_items and are granted through
-- grant_frame_reward(), so a rental never shortens a permanent frame. Diamond
-- only frames are in the pool only when the winner's plan is diamond at draw
-- time, which is the store's own gate kept intact.

-- 1a. The rarity odds live here, once. The draw rolls against this table and the
--     box prints the odds from it, so what a member is told and what the box
--     pays cannot drift apart.
CREATE OR REPLACE FUNCTION public.daily_reward_box_rarity_weights()
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT '[
    {"rarity":"ordinary","weight":70},
    {"rarity":"gold","weight":25},
    {"rarity":"diamond","weight":5}
  ]'::jsonb;
$$;

-- 1b. The prize table, in the database, so the client animates to what it is
--    told instead of choosing for itself.
CREATE OR REPLACE FUNCTION public.daily_reward_box_prizes()
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT '[
    {"rarity":"ordinary","id":"coins_40","type":"coins","amount":40,"weight":30},
    {"rarity":"ordinary","id":"coins_70","type":"coins","amount":70,"weight":20},
    {"rarity":"ordinary","id":"points_25","type":"points","amount":25,"weight":25},
    {"rarity":"ordinary","id":"points_40","type":"points","amount":40,"weight":10},
    {"rarity":"ordinary","id":"frame_rental","type":"frame","weight":15},
    {"rarity":"gold","id":"coins_300","type":"coins","amount":300,"weight":45},
    {"rarity":"gold","id":"coins_500","type":"coins","amount":500,"weight":20},
    {"rarity":"gold","id":"coins_250","type":"coins","amount":250,"weight":15},
    {"rarity":"gold","id":"points_150","type":"points","amount":150,"weight":20},
    {"rarity":"diamond","id":"membership_7d","type":"membership","days":7,"weight":40},
    {"rarity":"diamond","id":"frame_premium","type":"frame","weight":30},
    {"rarity":"diamond","id":"points_1500","type":"points","amount":1500,"weight":30}
  ]'::jsonb;
$$;

-- 2. A box-paid week of Diamond has to give the member their own plan back when
--    it runs out, so the grant remembers what it replaced. Without this, a gold
--    member who won a diamond week would fall to expired instead of to gold.
CREATE TABLE IF NOT EXISTS public.reward_membership_grants (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  claim_date DATE NOT NULL,
  granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ NOT NULL,
  previous_plan_id TEXT,
  previous_plan_name TEXT,
  previous_is_premium BOOLEAN NOT NULL DEFAULT false,
  previous_renewal_date TIMESTAMPTZ,
  previous_premium_until TIMESTAMPTZ,
  UNIQUE (user_id, claim_date)
);

ALTER TABLE public.reward_membership_grants ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS reward_membership_grants_own_read ON public.reward_membership_grants;
CREATE POLICY reward_membership_grants_own_read ON public.reward_membership_grants
  FOR SELECT TO authenticated
  USING (user_id = auth.uid()::text);

-- 3. Put a member back on their own plan once a box-paid week has run out. Only
--    acts when their access has already lapsed, so a subscription they bought
--    after winning is never touched.
CREATE OR REPLACE FUNCTION public.sync_my_membership_entitlements()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_grant public.reward_membership_grants%ROWTYPE;
  v_restored INTEGER := 0;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  FOR v_grant IN
    SELECT * FROM public.reward_membership_grants
    WHERE user_id = v_user_id AND expires_at <= now()
    ORDER BY expires_at
  LOOP
    PERFORM set_config('app.allow_subscription_update', 'on', true);
    UPDATE public.users
    SET
      is_premium = v_grant.previous_is_premium,
      plan_id = v_grant.previous_plan_id,
      plan_name = v_grant.previous_plan_name,
      renewal_date = v_grant.previous_renewal_date,
      premium_until = v_grant.previous_premium_until,
      updated_at = now()
    WHERE uid = v_user_id
      AND (renewal_date IS NULL OR renewal_date <= now());
    v_restored := v_restored + 1;
  END LOOP;

  DELETE FROM public.reward_membership_grants
  WHERE user_id = v_user_id AND expires_at <= now();

  RETURN jsonb_build_object('restored', v_restored);
END;
$$;

REVOKE ALL ON FUNCTION public.sync_my_membership_entitlements() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_my_membership_entitlements() TO authenticated;

-- 4. Today's state, for the countdown on a fresh visit. No draw here.
CREATE OR REPLACE FUNCTION public.daily_reward_box_status()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() at time zone 'UTC')::date;
  v_claim public.daily_gift_claims%ROWTYPE;
  v_streak INTEGER := 0;
  v_plan TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT daily_streak INTO v_streak FROM public.user_reward_balances WHERE user_id = v_user_id;
  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;

  SELECT * INTO v_claim
  FROM public.daily_gift_claims
  WHERE user_id = v_user_id AND claim_date = v_today;

  RETURN jsonb_build_object(
    'claimed_today', FOUND,
    'claim_date', v_today,
    'streak', coalesce(v_streak, 0),
    'plan_id', v_plan,
    'next_available_at', ((v_today + 1)::timestamp at time zone 'UTC'),
    'prize', CASE WHEN FOUND THEN jsonb_build_object(
      'rarity', v_claim.rarity,
      'item_id', v_claim.item_id,
      'duration_days', v_claim.item_duration_days,
      'points', v_claim.points_reward,
      'coins', v_claim.coins_reward
    ) ELSE NULL END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.daily_reward_box_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_status() TO authenticated;

-- 5. The draw itself.
CREATE OR REPLACE FUNCTION public.claim_daily_reward_box()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() at time zone 'UTC')::date;
  v_last DATE;
  v_streak INTEGER := 0;
  v_day INTEGER;
  v_plan TEXT;
  v_is_diamond BOOLEAN := false;
  v_has_paid BOOLEAN := false;
  v_inserted INTEGER := 0;
  v_bonus INTEGER := 0;
  v_rarity TEXT;
  v_target NUMERIC;
  v_prize JSONB;
  v_type TEXT;
  v_amount INTEGER := 0;
  v_points INTEGER := 0;
  v_coins INTEGER := 0;
  v_item_id TEXT;
  v_item_name TEXT;
  v_days INTEGER;
  v_expires TIMESTAMPTZ;
  v_label TEXT;
  v_balance RECORD;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;

  SELECT last_daily_claim, daily_streak, vip_tier
  INTO v_last, v_streak
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;

  IF v_last = v_today THEN
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', ((v_today + 1)::timestamp at time zone 'UTC')
    );
  END IF;

  IF v_last = v_today - 1 THEN
    v_streak := greatest(1, v_streak + 1);
  ELSE
    v_streak := 1;
  END IF;
  v_day := ((v_streak - 1) % 7) + 1;

  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;
  -- Active paid access at draw time. The week of Diamond is only for a member who
  -- has none: a paying member's own expiry is never rewritten or extended by a box.
  v_has_paid := EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.uid = v_user_id
      AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
  );
  v_is_diamond := lower(coalesce(v_plan, '')) = 'diamond'
    AND EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = v_user_id
        AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    );

  -- Rarity, rolled from the same weights the box prints. The seventh consecutive
  -- day removes ordinary from the roll, which is the streak boost: it cannot come
  -- back ordinary, and gold keeps its share of what is left.
  SELECT random() * sum((w ->> 'weight')::numeric)
  INTO v_target
  FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) AS w
  WHERE v_day <> 7 OR (w ->> 'rarity') <> 'ordinary';

  SELECT w ->> 'rarity' INTO v_rarity
  FROM (
    SELECT w, sum((w ->> 'weight')::numeric) OVER (ORDER BY ord) AS running
    FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) WITH ORDINALITY AS t(w, ord)
    WHERE v_day <> 7 OR (w ->> 'rarity') <> 'ordinary'
  ) AS weighted_rarity
  WHERE weighted_rarity.running >= v_target
  ORDER BY weighted_rarity.running
  LIMIT 1;

  -- Prize inside the rarity, weighted. The target is drawn once, outside the
  -- candidate rows, so every row is measured against the same number.
  SELECT random() * sum((p ->> 'weight')::numeric)
  INTO v_target
  FROM jsonb_array_elements(public.daily_reward_box_prizes()) AS t(p)
  WHERE p ->> 'rarity' = v_rarity
    AND NOT (v_has_paid AND (p ->> 'id') = 'membership_7d');

  SELECT p INTO v_prize
  FROM (
    SELECT p, sum((p ->> 'weight')::numeric) OVER (ORDER BY ord) AS running
    FROM jsonb_array_elements(public.daily_reward_box_prizes()) WITH ORDINALITY AS t(p, ord)
    WHERE p ->> 'rarity' = v_rarity
      AND NOT (v_has_paid AND (p ->> 'id') = 'membership_7d')
  ) AS weighted
  WHERE weighted.running >= v_target
  ORDER BY weighted.running
  LIMIT 1;

  v_type := v_prize ->> 'type';

  IF v_type = 'coins' THEN
    v_coins := (v_prize ->> 'amount')::integer;
    v_amount := v_coins;
    SELECT daily_coin_bonus INTO v_bonus
    FROM public.vip_tiers
    WHERE id = (SELECT vip_tier FROM public.user_reward_balances WHERE user_id = v_user_id);
    v_coins := v_coins + coalesce(v_bonus, 0);
    v_label := 'كيس عملات: ' || v_coins::text;
  ELSIF v_type = 'points' THEN
    v_points := (v_prize ->> 'amount')::integer;
    v_amount := v_points;
    v_label := 'نقاط: ' || v_points::text;
  ELSIF v_type = 'membership' AND v_has_paid THEN
    -- Belt and braces: the roll above already excludes it for a paying member.
    v_type := 'points';
    v_points := 1500;
    v_amount := v_points;
    v_label := 'نقاط: ' || v_points::text;
  ELSIF v_type = 'membership' THEN
    v_days := coalesce((v_prize ->> 'days')::integer, 7);
    v_expires := now() + make_interval(days => v_days);
    INSERT INTO public.reward_membership_grants (
      user_id, claim_date, expires_at,
      previous_plan_id, previous_plan_name, previous_is_premium,
      previous_renewal_date, previous_premium_until
    )
    SELECT v_user_id, v_today, v_expires,
      u.plan_id, u.plan_name, coalesce(u.is_premium, false),
      u.renewal_date, u.premium_until
    FROM public.users u WHERE u.uid = v_user_id
    ON CONFLICT (user_id, claim_date) DO NOTHING;

    PERFORM set_config('app.allow_subscription_update', 'on', true);
    UPDATE public.users
    SET
      is_premium = true,
      plan_id = 'diamond',
      plan_name = 'Diamond',
      renewal_date = greatest(coalesce(renewal_date, now()), now()) + make_interval(days => v_days),
      premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => v_days),
      updated_at = now()
    WHERE uid = v_user_id;

    v_label := 'أسبوع باقة Diamond';
  ELSIF v_type = 'frame' THEN
    IF v_rarity = 'ordinary' THEN
      v_days := CASE
        WHEN random() < 0.40 THEN 1
        WHEN random() < 0.667 THEN 2
        WHEN random() < 0.889 THEN 3
        ELSE 7
      END;
      SELECT id, name_ar INTO v_item_id, v_item_name
      FROM public.reward_store_items
      WHERE item_type = 'frame' AND is_active = true
        AND price_points <= 1200
        AND min_plan = 'free'
      ORDER BY
        (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
        random()
      LIMIT 1;
    ELSE
      -- Permanent for frames the store prices at 1200 or less; a 30-day rental
      -- may draw a higher-priced frame. Diamond-only frames join the pool only
      -- when the winner is a Diamond member at draw time.
      IF random() < 0.5 THEN
        SELECT id, name_ar INTO v_item_id, v_item_name
        FROM public.reward_store_items
        WHERE item_type = 'frame' AND is_active = true
          AND (
            (price_points <= 1200 AND (min_plan = 'free' OR (min_plan = 'diamond' AND v_is_diamond)))
          )
        ORDER BY
          (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
          random()
        LIMIT 1;
      ELSE
        v_days := 30;
        SELECT id, name_ar INTO v_item_id, v_item_name
        FROM public.reward_store_items
        WHERE item_type = 'frame' AND is_active = true
          AND (min_plan = 'free' OR (min_plan = 'diamond' AND v_is_diamond))
        ORDER BY
          (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
          random()
        LIMIT 1;
      END IF;
    END IF;

    IF v_item_id IS NULL THEN
      -- No frame left to give: the box pays its diamond points value instead of
      -- a prize that would do nothing.
      v_type := 'points';
      v_points := CASE WHEN v_rarity = 'diamond' THEN 1500 ELSE 40 END;
      v_label := 'نقاط: ' || v_points::text;
    ELSE
      PERFORM public.grant_frame_reward(v_user_id, v_item_id, v_days, 'daily_gift');
      v_label := coalesce(v_item_name, v_item_id) ||
        CASE WHEN v_days IS NULL THEN ' (دائم)' ELSE ' (' || v_days::text || ' أيام)' END;
    END IF;
  END IF;

  INSERT INTO public.daily_gift_claims (
    user_id, claim_date, day_number, points_reward, coins_reward,
    rarity, item_id, item_duration_days, rolls
  )
  VALUES (v_user_id, v_today, v_day, v_points, v_coins, v_rarity, v_item_id, v_days, 1)
  ON CONFLICT (user_id, claim_date) DO NOTHING;
  GET DIAGNOSTICS v_inserted = row_count;

  IF v_inserted = 0 THEN
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', ((v_today + 1)::timestamp at time zone 'UTC')
    );
  END IF;

  INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user_id, v_points, 'daily_reward_box', 'daily_reward_box:' || v_today, v_today::text,
    jsonb_build_object('rarity', v_rarity, 'prize', v_prize ->> 'id', 'coins', v_coins, 'item_id', v_item_id)
  );

  UPDATE public.user_reward_balances
  SET
    points = points + v_points,
    coins = coins + v_coins,
    daily_streak = v_streak,
    last_daily_claim = v_today,
    level = public.reward_level_for_points(points + v_points),
    vip_tier = public.vip_tier_for_points(points + v_points),
    vip_updated_at = now(),
    updated_at = now()
  WHERE user_id = v_user_id
  RETURNING points, coins, level INTO v_balance;

  RETURN jsonb_build_object(
    'claimed', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'rarity', v_rarity,
    'prize', jsonb_build_object(
      'id', v_prize ->> 'id',
      'type', v_type,
      'amount', v_amount,
      'points', v_points,
      'coins', v_coins,
      'item_id', v_item_id,
      'item_name', v_item_name,
      'duration_days', v_days,
      'label', v_label
    ),
    'balance', jsonb_build_object('points', v_balance.points, 'coins', v_balance.coins, 'level', v_balance.level),
    'next_available_at', ((v_today + 1)::timestamp at time zone 'UTC')
  );
END;
$$;

REVOKE ALL ON FUNCTION public.claim_daily_reward_box() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_daily_reward_box() TO authenticated;

-- 6. The odds the box prints. Derived from the two tables above, never typed in
--    the component, so a member is told the same number the draw uses.
CREATE OR REPLACE FUNCTION public.daily_reward_box_odds()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_has_paid BOOLEAN := false;
BEGIN
  -- The odds a member is shown are the odds the draw uses for them, and the week
  -- of Diamond is not in a paying member's draw at all.
  IF v_user_id IS NOT NULL AND v_user_id <> '' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = v_user_id
        AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    ) INTO v_has_paid;
  END IF;

  RETURN (
  WITH rarities AS (
    SELECT (r ->> 'rarity') AS rarity, (r ->> 'weight')::numeric AS weight
    FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) AS r
  ),
  rarity_total AS (
    SELECT sum(weight) AS total FROM rarities
  ),
  prizes AS (
    SELECT
      (p ->> 'rarity') AS rarity,
      (p ->> 'id') AS id,
      (p ->> 'type') AS type,
      (p ->> 'weight')::numeric AS weight
    FROM jsonb_array_elements(public.daily_reward_box_prizes()) AS p
    WHERE NOT (v_has_paid AND (p ->> 'id') = 'membership_7d')
  ),
  prize_total AS (
    SELECT rarity, sum(weight) AS total FROM prizes GROUP BY rarity
  )
  SELECT jsonb_build_object(
    'rarities', (
      SELECT jsonb_agg(
        jsonb_build_object(
          'rarity', rarities.rarity,
          'percent', round(rarities.weight * 100.0 / rarity_total.total, 1)
        )
        ORDER BY rarities.weight DESC
      )
      FROM rarities, rarity_total
    ),
    'prizes', (
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', prizes.id,
          'rarity', prizes.rarity,
          'type', prizes.type,
          'percent', round(
            prizes.weight * 100.0 / prize_total.total
            * (SELECT weight FROM rarities WHERE rarities.rarity = prizes.rarity)
            / rarity_total.total,
            2
          )
        )
        ORDER BY prizes.rarity, prizes.weight DESC
      )
      FROM prizes
      JOIN prize_total ON prize_total.rarity = prizes.rarity
      CROSS JOIN rarity_total
    )
  )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.daily_reward_box_odds() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_odds() TO authenticated;
