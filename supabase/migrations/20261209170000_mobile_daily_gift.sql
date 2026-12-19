-- The app's way into the daily mystery box.
--
-- The web opens the chest by calling claim_daily_gift() with the player taken
-- from auth.uid(). The app signs in with a Firebase identity that the session
-- edge function resolves to a user id itself, so auth.uid() is not the quiz
-- player there. This is the same claim with the player passed in, for the
-- service-role path only.
--
-- Nothing else changes: same UTC day, same seven-day cycle, same points and
-- coin table, same VIP coin bonus, same daily_gift_claims row with its
-- (user_id, claim_date) conflict guard, same reward_points_ledger entry and the
-- same event key 'daily_gift:<date>'. Additive only - the web's own function is
-- untouched.
--
-- Granted to service_role only. Never anon, never authenticated.

create or replace function public.mobile_claim_daily_gift(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id text := nullif(btrim(coalesce(p_user, '')), '');
  v_today date := (now() at time zone 'UTC')::date;
  v_last date;
  v_streak integer;
  v_day integer;
  v_points integer;
  v_coins integer;
  v_bonus integer := 0;
  v_inserted integer := 0;
  v_tier text;
begin
  if v_user_id is null then
    raise exception 'invalid_user';
  end if;

  insert into public.user_reward_balances (user_id, points, level, vip_tier)
  values (v_user_id, 0, 1, 'none')
  on conflict (user_id) do nothing;

  select last_daily_claim, daily_streak, vip_tier
  into v_last, v_streak, v_tier
  from public.user_reward_balances
  where user_id = v_user_id
  for update;

  if v_last = v_today then
    return jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'message', 'Already claimed today'
    );
  end if;

  if v_last = v_today - 1 then
    v_streak := greatest(1, v_streak + 1);
  else
    v_streak := 1;
  end if;

  v_day := ((v_streak - 1) % 7) + 1;
  v_points := case v_day
    when 1 then 10 when 2 then 15 when 3 then 20 when 4 then 25
    when 5 then 35 when 6 then 50 else 100
  end;
  v_coins := case v_day
    when 1 then 20 when 2 then 25 when 3 then 35 when 4 then 45
    when 5 then 60 when 6 then 80 else 150
  end;

  select daily_coin_bonus
  into v_bonus
  from public.vip_tiers
  where id = v_tier;
  v_coins := v_coins + coalesce(v_bonus, 0);

  insert into public.daily_gift_claims (user_id, claim_date, day_number, points_reward, coins_reward)
  values (v_user_id, v_today, v_day, v_points, v_coins)
  on conflict (user_id, claim_date) do nothing;
  get diagnostics v_inserted = row_count;

  if v_inserted = 0 then
    return jsonb_build_object('claimed', false, 'claim_date', v_today, 'streak', v_streak);
  end if;

  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (
    v_user_id,
    v_points,
    'daily_gift',
    'daily_gift:' || v_today,
    v_today::text,
    jsonb_build_object('day_number', v_day, 'coins', v_coins)
  );

  update public.user_reward_balances
  set
    points = points + v_points,
    coins = coins + v_coins,
    daily_streak = v_streak,
    last_daily_claim = v_today,
    level = public.reward_level_for_points(points + v_points),
    vip_tier = public.vip_tier_for_points(points + v_points),
    vip_updated_at = now(),
    updated_at = now()
  where user_id = v_user_id;

  return jsonb_build_object(
    'claimed', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'points', v_points,
    'coins', v_coins
  );
end;
$$;

revoke all on function public.mobile_claim_daily_gift(text) from public, anon, authenticated;
grant execute on function public.mobile_claim_daily_gift(text) to service_role;
