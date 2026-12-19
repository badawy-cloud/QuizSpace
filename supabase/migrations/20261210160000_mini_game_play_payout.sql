-- A mini-game play pays into the balance, once.
--
-- The play row already existed: public.mini_game_plays decides the day, the
-- daily limit and the reward from the score. What was missing was the payout.
-- reward_coins and reward_xp were written on the row and never added to
-- anything, so the coins and XP the game showed after a run were the page's own
-- arithmetic and were gone on the next reload (and never reached a second
-- device).
--
-- Now the same insert that records the play pays it: coins into
-- user_reward_balances.coins, XP into users.xp, and one ledger entry per play
-- row keyed on the row's own id, so a row can never pay twice. The amounts are
-- the ones the existing trigger already computed; the rule does not change.
--
-- A game play also rolls up into one notification per player per Cairo day
-- instead of one push per play, the way quiz completions already do.
--
-- Additive only: two new functions for the app's service-role path, one trigger
-- and its function, one rewritten notification function (same body plus the
-- games branch). No row is rewritten.

create or replace function public.mini_game_plays_credit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid text := new.user_id::text;
  v_key text;
  v_rows integer := 0;
begin
  if coalesce(new.reward_coins, 0) <= 0 and coalesce(new.reward_xp, 0) <= 0 then
    return new;
  end if;

  v_key := 'mini-game:' || new.id::text;

  insert into public.reward_points_ledger (user_id, points, coins, event_type, event_key, reference_id, metadata)
  values (
    v_uid,
    0,
    greatest(0, coalesce(new.reward_coins, 0)),
    'mini_game_play',
    v_key,
    new.game_id,
    jsonb_build_object(
      'game', new.game_id,
      'score', new.score,
      'coins', coalesce(new.reward_coins, 0),
      'xp', coalesce(new.reward_xp, 0),
      'played_on', new.played_on
    )
  )
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    return new;
  end if;

  insert into public.user_reward_balances (user_id, points, coins, level)
  values (v_uid, 0, greatest(0, coalesce(new.reward_coins, 0)), 1)
  on conflict (user_id) do update set
    coins = public.user_reward_balances.coins + greatest(0, coalesce(new.reward_coins, 0)),
    updated_at = now();

  if coalesce(new.reward_xp, 0) > 0 then
    -- users.xp is guarded: only a progression-enabled transaction may move it.
    perform set_config('app.allow_progression_update', 'on', true);
    update public.users
       set xp = coalesce(xp, 0) + new.reward_xp,
           updated_at = now()
     where uid::text = v_uid;
    perform set_config('app.allow_progression_update', 'off', true);
  end if;

  return new;
end;
$$;

drop trigger if exists mini_game_plays_credit on public.mini_game_plays;
create trigger mini_game_plays_credit
  after insert on public.mini_game_plays
  for each row execute function public.mini_game_plays_credit();

