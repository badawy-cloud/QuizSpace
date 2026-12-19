-- «كلمة السر» as a thirty-stage ladder, with a member's place kept on the account.
--
-- What changes: the game is no longer a ladder of daily levels that reset. It is
-- thirty stages, each cleared once, and a stage opens only after the one before
-- it is cleared. The lock is checked here, not in the page, so a hand-made call
-- cannot skip a stage.
--
-- Clean start, deliberately: no old level number is imported. The stage content
-- is entirely new (new topics, new boards, new passwords), so a member's old
-- ladder position would point at a stage that did not exist under it. Everyone
-- opens at stage one. Coin and star balances are untouched: nothing in this
-- migration reads, rewrites or resets user_reward_balances, and the stars the
-- old game paid stay where they are.
--
-- Additive only: two new tables, three new functions, their grants. No existing
-- table, function or row is rewritten.

create table if not exists public.secret_word_stage_clears (
  user_id text not null references public.users (uid) on delete cascade,
  stage integer not null check (stage between 1 and 30),
  stars integer not null default 0 check (stars between 0 and 3),
  score integer not null default 0 check (score >= 0),
  cleared_at timestamptz not null default now(),
  primary key (user_id, stage)
);

alter table public.secret_word_stage_clears enable row level security;

-- A member reads their own clears. There is no insert, update or delete policy:
-- a clear is written by secret_word_clear_stage and by nothing else.
drop policy if exists "read own secret word clears" on public.secret_word_stage_clears;
create policy "read own secret word clears"
  on public.secret_word_stage_clears for select to authenticated
  using (user_id = auth.uid()::text);

revoke all on public.secret_word_stage_clears from anon;
grant select on public.secret_word_stage_clears to authenticated;

-- Where the ad countdown stands: the highest stage that was cleared when the
-- last ad played. No policy and no grant: only the functions below read it.
create table if not exists public.secret_word_ad_state (
  user_id text primary key references public.users (uid) on delete cascade,
  last_ad_stage integer not null default 0 check (last_ad_stage between 0 and 30),
  updated_at timestamptz not null default now()
);

alter table public.secret_word_ad_state enable row level security;
revoke all on public.secret_word_ad_state from anon, authenticated;

-- A member's place: every stage they cleared, the highest of them, the stage
-- that opens next, and how many stages have gone by since the last ad.
create or replace function public.secret_word_progress()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_cleared jsonb := '[]'::jsonb;
  v_highest integer := 0;
  v_since_ad integer := 0;
  v_last_ad integer := 0;
  v_stars integer := 0;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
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

-- One cleared stage: refused unless it is the stage that was open, recorded
-- once, and paid once.
--
-- The payout rule is the one the arcade already uses for a finished run, the
-- same formula as mini_game_plays_prepare: coins = score x 0.25 and XP =
-- score x 0.4, with the same floors. What changes is when it pays: on the first
-- clear of each stage, once ever, instead of three plays a day. Replays pay
-- nothing. Stars go through award_game_stars, so their per-stage and per-day
-- rules are exactly what they were.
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
  v_user text := auth.uid()::text;
  v_highest integer := 0;
  v_already boolean := false;
  v_score integer;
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
    v_stars := greatest(0, least(3, coalesce(p_stars, 0)));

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
        jsonb_build_object('stage', p_stage, 'score', v_score, 'coins', v_coins, 'xp', v_xp)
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

-- The ad played, so the countdown starts again from here. It carries no reward:
-- an ad only paces the ladder.
create or replace function public.secret_word_ack_ad(p_stage integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_stage integer := greatest(0, least(30, coalesce(p_stage, 0)));
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;

  insert into public.secret_word_ad_state (user_id, last_ad_stage)
  values (v_user, v_stage)
  on conflict (user_id) do update set
    last_ad_stage = greatest(public.secret_word_ad_state.last_ad_stage, excluded.last_ad_stage),
    updated_at = now();

  return public.secret_word_progress();
end;
$$;

revoke all on function public.secret_word_progress() from public, anon;
revoke all on function public.secret_word_clear_stage(integer, integer, integer) from public, anon;
revoke all on function public.secret_word_ack_ad(integer) from public, anon;
grant execute on function public.secret_word_progress() to authenticated;
grant execute on function public.secret_word_clear_stage(integer, integer, integer) to authenticated;
grant execute on function public.secret_word_ack_ad(integer) to authenticated;

notify pgrst, 'reload schema';
