-- Secret word: stars, and the star-to-coins exchange.
--
-- Additive only. One new column with a default, two new functions, one grant.
-- Nothing is dropped, nothing existing is rewritten, and no row of users,
-- completions or the reward ledger is touched except by the two new functions
-- when a player calls them.
--
-- Not applied yet: applying it needs database access this agent does not hold.

alter table public.user_reward_balances
  add column if not exists stars integer not null default 0;

-- Stars are earned by clearing a كلمة السر level: 1 to 3 per level, capped at
-- nine a day, and idempotent per player, day and level through the ledger's
-- unique (user_id, event_key).
create or replace function public.award_secret_word_stars(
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
  v_key text;
  v_stars integer;
  v_today_total integer;
  v_rows integer := 0;
  v_total integer := 0;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;
  if p_level is null or p_level < 1 or p_level > 999 then
    raise exception 'Invalid level';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0));
  end if;

  v_key := 'secret-word:' || v_user || ':' || v_today || ':' || p_level::text;

  -- Nine stars a day is the ceiling: three levels at three stars each.
  select coalesce(sum((metadata->>'stars')::integer), 0) into v_today_total
  from public.reward_points_ledger
  where user_id = v_user
    and event_type = 'secret_word_stars'
    and created_at >= date_trunc('day', now());

  if v_today_total + v_stars > 9 then
    v_stars := greatest(0, 9 - v_today_total);
  end if;
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0), 'reason', 'daily_cap');
  end if;

  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'secret_word_stars', v_key, null, jsonb_build_object('stars', v_stars, 'level', p_level))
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

-- One star is twenty coins. The exchange deducts the stars first and only then
-- credits coins through the existing grant_reward_coins, so a star can never be
-- spent twice.
create or replace function public.exchange_stars_for_coins(p_stars integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_rate constant integer := 20;
  v_have integer := 0;
  v_coins integer;
  v_left integer := 0;
  v_result jsonb;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;
  if p_stars is null or p_stars < 1 or p_stars > 100000 then
    raise exception 'Invalid star amount';
  end if;

  update public.user_reward_balances
  set stars = stars - p_stars, updated_at = now()
  where user_id = v_user and stars >= p_stars
  returning stars into v_left;

  if v_left is null then
    select stars into v_have from public.user_reward_balances where user_id = v_user;
    raise exception 'Not enough stars: % available', coalesce(v_have, 0);
  end if;

  v_coins := p_stars * v_rate;
  v_result := public.grant_reward_coins(
    v_user,
    v_coins,
    'star_exchange',
    'star-exchange:' || v_user || ':' || gen_random_uuid()::text,
    null,
    jsonb_build_object('stars', p_stars, 'rate', v_rate)
  );

  return jsonb_build_object(
    'coins_awarded', v_coins,
    'total_coins', (v_result->>'total_coins')::integer,
    'stars_left', v_left
  );
end;
$$;

revoke all on function public.award_secret_word_stars(integer, integer) from public, anon;
revoke all on function public.exchange_stars_for_coins(integer) from public, anon;
grant execute on function public.award_secret_word_stars(integer, integer) to authenticated;
grant execute on function public.exchange_stars_for_coins(integer) to authenticated;
