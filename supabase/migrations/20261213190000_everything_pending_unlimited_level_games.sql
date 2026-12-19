-- كل ما هو معلّق في ملف واحد: ألعاب المستويات مفتوحة اللعب والمكافآت
-- والنجوم طول الوقت، وثلاث ألعاب جديدة تنضم.
--
-- ⚠️ هذا الملف يحل محل ملفين بالكامل:
--   20261213140000_word_hunter_mini_game.sql
--   20261213180000_level_games_unlimited_rewards.sql
-- لا تُطبق أيّاً منهما أبداً. طبّق هذا الملف وحده بدلاً منهما: هو يشمل كل
-- ما كان فيهما (إضافة word_hunter وmissing_letters وsequence_challenge،
-- وفتح العملات والخبرة، وmobile_my_game_progress) ويزيد عليه فتح النجوم،
-- فتطبيق أي ملف قديم بعده يرجع بالحدود اليومية خطوة للوراء.
--
-- تنبيه التطبيق اليدوي: ملفات supabase/migrations لا تُطبق تلقائياً عند النشر.
-- على يوسف فتح Supabase Dashboard ثم SQL Editor ولصق هذا الملف كاملاً وتشغيله
-- مرة واحدة (التشغيل مرتين آمن)، ثم نشر دالة mobile-firebase-session-v2.
-- حتى يُطبق، العميل يفشل بهدوء: الألعاب تعمل، وتظهر ملاحظة أن مكافأة
-- العملات لسه بتتجهز بدل أي انهيار، والنجوم تصل بالحدود القديمة.
--
-- قاعدة يوسف النهائية: ألعاب المستويات الخمس — secret_word وword_hunter
-- وcosmic_match (الذاكرة) وmissing_letters وsequence_challenge — قابلة للعب
-- ومكافآتها كلها مفتوحة طول الوقت: عملات وخبرة ونجوم، من غير أي حد يومي
-- على عدد المحاولات أو على المكافآت، وإعادة لعب نفس المستوى تدفع من جديد.
-- الألعاب ذات الفرصة الواحدة تبقى كما هي بحدودها الحالية: spin_wheel يحتفظ
-- بسقفه (مرة يومياً) هنا، وعجلة الحظ وصندوق الغموض لهما دوالهما وحدودهما
-- الخاصة ولم يُمسّا في هذا الملف.
--
-- ما يتغير هنا فقط:
--   1. قيد CHECK على mini_game_plays يتسع ليشمل word_hunter وmissing_letters
--      وsequence_challenge (المجموعة المغلقة تصبح ست ألعاب).
--   2. mini_game_plays_prepare لا يفرض حداً يومياً إلا على spin_wheel.
--   3. دالتا السماح (get_mini_game_allowances وmobile_mini_game_allowances)
--      ترجعان للألعاب الخمس المفتوحة: unlimited=true وcanPlay=true دائماً،
--      وmaxDailyPlays=-1 وremainingPlays=-1 (قيمة حارسة صريحة تعني «لا حد»،
--      ليست عدد محاولات متبقية يُعرض على اللاعب)، وplaysToday بعدد محاولات
--      اليوم الفعلي لمن يحتاجه. spin_wheel يرجع unlimited=false وسقفه كما هو.
--      الحقول القديمة باقية بأعداد صحيحة، فالعميل القديم (ويب/تطبيق) يقرأ
--      الرد من غير كسر.
--   4. دالتا المطالبة (claim_mini_game_play وmobile_claim_mini_game_play)
--      تقبلان الألعاب الست.
--   5. mobile_my_game_progress(p_user, p_game) جديدة: مرآة my_game_progress
--      للموبايل، للقراءة فقط وبصلاحية service_role وحده.
--   6. النجوم مفتوحة لألعاب المستويات: award_game_stars وmobile_award_game_stars
--      وaward_secret_word_stars وmobile_award_secret_word_stars لم تعد تفرض
--      سقف ٩ نجوم في اليوم ولا عدم تكرار لنفس المستوى في نفس اليوم على
--      ألعاب المستويات الخمس — كل إكمال يدفع نجومه (١ إلى ٣ للمستوى كما هي).
--      أي لعبة أخرى تمر بالدالة العامة تحتفظ بالسقف وعدم التكرار كما كانا.
-- كل ما عدا ذلك كما هو حرفياً: سقف النقاط 1600، العملات max(10, 25%)، الخبرة
-- max(15, 40%)، يوم Africa/Cairo، دفتر المكافآت، والصلاحيات.

-- توسيع قيد الألعاب المسموحة: حذف القيد القديم وإعادته بالمجموعة المغلقة
-- الجديدة. اسم القيد الافتراضي من إنشاء الجدول في 20261209220000.
alter table public.mini_game_plays
  drop constraint if exists mini_game_plays_game_id_check;
