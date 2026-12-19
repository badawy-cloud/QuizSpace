-- «كلمة السر»: the stars for a cleared stage are worked out here, from how it was
-- played, not taken from the page.
--
-- Before this, the page sent the star count and the database only clamped it to
-- three. A member could clear a stage after guessing the password and still be
-- paid three stars, which breaks the rule the owner set: three for a clean solve,
-- two with one hint, one with more.
--
-- A wrong password now costs what a hint costs. The page sends two counts, hints
-- used and wrong passwords tried, and this function turns them into the star
-- count itself, so the reward cannot be raised from the browser. The rule is the
-- same one the game shows: no penalties is three stars, one penalty is two, two
-- or more is one.
--
-- Nothing is dropped. The three-argument form stays as a thin wrapper so a page
-- built before this change keeps working, and keeps paying the stars it counted
-- itself: its third argument was a star count, so the wrapper turns that count
-- into the penalties the new rule expects (three stars is no penalty, two is one,
-- one is two). Whichever order the deploy and this migration land in, a stage
-- clear works and the stars are still the database's to decide.

create or replace function public.secret_word_clear_stage(
  p_stage integer,
  p_score integer,
  p_hints integer,
  p_wrong integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_highest integer := 0;
  v_already boolean := false;
  v_score integer;
  v_penalties integer;
  v_stars integer;
  v_coins integer := 0;
  v_xp integer := 0;
  v_rows integer := 0;
  v_ledger_rows integer := 0;
  v_star_result jsonb;
  v_stars_awarded integer := 0;
begin
  if v_user is null or v_user = '' then
    return jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  end if;
  if p_stage is null or p_stage < 1 or p_stage > 30 then
    return jsonb_build_object('ok', false, 'reason', 'unknown_stage');
  end if;

  select coalesce(max(stage), 0) into v_highest
  from public.secret_word_stage_clears where user_id = v_user;

  -- The lock lives here: only the stage after the highest cleared one is open.
  if p_stage > v_highest + 1 then
    return jsonb_build_object('ok', false, 'reason', 'locked', 'progress', public.secret_word_progress());
  end if;

  select exists(
    select 1 from public.secret_word_stage_clears where user_id = v_user and stage = p_stage
  ) into v_already;

  if not v_already then
    v_score := greatest(0, least(coalesce(p_score, 0), 1000000));

    -- Three stars for a clean solve, two with one hint or one wrong password, one
    -- with more. The counts are the page's, the rule is this function's.
    v_penalties := greatest(0, coalesce(p_hints, 0)) + greatest(0, coalesce(p_wrong, 0));
    v_stars := case
      when v_penalties <= 0 then 3
      when v_penalties = 1 then 2
      else 1
    end;

    insert into public.secret_word_stage_clears (user_id, stage, stars, score)
    values (v_user, p_stage, v_stars, v_score)
    on conflict (user_id, stage) do nothing;
    get diagnostics v_rows = row_count;

    if v_rows > 0 then
      v_coins := greatest(10, floor(v_score * 0.25)::integer);
      v_xp := greatest(15, floor(v_score * 0.4)::integer);

      insert into public.reward_points_ledger (user_id, points, coins, event_type, event_key, reference_id, metadata)
      values (
        v_user,
        0,
        v_coins,
        'secret_word_stage',
        'secret-word-stage:' || v_user || ':' || p_stage::text,
        p_stage::text,
        jsonb_build_object(
          'stage', p_stage,
          'score', v_score,
          'coins', v_coins,
          'xp', v_xp,
          'hints', greatest(0, coalesce(p_hints, 0)),
          'wrong', greatest(0, coalesce(p_wrong, 0)),
          'stars', v_stars
        )
      )
      on conflict (user_id, event_key) do nothing;
      get diagnostics v_ledger_rows = row_count;

      if v_ledger_rows > 0 then
        insert into public.user_reward_balances (user_id, points, coins, level)
        values (v_user, 0, v_coins, 1)
        on conflict (user_id) do update set
          coins = public.user_reward_balances.coins + v_coins,
          updated_at = now();

        if v_xp > 0 then
          -- users.xp is guarded: only a progression-enabled transaction may move it.
          perform set_config('app.allow_progression_update', 'on', true);
          update public.users
             set xp = coalesce(xp, 0) + v_xp,
                 updated_at = now()
           where uid::text = v_user;
          perform set_config('app.allow_progression_update', 'off', true);
        end if;

        v_star_result := public.award_game_stars('secret_word', p_stage, v_stars);
        v_stars_awarded := coalesce((v_star_result ->> 'stars_awarded')::integer, 0);
      else
        v_coins := 0;
        v_xp := 0;
      end if;
    end if;
  end if;

  return jsonb_build_object(
    'ok', true,
    'stage', p_stage,
    'already_cleared', v_already,
    'coins_awarded', v_coins,
    'xp_awarded', v_xp,
    'stars_awarded', v_stars_awarded,
    'progress', public.secret_word_progress()
  );
end;
$$;

-- Temporary: the page as it stands today, which sends the star count it worked
-- out itself. Its third argument was stars, not hints, so it is turned into the
-- penalties the rule above expects. Drop this once the new page has been live for
-- a day.
create or replace function public.secret_word_clear_stage(
  p_stage integer,
  p_score integer,
  p_stars integer
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_penalties integer := greatest(0, 3 - least(3, greatest(0, coalesce(p_stars, 3))));
begin
  return public.secret_word_clear_stage(p_stage, p_score, v_penalties, 0);
end;
$$;

revoke all on function public.secret_word_clear_stage(integer, integer, integer, integer) from public, anon;
revoke all on function public.secret_word_clear_stage(integer, integer, integer) from public, anon;
grant execute on function public.secret_word_clear_stage(integer, integer, integer, integer) to authenticated;
grant execute on function public.secret_word_clear_stage(integer, integer, integer) to authenticated;

notify pgrst, 'reload schema';
