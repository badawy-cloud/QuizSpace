-- The daily reward box resets at Cairo midnight.
--
-- It used to open 24 hours after the member's own last claim, and every date it
-- wrote was the UTC date. He corrected that: the box opens again when the Cairo
-- calendar day is later than the Cairo day of the last claim. Africa/Cairo is the
-- zone in the function, not the server's and not UTC, so a claim at 23:50 keeps the
-- box shut at 00:01 and it opens at midnight. Cairo observes DST, so the date and
-- the next midnight are both derived with AT TIME ZONE rather than a fixed +2.
--
-- last_daily_claim and daily_gift_claims.claim_date now carry the Cairo date, which
-- is the member's own calendar day. claim_daily_gift shares both the column and the
-- streak counter, so it moves to the same calendar here; leaving it on UTC would
-- let a box claim made just after midnight hand it a second gift in the same day.
--
-- Undo: re-apply the previous definitions (the ones without Africa/Cairo), which
-- are the versions in supabase/migrations before this file.

CREATE OR REPLACE FUNCTION public.claim_daily_reward_box()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() at time zone 'Africa/Cairo')::date;
  v_next TIMESTAMPTZ;
  v_last DATE;
  v_last_at TIMESTAMPTZ;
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

  -- The box reopens at the member's own midnight in Cairo, not 24 hours after the
  -- last open and not the UTC date. Every date below is a Cairo calendar date.
  v_next := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');

  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;

  SELECT last_daily_claim, last_daily_claim_at, daily_streak, vip_tier
  INTO v_last, v_last_at, v_streak
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;

  -- One box per Cairo calendar day. The row above is locked, so two taps that
  -- arrive together cannot both pass this check. A claim made earlier today in
  -- Cairo keeps the box shut until the next Cairo midnight, however the UTC date
  -- reads, and a claim made yesterday reopens it at midnight even if that was
  -- only a few hours ago.
  IF v_last_at IS NOT NULL THEN
    v_last := (v_last_at at time zone 'Africa/Cairo')::date;
  END IF;

  IF v_last_at IS NOT NULL AND v_last >= v_today THEN
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', v_next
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
    -- The ledger already holds a row for this Cairo date. The gate above cannot
    -- let this member's own claim reach here, so another path wrote it: report the
    -- wait instead of paying twice.
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', v_next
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
    last_daily_claim_at = now(),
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
    'next_available_at', v_next
  );
END;
$function$

CREATE OR REPLACE FUNCTION public.daily_reward_box_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() at time zone 'Africa/Cairo')::date;
  v_next TIMESTAMPTZ;
  v_last_at TIMESTAMPTZ;
  v_locked BOOLEAN := false;
  v_claim public.daily_gift_claims%ROWTYPE;
  v_streak INTEGER := 0;
  v_plan TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  v_next := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');

  SELECT daily_streak INTO v_streak FROM public.user_reward_balances WHERE user_id = v_user_id;
  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;

  -- One box per Cairo calendar day. The gate is the Cairo date of the member's
  -- own last claim against the Cairo date now: a claim at 23:50 keeps the box shut
  -- at 00:10 and opens it again at the next midnight.
  SELECT last_daily_claim_at INTO v_last_at
  FROM public.user_reward_balances
  WHERE user_id = v_user_id;

  v_locked := v_last_at IS NOT NULL
    AND (v_last_at at time zone 'Africa/Cairo')::date >= v_today;

  SELECT * INTO v_claim
  FROM public.daily_gift_claims
  WHERE user_id = v_user_id
  ORDER BY created_at DESC
  LIMIT 1;

  RETURN jsonb_build_object(
    'claimed_today', v_locked,
    'claim_date', v_today,
    'streak', coalesce(v_streak, 0),
    'plan_id', v_plan,
    'next_available_at', CASE
      WHEN v_locked THEN v_next
      ELSE now()
    END,
    'prize', CASE WHEN v_locked AND v_claim.id IS NOT NULL THEN jsonb_build_object(
      'rarity', v_claim.rarity,
      'item_id', v_claim.item_id,
      'duration_days', v_claim.item_duration_days,
      'points', v_claim.points_reward,
      'coins', v_claim.coins_reward
    ) ELSE NULL END
  );
END;
$function$

CREATE OR REPLACE FUNCTION public.claim_daily_gift()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := auth.uid()::text;
  v_today DATE := (now() AT TIME ZONE 'Africa/Cairo')::date;
  v_last DATE;
  v_streak INTEGER;
  v_day INTEGER;
  v_points INTEGER;
  v_coins INTEGER;
  v_bonus INTEGER := 0;
  v_inserted INTEGER := 0;
  v_tier TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;

  SELECT last_daily_claim, daily_streak, vip_tier
  INTO v_last, v_streak, v_tier
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;

  IF v_last = v_today THEN
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'message', 'Already claimed today'
    );
  END IF;

  IF v_last = v_today - 1 THEN
    v_streak := GREATEST(1, v_streak + 1);
  ELSE
    v_streak := 1;
  END IF;

  v_day := ((v_streak - 1) % 7) + 1;
  v_points := CASE v_day
    WHEN 1 THEN 10 WHEN 2 THEN 15 WHEN 3 THEN 20 WHEN 4 THEN 25
    WHEN 5 THEN 35 WHEN 6 THEN 50 ELSE 100
  END;
  v_coins := CASE v_day
    WHEN 1 THEN 20 WHEN 2 THEN 25 WHEN 3 THEN 35 WHEN 4 THEN 45
    WHEN 5 THEN 60 WHEN 6 THEN 80 ELSE 150
  END;

  SELECT daily_coin_bonus
  INTO v_bonus
  FROM public.vip_tiers
  WHERE id = v_tier;
  v_coins := v_coins + COALESCE(v_bonus, 0);

  INSERT INTO public.daily_gift_claims (user_id, claim_date, day_number, points_reward, coins_reward)
  VALUES (v_user_id, v_today, v_day, v_points, v_coins)
  ON CONFLICT (user_id, claim_date) DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;

  IF v_inserted = 0 THEN
    RETURN jsonb_build_object('claimed', false, 'claim_date', v_today, 'streak', v_streak);
  END IF;

  INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user_id,
    v_points,
    'daily_gift',
    'daily_gift:' || v_today,
    v_today::text,
    jsonb_build_object('day_number', v_day, 'coins', v_coins)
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
  WHERE user_id = v_user_id;

  RETURN jsonb_build_object(
    'claimed', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'points', v_points,
    'coins', v_coins
  );
END;
$function$
