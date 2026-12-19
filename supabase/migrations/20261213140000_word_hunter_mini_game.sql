-- «صيّاد الكلمات» (word_hunter) تنضم إلى ألعاب العملات والخبرة.
--
-- تنبيه التطبيق اليدوي: ملفات supabase/migrations لا تُطبق تلقائياً عند النشر.
-- على يوسف فتح Supabase Dashboard ثم SQL Editor ولصق هذا الملف كاملاً وتشغيله
-- مرة واحدة. حتى يُطبق، العميل يفشل بهدوء: اللعبة تعمل والنجوم تصل، وتظهر
-- ملاحظة أن مكافأة العملات لسه بتتجهز بدل أي انهيار.
--
-- التغيير الوحيد هو إضافة 'word_hunter' بسقف 3 محاولات يومياً مثل باقي ألعاب
-- النقاط: توسيع قيد CHECK على mini_game_plays، وإعادة تعريف الدوال الخمس
-- التي تعرف قائمة الألعاب بنفس أجسامها الحالية حرفياً. التشغيل مرتين آمن.

-- توسيع قيد الألعاب المسموحة: حذف القيد القديم وإعادته مضافاً إليه word_hunter.
-- اسم القيد الافتراضي من إنشاء الجدول في 20261209220000.
alter table public.mini_game_plays
  drop constraint if exists mini_game_plays_game_id_check;
alter table public.mini_game_plays
  add constraint mini_game_plays_game_id_check
  check (game_id in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter'));

create or replace function public.mini_game_plays_prepare()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  caps jsonb := '{"secret_word": 3, "cosmic_match": 3, "spin_wheel": 1, "word_hunter": 3}'::jsonb;
  cap integer;
  used integer;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if auth.uid() is not null and new.user_id <> auth.uid() then
    raise exception 'mini_game_plays: row belongs to another user' using errcode = '42501';
  end if;

  cap := coalesce((caps ->> new.game_id)::integer, 3);
  used := (
    select count(*) from public.mini_game_plays p
    where p.user_id = new.user_id and p.game_id = new.game_id and p.played_on = today
  );
  if used >= cap then
    raise exception 'mini_game_plays: daily limit reached for %', new.game_id using errcode = 'P0001';
  end if;

  new.played_on := today;
  new.score := greatest(0, least(coalesce(new.score, 0), 1600));
  new.reward_coins := greatest(10, floor(new.score * 0.25)::integer);
  new.reward_xp := greatest(15, floor(new.score * 0.4)::integer);
  new.created_at := now();
  return new;
end;
$$;
create or replace function public.get_mini_game_allowances()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caps jsonb := '{"secret_word": 3, "cosmic_match": 3, "spin_wheel": 1, "word_hunter": 3}'::jsonb;
  today date := (now() at time zone 'Africa/Cairo')::date;
  uid uuid := auth.uid();
  result jsonb := '{}'::jsonb;
  gid text;
  cap integer;
  used integer;
begin
  if uid is null then
    return null;
  end if;
  for gid, cap in select key, (value)::integer from jsonb_each_text(caps) loop
    used := (
      select count(*) from public.mini_game_plays p
      where p.user_id = uid and p.game_id = gid and p.played_on = today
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

revoke all on function public.get_mini_game_allowances() from public;
grant execute on function public.get_mini_game_allowances() to authenticated;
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
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter') then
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
create or replace function public.mobile_mini_game_allowances(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  caps jsonb := '{"secret_word": 3, "cosmic_match": 3, "spin_wheel": 1, "word_hunter": 3}'::jsonb;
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
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter') then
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

notify pgrst, 'reload schema';
