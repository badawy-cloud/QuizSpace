-- The app's way into the star bank's earning side.
--
-- Additive only: two new functions and their grants. Nothing dropped, no
-- existing function or row rewritten. The web keeps calling award_game_stars
-- and award_secret_word_stars with auth.uid(); these are the same operations
-- with the player passed in, for the mobile session edge function, which
-- verifies a Firebase identity and resolves the app user id itself.
--
-- The caps, the ledger event types, the metadata and the event keys are the
-- web's exactly, so a star earned in the app and a star earned on the site
-- share one bank and cannot be farmed twice:
--   game stars        3 a level, 9 a day per game, key game-stars:<game>:<user>:<day>:<level>
--   secret word stars 3 a level, 9 a day,         key secret-word:<user>:<day>:<level>
--
-- Granted to service_role only. Never anon, never authenticated.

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
  v_today_total integer;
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

  v_key := 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text;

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

create or replace function public.mobile_award_secret_word_stars(
  p_user text,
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
  v_key text;
  v_stars integer;
  v_today_total integer;
  v_rows integer := 0;
  v_total integer := 0;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if p_level is null or p_level < 1 or p_level > 999 then
    raise exception 'invalid_level';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0));
  end if;

  v_key := 'secret-word:' || v_user || ':' || v_today || ':' || p_level::text;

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

revoke all on function public.mobile_award_game_stars(text, text, integer, integer) from public, anon, authenticated;
revoke all on function public.mobile_award_secret_word_stars(text, integer, integer) from public, anon, authenticated;
grant execute on function public.mobile_award_game_stars(text, text, integer, integer) to service_role;
grant execute on function public.mobile_award_secret_word_stars(text, integer, integer) to service_role;
