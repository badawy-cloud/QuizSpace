-- «كلمة السر»: the app plays the same ladder as the site, on the same rows.
--
-- The site's three functions read the member from auth.uid(), which is right for
-- a page signed in to Supabase and wrong for the app: the app proves who it is
-- with a Firebase token, and the session function resolves that to a member's
-- users.uid itself. So the body of each function moves into an actor-taking
-- version, and the site's own signature becomes a thin wrapper that passes
-- auth.uid() to it. One implementation, two ways in, and the ladder, the lock,
-- the payout and the star rule stay exactly what they were: a clear made on the
-- site opens the same stage in the app, and a clear made in the app opens it on
-- the site.
--
-- Nothing here is callable by a browser or by the anon key. The _for functions
-- take the member as an argument, so only the session function, which has already
-- verified a Firebase token, may run them: they are revoked from public, anon and
-- authenticated, and granted to service_role alone.
--
-- No table is created or altered. The rows are the site's own:
--   public.secret_word_stage_clears  one row per cleared stage, with its stars
--   public.secret_word_ad_state      the ad cursor, one row per member
-- and the payout goes through the same public.reward_points_ledger,
-- public.user_reward_balances, public.users and public.award_game_stars the site
-- already uses.

-- A member's place: every stage they cleared, the highest of them, the stage that
-- opens next, and how many stages have gone by since the last ad.
create or replace function public.secret_word_progress_for(p_actor_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_actor_uid, '')), '');
  v_cleared jsonb := '[]'::jsonb;
  v_highest integer := 0;
  v_since_ad integer := 0;
  v_last_ad integer := 0;
  v_stars integer := 0;
begin
  if v_user is null or length(v_user) > 128 then
    raise exception 'actor_required';
  end if;

  select coalesce(
           jsonb_agg(
             jsonb_build_object('stage', c.stage, 'stars', c.stars, 'cleared_at', c.cleared_at)
             order by c.stage
           ),
           '[]'::jsonb
         ),
         coalesce(max(c.stage), 0)
    into v_cleared, v_highest
  from public.secret_word_stage_clears c
  where c.user_id = v_user;

  select coalesce(last_ad_stage, 0) into v_last_ad
  from public.secret_word_ad_state where user_id = v_user;

  select count(*) into v_since_ad
  from public.secret_word_stage_clears
  where user_id = v_user and stage > coalesce(v_last_ad, 0);

  select coalesce(stars, 0) into v_stars
  from public.user_reward_balances where user_id = v_user;

  return jsonb_build_object(
    'cleared', v_cleared,
    'highest_cleared', v_highest,
    'next_stage', least(v_highest + 1, 30),
    'stages_since_ad', v_since_ad,
    'total_stars', coalesce(v_stars, 0)
  );
end;
$$;

-- One cleared stage: refused unless it is the stage that was open, recorded once,
-- and paid once. The stars are worked out here from the two counts the game
-- sends, never taken from the caller.
create or replace function public.secret_word_clear_stage_for(
  p_actor_uid text,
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
  v_user text := nullif(btrim(coalesce(p_actor_uid, '')), '');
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
  if v_user is null or length(v_user) > 128 then
    return jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  end if;
  if p_stage is null or p_stage < 1 or p_stage > 30 then
    return jsonb_build_object('ok', false, 'reason', 'unknown_stage');
  end if;

  select coalesce(max(stage), 0) into v_highest
  from public.secret_word_stage_clears where user_id = v_user;

  -- The lock lives here: only the stage after the highest cleared one is open.
  if p_stage > v_highest + 1 then
    return jsonb_build_object('ok', false, 'reason', 'locked', 'progress', public.secret_word_progress_for(v_user));
  end if;

  select exists(
    select 1 from public.secret_word_stage_clears where user_id = v_user and stage = p_stage
  ) into v_already;

  if not v_already then
    v_score := greatest(0, least(coalesce(p_score, 0), 1000000));

    -- Three stars for a clean solve, two with one hint or one wrong password, one
    -- with more. The counts are the game's, the rule is this function's.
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
    'progress', public.secret_word_progress_for(v_user)
  );
end;
$$;

-- The ad played, so the countdown starts again from here. It carries no reward:
-- an ad only paces the ladder.
create or replace function public.secret_word_ack_ad_for(p_actor_uid text, p_stage integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_actor_uid, '')), '');
  v_stage integer := greatest(0, least(30, coalesce(p_stage, 0)));