-- The one call a game makes when a run ends: it records the score and gets back
-- what the play paid and what the balance is now. The score is the only thing
-- the caller sends; the day, the limit, the reward and the payout are the
-- database's.
create or replace function public.claim_mini_game_play(p_game text, p_score integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_play public.mini_game_plays%rowtype;
  v_after record;
  v_xp integer;
begin
  if v_user is null or v_user = '' then
    return jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  end if;
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel') then
    return jsonb_build_object('ok', false, 'reason', 'unknown_game');
  end if;

  begin
    insert into public.mini_game_plays (user_id, game_id, score)
    values (v_user::uuid, p_game, coalesce(p_score, 0))
    returning * into v_play;
  exception when others then
    if sqlerrm like '%daily limit reached%' then
      return jsonb_build_object(
        'ok', false,
        'reason', 'daily_limit',
        'allowance', public.get_mini_game_allowances() -> p_game
      );
    end if;
    raise;
  end;

  select coins, points, level into v_after
  from public.user_reward_balances where user_id = v_user;
  select coalesce(xp, 0) into v_xp from public.users where uid::text = v_user;

  return jsonb_build_object(
    'ok', true,
    'play_id', v_play.id,
    'game', v_play.game_id,
    'score', v_play.score,
    'played_on', v_play.played_on,
    'coins_awarded', v_play.reward_coins,
    'xp_awarded', v_play.reward_xp,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'xp', coalesce(v_xp, 0),
    'allowance', public.get_mini_game_allowances() -> p_game
  );
end;
$$;

revoke all on function public.claim_mini_game_play(text, integer) from public, anon;
grant execute on function public.claim_mini_game_play(text, integer) to authenticated;

-- The app's path: it signs in with a Firebase identity that the session edge
-- function resolves to a user id itself, so auth.uid() is not the player there.
-- Same caps, same reward rule, same rows; the player is passed in and only the
-- service role may call these.
create or replace function public.mobile_mini_game_allowances(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  caps jsonb := '{"secret_word": 3, "cosmic_match": 3, "spin_wheel": 1}'::jsonb;
  today date := (now() at time zone 'Africa/Cairo')::date;
  result jsonb := '{}'::jsonb;
  gid text;
  cap integer;
  used integer;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  for gid, cap in select key, (value)::integer from jsonb_each_text(caps) loop
    used := (
      select count(*) from public.mini_game_plays p
      where p.user_id::text = v_user and p.game_id = gid and p.played_on = today
    );
    result := result || jsonb_build_object(
      gid,
      jsonb_build_object(
        'maxDailyPlays', cap,
        'remainingPlays', greatest(0, cap - used),
        'canPlay', used < cap
      )
    );
  end loop;
  return result;
end;
$$;

create or replace function public.mobile_claim_mini_game_play(p_user text, p_game text, p_score integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_play public.mini_game_plays%rowtype;
  v_after record;
  v_xp integer;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel') then
    raise exception 'unknown_game';
  end if;

  begin
    insert into public.mini_game_plays (user_id, game_id, score)
    values (v_user::uuid, p_game, coalesce(p_score, 0))
    returning * into v_play;
  exception when others then
    if sqlerrm like '%daily limit reached%' then
      return jsonb_build_object(
        'ok', false,
        'reason', 'daily_limit',
        'allowance', public.mobile_mini_game_allowances(v_user) -> p_game
      );
    end if;
    raise;
  end;

  select coins, points, level into v_after
  from public.user_reward_balances where user_id = v_user;
  select coalesce(xp, 0) into v_xp from public.users where uid::text = v_user;

  return jsonb_build_object(
    'ok', true,
    'play_id', v_play.id,
    'game', v_play.game_id,
    'score', v_play.score,
    'played_on', v_play.played_on,
    'coins_awarded', v_play.reward_coins,
    'xp_awarded', v_play.reward_xp,
    'coins', coalesce(v_after.coins, 0),
    'points', coalesce(v_after.points, 0),
    'level', coalesce(v_after.level, 1),
    'xp', coalesce(v_xp, 0),
    'allowance', public.mobile_mini_game_allowances(v_user) -> p_game
  );
end;
$$;

revoke all on function public.mobile_mini_game_allowances(text) from public, anon, authenticated;
revoke all on function public.mobile_claim_mini_game_play(text, text, integer) from public, anon, authenticated;
grant execute on function public.mobile_mini_game_allowances(text) to service_role;
grant execute on function public.mobile_claim_mini_game_play(text, text, integer) to service_role;

-- One games notification per player per Cairo day, carrying the day's coins, in
-- place of one push per play. Everything else in this function is unchanged.
create or replace function public.trg_notify_rewards_ledger()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  j jsonb := to_jsonb(new);
  v_points int := coalesce(nullif(j->>'points', '')::int, 0);
  v_coins int := coalesce(nullif(j->>'coins', '')::int, 0);
  v_type text := coalesce(j->>'event_type', '');
  v_quiz text := nullif(j->'metadata'->>'quiz_id', '');
  v_title text;
  v_body text;
  v_points_total int;
  v_coins_total int;
  v_attempts int;
  v_key text;
begin
  if v_points <= 0 and v_coins <= 0 then return new; end if;

  if v_type = 'mini_game_play' then
    select coalesce(sum(l.coins), 0), count(*)
      into v_coins_total, v_attempts
      from public.reward_points_ledger l
     where l.user_id = new.user_id
       and l.event_type = 'mini_game_play'
       and (l.created_at at time zone 'Africa/Cairo')::date = (new.created_at at time zone 'Africa/Cairo')::date;

    v_key := 'reward:mini_game:' || new.user_id::text || ':' ||
             to_char(new.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD');
    v_title := '🎮 مكافأة ألعاب';
    v_body := 'حصلت على ' || v_coins_total::text || ' عملة من ألعاب النهاردة';

    insert into public.notifications (user_id, type, title, body, sender_name, link, is_read, created_at, agg_key)
    values (new.user_id::text, 'reward', v_title, v_body, 'QuizSpace', '/#/rewards', false, new.created_at, v_key)
    on conflict (agg_key) do update
      set body = excluded.body,
          created_at = excluded.created_at,
          is_read = false;
    return new;
  end if;

  if v_type = 'quiz_completion' and v_quiz is not null then
    select coalesce(sum(l.points), 0), coalesce(sum(l.coins), 0), count(*)
      into v_points_total, v_coins_total, v_attempts
      from public.reward_points_ledger l
     where l.user_id = new.user_id
       and l.event_type = 'quiz_completion'
       and l.metadata->>'quiz_id' = v_quiz
       and (l.created_at at time zone 'Africa/Cairo')::date = (new.created_at at time zone 'Africa/Cairo')::date;

    v_key := 'reward:quiz:' || new.user_id::text || ':' || v_quiz || ':' ||
             to_char(new.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD');
    v_title := '✨ تمت إضافة رصيد لحسابك';
    v_body := public.reward_points_body(v_points_total, v_coins_total, v_attempts);

    insert into public.notifications (user_id, type, title, body, sender_name, link, is_read, created_at, agg_key)
    values (new.user_id::text, 'reward', v_title, v_body, 'QuizSpace', '/#/rewards', false, new.created_at, v_key)
    on conflict (agg_key) do update
      set body = excluded.body,
          created_at = excluded.created_at,
          is_read = false;
    return new;
  end if;

  v_title := case when v_type = 'lucky_spin' then '🎡 فزت في عجلة الحظ!' else '✨ تمت إضافة رصيد لحسابك' end;
  v_body := 'حصلت على ' ||
    case when v_points > 0 then v_points::text || ' نقطة' else '' end ||
    case when v_points > 0 and v_coins > 0 then ' و ' else '' end ||
    case when v_coins > 0 then v_coins::text || ' عملة' else '' end;
  perform public.push_emit_notification(new.user_id::text, 'reward', v_title, v_body, '/#/rewards');
  return new;
end;
$function$;

notify pgrst, 'reload schema';