alter table public.mini_game_plays
  add constraint mini_game_plays_game_id_check
  check (game_id in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge'));

create or replace function public.mini_game_plays_prepare()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  -- Only the one-shot game keeps a daily cap here. The five level games are
  -- absent on purpose: no cap entry means no cap enforced, ever.
  caps jsonb := '{"spin_wheel": 1}'::jsonb;
  cap integer;
  used integer;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if auth.uid() is not null and new.user_id <> auth.uid() then
    raise exception 'mini_game_plays: row belongs to another user' using errcode = '42501';
  end if;

  if caps ? new.game_id then
    cap := (caps ->> new.game_id)::integer;
    used := (
      select count(*) from public.mini_game_plays p
      where p.user_id = new.user_id and p.game_id = new.game_id and p.played_on = today
    );
    if used >= cap then
      raise exception 'mini_game_plays: daily limit reached for %', new.game_id using errcode = 'P0001';
    end if;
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
  games text[] := array['secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge'];
  today date := (now() at time zone 'Africa/Cairo')::date;
  uid uuid := auth.uid();
  result jsonb := '{}'::jsonb;
  gid text;
  used integer;
begin
  if uid is null then
    return null;
  end if;
  foreach gid in array games loop
    used := (
      select count(*) from public.mini_game_plays p
      where p.user_id = uid and p.game_id = gid and p.played_on = today
    );
    if gid = 'spin_wheel' then
      result := result || jsonb_build_object(
        gid,
        jsonb_build_object(
          'unlimited', false,
          'maxDailyPlays', 1,
          'remainingPlays', greatest(0, 1 - used),
          'playsToday', used,
          'canPlay', used < 1
        )
      );
    else
      -- Level games: play and rewards stay open all day. -1 is the explicit
      -- "no limit" sentinel for the legacy integer fields, never a count of
      -- attempts left to show the player; playsToday carries the real count.
      result := result || jsonb_build_object(
        gid,
        jsonb_build_object(
          'unlimited', true,
          'maxDailyPlays', -1,
          'remainingPlays', -1,
          'playsToday', used,
          'canPlay', true
        )
      );
    end if;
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
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge') then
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
  games text[] := array['secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge'];
  today date := (now() at time zone 'Africa/Cairo')::date;
  result jsonb := '{}'::jsonb;
  gid text;
  used integer;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  foreach gid in array games loop
    used := (
      select count(*) from public.mini_game_plays p
      where p.user_id::text = v_user and p.game_id = gid and p.played_on = today
    );
    if gid = 'spin_wheel' then
      result := result || jsonb_build_object(
        gid,
        jsonb_build_object(
          'unlimited', false,
          'maxDailyPlays', 1,
          'remainingPlays', greatest(0, 1 - used),
          'playsToday', used,
          'canPlay', used < 1
        )
      );
    else
      result := result || jsonb_build_object(
        gid,
        jsonb_build_object(
          'unlimited', true,
          'maxDailyPlays', -1,
          'remainingPlays', -1,
          'playsToday', used,
          'canPlay', true
        )
      );
    end if;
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
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge') then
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

-- تقدم اللعبة للموبايل: نفس جسم my_game_progress (20261211104500) لكن المستخدم
-- يأتي كوسيط لأن جلسة التطبيق Firebase لا تحمل auth.uid() في قاعدة البيانات.
-- للقراءة فقط، ولا يصلها إلا service_role عبر دالة الحافة.
create or replace function public.mobile_my_game_progress(p_user text, p_game text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_game text := nullif(btrim(coalesce(p_game, '')), '');
  v_level integer := 0;
  v_stars integer := 0;
  v_total integer := 0;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if v_game is null or length(v_game) > 40 then
    raise exception 'invalid_game';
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

revoke all on function public.mobile_my_game_progress(text, text) from public, anon, authenticated;
grant execute on function public.mobile_my_game_progress(text, text) to service_role;

notify pgrst, 'reload schema';

-- ============================================================================
-- ٦. النجوم مفتوحة لألعاب المستويات طول الوقت.
--
-- الدوال الأربع كما كانت حرفياً في التحقق والصلاحيات وشكل الرد، عدا:
--   * لا سقف ٩ نجوم في اليوم على ألعاب المستويات الخمس.
--   * مفتاح دفتر المكافآت صار فريداً لكل منح (لاحقة uuid)، فإعادة لعب نفس
--     المستوى في نفس اليوم تدفع نجوماً من جديد بدل أن تكون بلا أثر.
-- أي لعبة خارج الخمس تمر بالدالة العامة تحتفظ بالسقف اليومي وبمفتاح
-- عدم التكرار القديمين كما كانا تماماً. منح المستوى الواحد يبقى من ١ إلى ٣
-- نجوم كما كان — هذا حجم المنح لا حد يومي.
-- ============================================================================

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
  v_unlimited boolean;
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

  v_unlimited := v_game in ('secret_word', 'word_hunter', 'cosmic_match', 'missing_letters', 'sequence_challenge');

  if v_unlimited then
    -- Unique per award: replaying the same level pays again, all day.
    v_key := 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text
      || ':' || gen_random_uuid()::text;
  else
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

  -- كلمة السر لعبة مستويات: لا سقف يومي، وكل إكمال يدفع ولو تكرر المستوى.
  v_key := 'secret-word:' || v_user || ':' || v_today || ':' || p_level::text
    || ':' || gen_random_uuid()::text;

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

revoke all on function public.award_secret_word_stars(integer, integer) from public, anon;
grant execute on function public.award_secret_word_stars(integer, integer) to authenticated;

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
  v_unlimited boolean;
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

  v_unlimited := v_game in ('secret_word', 'word_hunter', 'cosmic_match', 'missing_letters', 'sequence_challenge');

  if v_unlimited then
    v_key := 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text
      || ':' || gen_random_uuid()::text;
  else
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

  v_key := 'secret-word:' || v_user || ':' || v_today || ':' || p_level::text
    || ':' || gen_random_uuid()::text;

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
