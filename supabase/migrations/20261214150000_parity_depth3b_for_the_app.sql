-- Parity Depth-3B for the app: actor wrappers around the web's auth.uid()
-- functions, so the mobile Edge function (service role, uid resolved from
-- the verified Firebase token) runs the same bodies the web runs.
--
-- What is wrapped, and why each body is copied rather than called:
--   * app guide progress/mark (user_app_guide, 20261209190000)
--   * daily brain challenge get/submit (brain_challenge_daily_claims era)
--   * learning streak status + daily check-in (user_streaks)
--   * motivation status, composed from the same tables the web's
--     get_motivation_status reads, with happy hour as the boolean the
--     deployed is_happy_hour() now returns (20261014111500) plus the
--     happy_hour_config window/multiplier when that row exists
--   * referral attach: the web has no referral UI and its two RPCs are
--     dead (add_referral pays into user_balances, claim_referral_reward
--     reads referrals.referred_id / users.id — none of those exist).
--     attach_referral_for is the one honest contract: a member attaches
--     the code of whoever invited them, once, never themselves, at most
--     5 attaches credited to one referrer per month (the old cap), and
--     both sides are paid 50 points through grant_reward_points (the
--     ledger the rewards screens actually read), idempotent per pair.
--   * season enroll (seasons/season_members; the learning-season reward
--     claim already has its own wrapper from the classroom pack)
--
-- Every wrapper is service-role only: revoke from public/anon/authenticated.
-- The Edge function is the only caller and it passes the verified uid.
-- Nothing existing is dropped or altered. The one index (case-insensitive
-- custom_id uniqueness) is created only when no duplicates block it.

-- ---------------------------------------------------------------------------
-- App guide (robot tour progress), per actor
-- ---------------------------------------------------------------------------

create or replace function public.get_app_guide_progress_for(p_actor_uid text)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select jsonb_build_object('intro_tabs', intro_tabs, 'told_updates', told_updates)
     from public.user_app_guide where user_id = p_actor_uid),
    jsonb_build_object('intro_tabs', '[]'::jsonb, 'told_updates', '[]'::jsonb)
  );
$$;

