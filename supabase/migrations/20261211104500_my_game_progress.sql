-- Where a member left off in a game, read back from their own account.
--
-- A cleared level already pays stars through public.award_game_stars, which
-- writes one ledger entry per game, level and day with the level and the stars
-- in its metadata. Nothing ever read those entries back, so every visit opened
-- at level one on every device and the progress lived only in the page.
--
-- This exposes the same rows: the highest level the member has cleared in a
-- game, and the stars those levels paid. Read only, no new table, no row
-- rewritten. A member who has never cleared a level gets zero, and the game
-- opens at level one.

create or replace function public.my_game_progress(p_game text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_game text := nullif(btrim(coalesce(p_game, '')), '');
  v_level integer := 0;
  v_stars integer := 0;
  v_total integer := 0;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;
  if v_game is null or length(v_game) > 40 then
    raise exception 'Invalid game';
  end if;

  select coalesce(max((metadata ->> 'level')::integer), 0),
         coalesce(sum((metadata ->> 'stars')::integer), 0)
    into v_level, v_stars
  from public.reward_points_ledger
  where user_id = v_user
    and event_type = 'game_stars'
    and metadata ->> 'game' = v_game;

  select coalesce(stars, 0)
    into v_total
  from public.user_reward_balances
  where user_id = v_user;

  return jsonb_build_object(
    'game', v_game,
    'cleared_levels', v_level,
    'stars', v_stars,
    'total_stars', coalesce(v_total, 0)
  );
end;
$$;

revoke all on function public.my_game_progress(text) from public, anon;
grant execute on function public.my_game_progress(text) to authenticated;