begin
  if v_user is null or length(v_user) > 128 then
    raise exception 'actor_required';
  end if;

  insert into public.secret_word_ad_state (user_id, last_ad_stage)
  values (v_user, v_stage)
  on conflict (user_id) do update set
    last_ad_stage = greatest(public.secret_word_ad_state.last_ad_stage, excluded.last_ad_stage),
    updated_at = now();

  return public.secret_word_progress_for(v_user);
end;
$$;

-- The site's own entry points, unchanged in name, arguments and grants: they now
-- pass the signed-in member to the bodies above.
create or replace function public.secret_word_progress()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  return public.secret_word_progress_for(auth.uid()::text);
end;
$$;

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
begin
  return public.secret_word_clear_stage_for(auth.uid()::text, p_stage, p_score, p_hints, p_wrong);
end;
$$;

create or replace function public.secret_word_ack_ad(p_stage integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.secret_word_ack_ad_for(auth.uid()::text, p_stage);
end;
$$;

-- ---------------------------------------------------------------- the store
--
-- The site's store is a table, public.reward_store_items, plus one purchase
-- function that reads auth.uid(). The app has no PostgREST session, so it reads
-- the shelf and buys through the session function, which passes the member in.
-- No new table: the app shows exactly the rows the site shows, and a purchase
-- writes the same inventory row the site writes.

create or replace function public.store_items_for(p_actor_uid text)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.sort_order, t.id), '[]'::jsonb)
  from (
    select i.id,
           i.item_type,
           i.name,
           i.name_ar,
           i.description,
           i.description_ar,
           i.price_points,
           i.price_coins,
           i.price_egp,
           i.min_plan,
           i.is_featured,
           i.image_url,
           i.css_class,
           i.sort_order,
           exists (
             select 1 from public.reward_inventory v
             where v.user_id = p_actor_uid and v.item_id = i.id
           ) as owned
    from public.reward_store_items i
    where i.is_active
  ) t;
$$;

-- Buying is the site's own function, called with the member in the request
-- claims for this transaction only. That way the app and the site cannot drift:
-- one body decides what a purchase costs, what it writes, and what it refuses.
create or replace function public.purchase_reward_item_for(p_actor_uid text, p_item_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;
  if p_item_id is null or p_item_id = '' then
    raise exception 'Invalid item';
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.purchase_reward_item(p_item_id);
end;
$$;

-- ------------------------------------------------------------- the quizzes
--
-- Deleting a quiz is the site's own function, delete_owned_quiz, which deletes
-- only where creator_id is the caller. The app has no PostgREST session, so the
-- member is put in the request claims for this transaction and the site's body
-- does the rest: same ownership check, same notification cleanup.

create or replace function public.delete_owned_quiz_for(p_actor_uid text, p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;
  if p_quiz_id is null or p_quiz_id = '' then
    raise exception 'Invalid quiz';
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.delete_owned_quiz(p_quiz_id);
end;
$$;

-- The _for functions are the session function's alone. They take the member as an
-- argument, so no browser and no anon key may reach them.
revoke all on function public.secret_word_progress_for(text) from public, anon, authenticated;
revoke all on function public.secret_word_clear_stage_for(text, integer, integer, integer, integer) from public, anon, authenticated;
revoke all on function public.secret_word_ack_ad_for(text, integer) from public, anon, authenticated;
revoke all on function public.store_items_for(text) from public, anon, authenticated;
revoke all on function public.purchase_reward_item_for(text, text) from public, anon, authenticated;
revoke all on function public.delete_owned_quiz_for(text, text) from public, anon, authenticated;
grant execute on function public.secret_word_progress_for(text) to service_role;
grant execute on function public.secret_word_clear_stage_for(text, integer, integer, integer, integer) to service_role;
grant execute on function public.secret_word_ack_ad_for(text, integer) to service_role;
grant execute on function public.store_items_for(text) to service_role;
grant execute on function public.purchase_reward_item_for(text, text) to service_role;
grant execute on function public.delete_owned_quiz_for(text, text) to service_role;

-- The site's wrappers keep exactly the grants they had.
revoke all on function public.secret_word_progress() from public, anon;
revoke all on function public.secret_word_clear_stage(integer, integer, integer, integer) from public, anon;
revoke all on function public.secret_word_ack_ad(integer) from public, anon;
grant execute on function public.secret_word_progress() to authenticated;
grant execute on function public.secret_word_clear_stage(integer, integer, integer, integer) to authenticated;
grant execute on function public.secret_word_ack_ad(integer) to authenticated;

notify pgrst, 'reload schema';