create or replace function public.mark_app_guide_shown_for(
  p_actor_uid text,
  p_tab text default null,
  p_update_ids text[] default '{}'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_tab text := left(nullif(btrim(coalesce(p_tab, '')), ''), 80);
  v_ids text[];
  v_row public.user_app_guide;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;

  select coalesce(array_agg(distinct left(btrim(x), 80)), '{}')
    into v_ids
  from (select unnest(coalesce(p_update_ids, '{}')) as x limit 50) s
  where btrim(x) <> '';

  insert into public.user_app_guide (user_id, intro_tabs, told_updates)
  values (p_actor_uid, case when v_tab is null then '{}' else array[v_tab] end, v_ids)
  on conflict (user_id) do update set
    intro_tabs = (
      select coalesce(array_agg(distinct t), '{}')
      from unnest(public.user_app_guide.intro_tabs || excluded.intro_tabs) t
    ),
    told_updates = (
      select coalesce(array_agg(distinct t), '{}')
      from unnest(public.user_app_guide.told_updates || excluded.told_updates) t
    ),
    updated_at = now()
  returning * into v_row;

  return jsonb_build_object('intro_tabs', v_row.intro_tabs, 'told_updates', v_row.told_updates);
end;
$$;

-- ---------------------------------------------------------------------------
-- Daily brain challenge, per actor (same 8 questions, same one-attempt rule,
-- same 20 points through grant_reward_points as submit_brain_challenge)
-- ---------------------------------------------------------------------------

create or replace function public.get_daily_brain_challenge_for(p_actor_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_questions text[] := array[
    'ما هو الجذر التربيعي لـ 144؟', 'كم عدد أضلاع المثلث؟', 'ما هو ناتج 7 × 8؟',
    'ما هو اللون الناتج من مزج الأحمر والأزرق؟', 'كم ساعة في اليوم؟', 'ما هو عكس كلمة سريع؟',
    'كم صفر في المليون؟', 'ما هو الحيوان الوطني لمصر؟'
  ];
  v_q_idx integer := mod(extract(doy from now())::integer - 1, 8) + 1;
  v_attempted boolean := false;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;

  select exists (
    select 1 from public.brain_challenge_daily_claims
    where user_id = p_actor_uid and challenge_date = v_today
  ) into v_attempted;

  return jsonb_build_object(
    'challenge_date', v_today,
    'question', v_questions[v_q_idx],
    'attempts_today', case when v_attempted then 1 else 0 end,
    'attempts_remaining', case when v_attempted then 0 else 1 end,
    'attempted', v_attempted
  );
end;
$$;

create or replace function public.submit_brain_challenge_for(p_actor_uid text, p_answer text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_correct_answer text;
  v_question text;
  v_is_correct boolean;
  v_points integer := 0;
  v_questions text[] := array[
    'ما هو الجذر التربيعي لـ 144؟', 'كم عدد أضلاع المثلث؟', 'ما هو ناتج 7 × 8؟',
    'ما هو اللون الناتج من مزج الأحمر والأزرق؟', 'كم ساعة في اليوم؟', 'ما هو عكس كلمة سريع؟',
    'كم صفر في المليون؟', 'ما هو الحيوان الوطني لمصر؟'
  ];
  v_answers text[] := array['12', '3', '56', 'أرجواني', '24', 'بطيء', '6', 'النسر'];
  v_q_idx integer := mod(extract(doy from now())::integer - 1, 8) + 1;
  v_reward jsonb;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  if p_answer is null or length(trim(p_answer)) = 0 or length(p_answer) > 300 then
    raise exception 'Invalid answer';
  end if;

  insert into public.brain_challenge_daily_claims (user_id, challenge_date)
  values (p_actor_uid, v_today)
  on conflict (user_id, challenge_date) do nothing;

  if not found then
    return jsonb_build_object(
      'success', false,
      'reason', 'already_attempted',
      'attempted', true,
      'attempts_remaining', 0
    );
  end if;

  v_question := v_questions[v_q_idx];
  v_correct_answer := v_answers[v_q_idx];
  v_is_correct := lower(trim(p_answer)) = lower(trim(v_correct_answer));
  if v_is_correct then v_points := 20; end if;

  insert into public.brain_challenge_attempts (
    id, user_id, challenge_date, question_text, answer_submitted,
    is_correct, points_earned, attempt_order
  ) values (
    gen_random_uuid()::text, p_actor_uid, v_today, v_question, trim(p_answer),
    v_is_correct, v_points, 1
  );

  if v_is_correct then
    v_reward := public.grant_reward_points(
      p_actor_uid, v_points, 'brain_challenge', 'brain_challenge:' || v_today,
      v_today, jsonb_build_object('question', v_question)
    );
  else
    v_reward := jsonb_build_object(
      'points_awarded', 0,
      'total_points', (select points from public.user_reward_balances where user_id = p_actor_uid)
    );
  end if;

  return jsonb_build_object(
    'success', true,
    'is_correct', v_is_correct,
    'points', coalesce((v_reward->>'points_awarded')::integer, 0),
    'total_points', coalesce((v_reward->>'total_points')::integer, 0),
    'attempted', true,
    'attempts_remaining', 0,
    'reason', case when v_is_correct then null else 'incorrect' end
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Learning streak, per actor (same rules as update_daily_streak /
-- get_learning_streak_status: protection days, weekly protection earn,
-- 5/20/50/100/200 point ladder through grant_reward_points)
-- ---------------------------------------------------------------------------

create or replace function public.get_learning_streak_status_for(p_actor_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_streak public.user_streaks%rowtype;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;

  select * into v_streak
  from public.user_streaks
  where user_id = p_actor_uid;

  if not found then
    return jsonb_build_object(
      'current_streak', 0,
      'longest_streak', 0,
      'protection_days', 1,
      'checked_in_today', false
    );
  end if;

  return jsonb_build_object(
    'current_streak', v_streak.current_streak,
    'longest_streak', v_streak.longest_streak,
    'protection_days', v_streak.protection_days,
    'checked_in_today', nullif(v_streak.last_login_date, '')::date = current_date,
    'last_login_date', v_streak.last_login_date,
    'last_protection_earned_at', v_streak.last_protection_earned_at,
    'last_protection_used_for', v_streak.last_protection_used_for
  );
end;
$$;

create or replace function public.update_daily_streak_for(p_actor_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today date := current_date;
  v_last date;
  v_current integer;
  v_longest integer;
  v_protection integer;
  v_points integer;
  v_used_protection boolean := false;
  v_earned_protection boolean := false;
  v_reward jsonb;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;

  insert into public.user_streaks (
    id, user_id, current_streak, longest_streak, last_login_date, streak_points, protection_days
  ) values (
    gen_random_uuid()::text, p_actor_uid, 0, 0, '', 0, 1
  ) on conflict (user_id) do nothing;

  select current_streak, longest_streak, nullif(last_login_date, '')::date, protection_days
    into v_current, v_longest, v_last, v_protection
  from public.user_streaks
  where user_id = p_actor_uid
  for update;

  if v_last = v_today then
    return jsonb_build_object(
      'success', true,
      'already_checked_in', true,
      'streak', v_current,
      'points', 0,
      'protection_days', v_protection
    );
  end if;

  if v_last is null then
    v_current := 1;
    v_longest := greatest(coalesce(v_longest, 0), 1);
  elsif v_last = v_today - 1 then
    v_current := v_current + 1;
  elsif v_last = v_today - 2 and v_protection > 0 then
    v_current := v_current + 1;
    v_protection := v_protection - 1;
    v_used_protection := true;
  else
    v_current := 1;
  end if;

  v_longest := greatest(v_longest, v_current);
  if v_current >= 7 and mod(v_current, 7) = 0 and v_protection < 2 then
    v_protection := v_protection + 1;
    v_earned_protection := true;
  end if;

  v_points := case
    when v_current >= 30 then 200
    when v_current >= 14 then 100
    when v_current >= 7 then 50
    when v_current >= 3 then 20
    else 5
  end;

  update public.user_streaks
  set current_streak = v_current,
      longest_streak = v_longest,
      last_login_date = v_today::text,
      streak_points = streak_points + v_points,
      protection_days = v_protection,
      last_protection_earned_at = case when v_earned_protection then v_today else last_protection_earned_at end,
      last_protection_used_for = case when v_used_protection then v_today - 1 else last_protection_used_for end,
      updated_at = now()
  where user_id = p_actor_uid;

  v_reward := public.grant_reward_points(
    p_actor_uid,
    v_points,
    'daily_streak',
    'daily_streak:' || v_today::text,
    v_today::text,
    jsonb_build_object(
      'streak', v_current,
      'used_protection', v_used_protection,
      'earned_protection', v_earned_protection
    )
  );

  insert into public.user_reward_balances (user_id, points, daily_streak, last_daily_claim, level)
  values (p_actor_uid, 0, v_current, v_today, public.reward_level_for_points(0))
  on conflict (user_id) do update
  set daily_streak = excluded.daily_streak,
      last_daily_claim = excluded.last_daily_claim,
      updated_at = now();

  return jsonb_build_object(
    'success', true,
    'already_checked_in', false,
    'streak', v_current,
    'points', coalesce((v_reward->>'points_awarded')::integer, 0),
    'protection_days', v_protection,
    'used_protection', v_used_protection,
    'earned_protection', v_earned_protection
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Motivation status, per actor. The web's get_motivation_status embeds
-- is_happy_hour() as jsonb; the deployed function returns boolean since
-- 20261014111500, which is why the web falls back to a local status. Here
-- the shape is stated once: happy_hour is an object with the boolean, the
-- configured window and the multiplier (config row when present, else the
-- 18:00-20:00 Cairo window is_happy_hour() itself uses; multiplier 2.0 is
-- the seeded config value and is only reported, never applied here —
-- no payout path in the database reads it today).
-- ---------------------------------------------------------------------------

create or replace function public.get_motivation_status_for(p_actor_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_config record;
  v_has_config boolean := false;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;

  begin
    execute 'select start_hour, end_hour, multiplier, is_active from public.happy_hour_config where id = $1 limit 1'
      into v_config using 'default';
    v_has_config := found;
  exception when undefined_table then
    v_has_config := false;
  end;

  return jsonb_build_object(
    'streak', public.get_learning_streak_status_for(p_actor_uid),
    'brain_challenge', public.get_daily_brain_challenge_for(p_actor_uid),
    'referrals_used', (
      select count(*) from public.referrals
      where referrer_id = p_actor_uid
        and referral_date like substring(v_today from 1 for 7) || '%'
    ),
    'referrals_total', (
      select count(*) from public.referrals where referrer_id = p_actor_uid
    ),
    'referred_by', (
      select referrer_id from public.referrals
      where referred_user_id = p_actor_uid limit 1
    ),
    'happy_hour', jsonb_build_object(
      'is_happy_hour', public.is_happy_hour(),
      'multiplier', case when v_has_config and v_config.is_active then coalesce(v_config.multiplier, 2.0) else 2.0 end,
      'start_hour', case when v_has_config then coalesce(v_config.start_hour, 18) else 18 end,
      'end_hour', case when v_has_config then coalesce(v_config.end_hour, 20) else 20 end,
      'configured', v_has_config and coalesce(v_config.is_active, false)
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Referral attach, per actor. See the header: the web RPCs are dead, this
-- is the contract both sides can rely on. 50 points each side (the amount
-- both dead RPCs named), once per referred member ever (the table's unique
-- referred_user_id), at most 5 credited attaches per referrer per month.
-- ---------------------------------------------------------------------------

create or replace function public.attach_referral_for(p_actor_uid text, p_referrer_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_month_count integer;
  v_reward jsonb;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  if p_referrer_id is null or btrim(p_referrer_id) = '' then
    return jsonb_build_object('success', false, 'reason', 'referrer_not_found');
  end if;
  if p_referrer_id = p_actor_uid then
    return jsonb_build_object('success', false, 'reason', 'self_referral');
  end if;
  if not exists (select 1 from public.users where uid = p_referrer_id) then
    return jsonb_build_object('success', false, 'reason', 'referrer_not_found');
  end if;
  if exists (select 1 from public.referrals where referred_user_id = p_actor_uid) then
    return jsonb_build_object('success', false, 'reason', 'already_referred');
  end if;

  select count(*) into v_month_count
  from public.referrals
  where referrer_id = p_referrer_id
    and referral_date like substring(v_today from 1 for 7) || '%';
  if v_month_count >= 5 then
    return jsonb_build_object('success', false, 'reason', 'monthly_cap');
  end if;

  insert into public.referrals (id, referrer_id, referred_user_id, referral_date, points_awarded, status)
  values (gen_random_uuid()::text, p_referrer_id, p_actor_uid, v_today, 50, 'completed')
  on conflict (referred_user_id) do nothing;
  if not found then
    return jsonb_build_object('success', false, 'reason', 'already_referred');
  end if;

  perform public.grant_reward_points(
    p_referrer_id, 50, 'referral', 'referral:referrer:' || p_actor_uid,
    v_today, jsonb_build_object('referred_user_id', p_actor_uid)
  );
  v_reward := public.grant_reward_points(
    p_actor_uid, 50, 'referral', 'referral:referred:' || p_actor_uid,
    v_today, jsonb_build_object('referrer_id', p_referrer_id)
  );

  return jsonb_build_object(
    'success', true,
    'points', coalesce((v_reward->>'points_awarded')::integer, 50),
    'referrer_points', 50
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Season enroll, per actor (same checks as enroll_in_season, which demands
-- auth.uid() = p_user_id and so cannot run on the service-role path)
-- ---------------------------------------------------------------------------

create or replace function public.enroll_in_season_for(p_actor_uid text, p_season_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_member_id text;
  v_season public.seasons%rowtype;
  v_name text;
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  if p_season_id is null or length(trim(p_season_id)) = 0 then
    raise exception 'Invalid season';
  end if;

  select * into v_season
  from public.seasons
  where id = trim(p_season_id)
  for update;

  if not found then
    raise exception 'Season not found';
  end if;
  if not v_season.is_active then
    raise exception 'Season is not active';
  end if;
  if v_season.max_participants is not null
    and (select count(*) from public.season_members where season_id = v_season.id) >= v_season.max_participants then
    raise exception 'Season is full';
  end if;

  if exists (select 1 from public.season_members where season_id = v_season.id and user_id = p_actor_uid) then
    return jsonb_build_object('enrolled', true, 'already_enrolled', true);
  end if;

  select name into v_name from public.users where uid = p_actor_uid;
  v_member_id := 'sm_' || extract(epoch from now())::bigint || '_' || substr(md5(random()::text), 1, 8);
  insert into public.season_members (id, season_id, user_id, user_name, total_score, quizzes_completed)
  values (v_member_id, v_season.id, p_actor_uid, coalesce(v_name, ''), 0, 0)
  on conflict (season_id, user_id) do nothing;

  return jsonb_build_object('enrolled', true, 'already_enrolled', false);
end;
$$;

-- ---------------------------------------------------------------------------
-- Handle uniqueness, case-insensitively. users.custom_id is already UNIQUE
-- exactly; two handles differing only by case would still both save and
-- then resolve ambiguously. Create the lower() index only when the data
-- allows it — if duplicates exist the owner resolves them first and reruns
-- this block; the Edge check still refuses new collisions meanwhile.
-- ---------------------------------------------------------------------------

do $$
begin
  if exists (
    select 1 from public.users
    where custom_id is not null and btrim(custom_id) <> ''
    group by lower(btrim(custom_id))
    having count(*) > 1
  ) then
    raise notice 'parity_depth3b: case-insensitive custom_id duplicates exist; lower(custom_id) unique index skipped';
  else
    create unique index if not exists idx_users_custom_id_lower_unique
      on public.users (lower(btrim(custom_id)))
      where custom_id is not null and btrim(custom_id) <> '';
  end if;
end;
$$;

-- Service-role only, like every other *_for wrapper.
revoke all on function public.get_app_guide_progress_for(text) from public, anon, authenticated;
revoke all on function public.mark_app_guide_shown_for(text, text, text[]) from public, anon, authenticated;
revoke all on function public.get_daily_brain_challenge_for(text) from public, anon, authenticated;
revoke all on function public.submit_brain_challenge_for(text, text) from public, anon, authenticated;
revoke all on function public.get_learning_streak_status_for(text) from public, anon, authenticated;
revoke all on function public.update_daily_streak_for(text) from public, anon, authenticated;
revoke all on function public.get_motivation_status_for(text) from public, anon, authenticated;
revoke all on function public.attach_referral_for(text, text) from public, anon, authenticated;
revoke all on function public.enroll_in_season_for(text, text) from public, anon, authenticated;

notify pgrst, 'reload schema';
