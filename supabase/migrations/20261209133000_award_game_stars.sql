-- One star bank for the whole arcade.
--
-- Additive only: one new function, its grants. Nothing dropped, no existing
-- function or row rewritten. The secret-word function keeps working as it is.
--
-- Any game in the rewards hub earns stars through this one call, and the ledger's
-- unique (user_id, event_key) makes a repeated completion of the same level on
-- the same day a no-op, so no game can be farmed.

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
  v_today_total integer;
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

  v_key := 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text;

  -- Nine a day per game, counted from this function's own entries for that game.
  -- There is no ceiling across games: the bank is meant to grow from all of them.
  select coalesce(sum((metadata->>'stars')::integer), 0) into v_today_total
  from public.reward_points_ledger
  where user_id = v_user
    and event_type = 'game_stars'
    and metadata->>'game' = v_game
    and created_at >= date_trunc('day', now());

  if v_today_total + v_stars > 9 then
    v_stars := greatest(0, 9 - v_today_total);
  end if;
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0), 'reason', 'daily_cap');
  end if;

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

revoke all on function public.award_game_stars(text, integer, integer) from public, anon;
grant execute on function public.award_game_stars(text, integer, integer) to authenticated;
