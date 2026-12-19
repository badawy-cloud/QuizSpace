-- The daily lucky wheel pays what it shows.
--
-- Additive only: three new functions and their grants. Nothing dropped, no
-- existing function or row rewritten. The wheel's prize table moves here, to
-- the server, and the browser animates to the index this returns instead of
-- choosing the prize itself.
--
-- One roll per UTC day per player, keyed lucky_wheel:<YYYY-MM-DD> in
-- reward_points_ledger, whose unique (user_id, event_key) is what refuses a
-- second call the same day. Coins and XP are paid through the same balance
-- update claim_daily_gift uses, so there is one place where coins and points
-- move. Every wedge is payable: coins and XP only, no streak freeze, no
-- multiplier, no mystery box that does nothing.
--
-- The two arcade stars for the daily spin are granted here too, through
-- award_game_stars, so the client no longer awards stars for the wheel and
-- cannot double-award them.

create or replace function public.lucky_wheel_table()
returns jsonb
language sql
immutable
as $$
  select '[
    {"index":0,"id":"prize_1","label":"+10 عملات","type":"coins","amount":10,"weight":22},
    {"index":1,"id":"prize_2","label":"+25 XP","type":"xp","amount":25,"weight":22},
    {"index":2,"id":"prize_3","label":"+50 عملة","type":"coins","amount":50,"weight":12},
    {"index":3,"id":"prize_4","label":"+40 XP","type":"xp","amount":40,"weight":14},
    {"index":4,"id":"prize_5","label":"+100 XP","type":"xp","amount":100,"weight":6},
    {"index":5,"id":"prize_6","label":"+75 عملة","type":"coins","amount":75,"weight":8},
    {"index":6,"id":"prize_7","label":"+15 عملة","type":"coins","amount":15,"weight":12},
    {"index":7,"id":"prize_8","label":"+60 XP","type":"xp","amount":60,"weight":4}
  ]'::jsonb;
$$;

create or replace function public.claim_lucky_wheel()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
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
  if v_user is null or v_user = '' then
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
  -- roll back the prize the player just won.
  begin
    v_stars := public.award_game_stars('spin_wheel', 1, 2);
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

create or replace function public.lucky_wheel_status()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_today date := (now() at time zone 'utc')::date;
  v_key text := 'lucky_wheel:' || to_char(now() at time zone 'utc', 'YYYY-MM-DD');
  v_meta jsonb;
  v_after record;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;

  select metadata into v_meta
  from public.reward_points_ledger
  where user_id = v_user and event_key = v_key;

  select coins, points, stars, level into v_after
  from public.user_reward_balances
  where user_id = v_user;

  return jsonb_build_object(
    'claim_date', v_today,
    'claimed_today', v_meta is not null,
    'segment_index', case when v_meta is not null then (v_meta->>'segment_index')::integer end,
    'prize', case when v_meta is not null then jsonb_build_object(
      'type', v_meta->>'type',
      'amount', (v_meta->>'amount')::integer
    ) end,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'stars', coalesce(v_after.stars, 0)
  );
end;
$$;

revoke all on function public.claim_lucky_wheel() from public;
revoke all on function public.lucky_wheel_status() from public;
revoke all on function public.lucky_wheel_table() from public;
revoke all on function public.claim_lucky_wheel() from anon;
revoke all on function public.lucky_wheel_status() from anon;
revoke all on function public.lucky_wheel_table() from anon;
grant execute on function public.claim_lucky_wheel() to authenticated;
grant execute on function public.lucky_wheel_status() to authenticated;
grant execute on function public.lucky_wheel_table() to authenticated;

notify pgrst, 'reload schema';
