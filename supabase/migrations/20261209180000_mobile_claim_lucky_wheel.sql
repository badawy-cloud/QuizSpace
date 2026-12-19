-- The app's way into the daily wheel, sharing one claim with the site.
--
-- Additive only: one internal function and two entry points. claim_lucky_wheel
-- keeps its no-argument web contract; mobile_claim_lucky_wheel takes p_user for
-- the mobile session edge function, which verifies a Firebase identity and
-- resolves the app user id itself.
--
-- The roll, the once-a-day key lucky_wheel:<UTC date>, the balance update and
-- the two arcade stars all live in public.lucky_wheel_roll_and_grant(), which
-- both entry points call, so a spin in the app and a spin on the site share one
-- claim and cannot be farmed twice. The internal function is granted to nobody:
-- only the two entry points reach it, both as SECURITY DEFINER.

create or replace function public.lucky_wheel_roll_and_grant(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_today date := (now() at time zone 'utc')::date;
  v_key text := 'lucky_wheel:' || to_char(now() at time zone 'utc', 'YYYY-MM-DD');
  v_roll numeric := random() * 100;
  v_cum numeric := 0;
  v_item jsonb;
  v_prize jsonb;
  v_index integer;
  v_type text;
  v_amount integer;
  v_points integer := 0;
  v_coins integer := 0;
  v_rows integer := 0;
  v_stars jsonb;
  v_after record;
begin
  if v_user is null then
    raise exception 'Authentication required';
  end if;

  insert into public.user_reward_balances (user_id, points, level, vip_tier)
  values (v_user, 0, 1, 'none')
  on conflict (user_id) do nothing;

  -- Weighted pick over the server's own table.
  for v_item in select value from jsonb_array_elements(public.lucky_wheel_table()) loop
    v_cum := v_cum + (v_item->>'weight')::numeric;
    if v_roll < v_cum then
      v_prize := v_item;
      exit;
    end if;
  end loop;
  if v_prize is null then
    v_prize := public.lucky_wheel_table()->0;
  end if;

  v_index := (v_prize->>'index')::integer;
  v_type := v_prize->>'type';
  v_amount := (v_prize->>'amount')::integer;
  if v_type = 'coins' then
    v_coins := v_amount;
  else
    v_points := v_amount;
  end if;

  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (
    v_user,
    v_points,
    'lucky_wheel',
    v_key,
    v_today::text,
    jsonb_build_object('segment_index', v_index, 'type', v_type, 'amount', v_amount, 'coins', v_coins)
  )
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  if v_rows = 0 then
    raise exception 'already_claimed_today' using hint = 'The daily wheel is once a day, from midnight UTC.';
  end if;

  update public.user_reward_balances
  set points = points + v_points,
      coins = coins + v_coins,
      level = public.reward_level_for_points(points + v_points),
      vip_tier = public.vip_tier_for_points(points + v_points),
      vip_updated_at = now(),
      updated_at = now()
  where user_id = v_user;

  -- The arcade's two stars for the daily spin. A star-bank refusal must never
  -- roll back the prize the player just won. The app's star call takes the
  -- player explicitly, the web's takes auth.uid().
  begin
    if auth.uid() is not null then
      v_stars := public.award_game_stars('spin_wheel', 1, 2);
    else
      v_stars := public.mobile_award_game_stars(v_user, 'spin_wheel', 1, 2);
    end if;
  exception when others then
    v_stars := null;
  end;

  select coins, points, stars, level into v_after
  from public.user_reward_balances
  where user_id = v_user;

  return jsonb_build_object(
    'claimed', true,
    'claim_date', v_today,
    'segment_index', v_index,
    'prize', v_prize,
    'coins_awarded', v_coins,
    'points_awarded', v_points,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'stars', coalesce(v_after.stars, 0),
    'stars_awarded', coalesce((v_stars->>'stars_awarded')::integer, 0)
  );
end;
$$;

create or replace function public.claim_lucky_wheel()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;
  return public.lucky_wheel_roll_and_grant(v_user);
end;
$$;

create or replace function public.mobile_claim_lucky_wheel(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.lucky_wheel_roll_and_grant(p_user);
end;
$$;

revoke all on function public.lucky_wheel_roll_and_grant(text) from public;
revoke all on function public.lucky_wheel_roll_and_grant(text) from anon;
revoke all on function public.lucky_wheel_roll_and_grant(text) from authenticated;
revoke all on function public.claim_lucky_wheel() from public;
revoke all on function public.claim_lucky_wheel() from anon;
revoke all on function public.mobile_claim_lucky_wheel(text) from public;
revoke all on function public.mobile_claim_lucky_wheel(text) from anon;
revoke all on function public.mobile_claim_lucky_wheel(text) from authenticated;
grant execute on function public.claim_lucky_wheel() to authenticated;
grant execute on function public.mobile_claim_lucky_wheel(text) to service_role;

notify pgrst, 'reload schema';
