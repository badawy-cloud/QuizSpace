-- نجوم الألعاب: مفتاح عدم تكرار (idempotency) لكل منح، ويب وتطبيق.
--
-- المشكلة: منح النجوم ما كانش ليه مفتاح من العميل، والسيرفر بيولد مفتاح
-- عشوائي لكل نداء (من ساعة ما اتشال السقف اليومي في 20261231220000 بقى كل
-- إكمال يدفع، إعادة اللعب included). لو الرد ضاع بعد ما السيرفر دفع، إعادة
-- الإرسال من الطابور أو مزامنة الخلفية تدفع نفس الإكمال مرتين.
-- دلوقتي العميل بيولد مفتاح لكل منح قبل أول إرسال، وكل إعادة بتقدم نفس
-- المفتاح، والسيرفر يرد بنتيجة المنح الأصلية (duplicate=true) من غير دفع
-- تاني، اعتماداً على قيد الدفتر الفريد (user_id, event_key).
--
-- ما يتغير هنا فقط:
--   1. award_game_stars وmobile_award_game_stars وaward_secret_word_stars
--      وmobile_award_secret_word_stars تقبل p_client_event_key اختيارياً
--      (افتراضي null، فالعميل القديم شغال زي ما هو بمفتاح عشوائي).
--   2. secret_word_clear_stage وsecret_word_clear_stage_for تقبلان نفس
--      المفتاح: إعادة إرسال نفس الإكمال ترجع نتيجته الأصلية (عملات وخبرة
--      ونجوم) بدل صفر، وإكمال مرحلة مفتوحة أصلاً بمفتاح مختلف يفضل
--      already_cleared من غير دفع، زي ما هو.
-- كل ما عدا ذلك كما هو: لا سقف يومي لأي لعبة (قرار يوسف 31 ديسمبر،
-- 20261231220000)، النجوم ١ إلى ٣ للمستوى، ألعاب الفرصة الواحدة
-- (عجلة الحظ وصندوق الغموض) لم تُمس، والصلاحيات كما هي.
-- Idempotent: safe to re-run.

-- التوقيعات القديمة تتشال عشان الجديدة (بوسيط افتراضي) ما تبقاش غامضة
-- لPostgREST؛ النداءات القديمة بالاسم لسه بتتحل على الجديدة.
drop function if exists public.award_game_stars(text, integer, integer);
create or replace function public.award_game_stars(
  p_game text,
  p_level integer,
  p_stars integer,
  p_client_event_key text default null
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
  v_client_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_key text;
  v_stars integer;
  v_rows integer := 0;
  v_total integer := 0;
  v_meta jsonb;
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
  if v_client_key is not null and v_client_key !~ '^[A-Za-z0-9_-]{1,120}$' then
    raise exception 'invalid_client_event_key';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
  end if;

  -- No daily cap for any game: every completed level pays, replay included.
  -- With a client key the ledger row is that award's identity: a retry hits
  -- the unique (user_id, event_key) and reads the original result back.
  -- Without one (old client) the key stays per-award random, as before.
  v_key := case
    when v_client_key is not null
      then 'game-stars:' || v_game || ':' || v_user || ':evt:' || v_client_key
    else 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text
      || ':' || gen_random_uuid()::text
  end;
  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'game_stars', v_key, null,
          jsonb_build_object('stars', v_stars, 'level', v_level, 'game', v_game,
                             'client_event_key', v_client_key))
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  if v_rows = 0 then
    select metadata into v_meta from public.reward_points_ledger
    where user_id = v_user and event_key = v_key;
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object(
      'stars_awarded', coalesce((v_meta->>'stars')::integer, 0),
      'total_stars', coalesce((v_meta->>'total_stars')::integer, v_total, 0),
      'duplicate', true
    );
  end if;

  insert into public.user_reward_balances (user_id, points, coins, stars, level)
  values (v_user, 0, 0, v_stars, 1)
  on conflict (user_id) do update set
    stars = public.user_reward_balances.stars + v_stars,
    updated_at = now()
  returning stars into v_total;

  update public.reward_points_ledger
  set metadata = metadata || jsonb_build_object('total_stars', v_total)
  where user_id = v_user and event_key = v_key;

  return jsonb_build_object('stars_awarded', v_stars, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
end;
$$;

revoke all on function public.award_game_stars(text, integer, integer, text) from public, anon;
grant execute on function public.award_game_stars(text, integer, integer, text) to authenticated;

drop function if exists public.mobile_award_game_stars(text, text, integer, integer);
create or replace function public.mobile_award_game_stars(
  p_user text,
  p_game text,
  p_level integer,
  p_stars integer,
  p_client_event_key text default null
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
  v_client_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_key text;
  v_stars integer;
  v_rows integer := 0;
  v_total integer := 0;
  v_meta jsonb;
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
  if v_client_key is not null and v_client_key !~ '^[A-Za-z0-9_-]{1,120}$' then
    raise exception 'invalid_client_event_key';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
  end if;

  v_key := case
    when v_client_key is not null
      then 'game-stars:' || v_game || ':' || v_user || ':evt:' || v_client_key
    else 'game-stars:' || v_game || ':' || v_user || ':' || v_today || ':' || v_level::text
      || ':' || gen_random_uuid()::text
  end;
  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'game_stars', v_key, null,
          jsonb_build_object('stars', v_stars, 'level', v_level, 'game', v_game,
                             'client_event_key', v_client_key))
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  if v_rows = 0 then
    select metadata into v_meta from public.reward_points_ledger
    where user_id = v_user and event_key = v_key;
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object(
      'stars_awarded', coalesce((v_meta->>'stars')::integer, 0),
      'total_stars', coalesce((v_meta->>'total_stars')::integer, v_total, 0),
      'duplicate', true
    );
  end if;

  insert into public.user_reward_balances (user_id, points, coins, stars, level)
  values (v_user, 0, 0, v_stars, 1)
  on conflict (user_id) do update set
    stars = public.user_reward_balances.stars + v_stars,
    updated_at = now()
  returning stars into v_total;

  update public.reward_points_ledger
  set metadata = metadata || jsonb_build_object('total_stars', v_total)
  where user_id = v_user and event_key = v_key;

  return jsonb_build_object('stars_awarded', v_stars, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
end;
$$;

revoke all on function public.mobile_award_game_stars(text, text, integer, integer, text) from public, anon, authenticated;
grant execute on function public.mobile_award_game_stars(text, text, integer, integer, text) to service_role;

drop function if exists public.award_secret_word_stars(integer, integer);
create or replace function public.award_secret_word_stars(
  p_level integer,
  p_stars integer,
  p_client_event_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := auth.uid()::text;
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_client_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_key text;
  v_stars integer;
  v_rows integer := 0;
  v_total integer := 0;
  v_meta jsonb;
begin
  if v_user is null or v_user = '' then
    raise exception 'Authentication required';
  end if;
  if p_level is null or p_level < 1 or p_level > 999 then
    raise exception 'Invalid level';
  end if;
  if v_client_key is not null and v_client_key !~ '^[A-Za-z0-9_-]{1,120}$' then
    raise exception 'invalid_client_event_key';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    return jsonb_build_object('stars_awarded', 0,
      'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
      'duplicate', false);
  end if;

  -- كلمة السر لعبة مستويات: لا سقف يومي، وكل إكمال يدفع ولو تكرر المستوى.
  v_key := case
    when v_client_key is not null
      then 'secret-word:' || v_user || ':evt:' || v_client_key
    else 'secret-word:' || v_user || ':' || v_today || ':' || p_level::text
      || ':' || gen_random_uuid()::text
  end;
  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'secret_word_stars', v_key, null,
          jsonb_build_object('stars', v_stars, 'level', p_level,
                             'client_event_key', v_client_key))
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  if v_rows = 0 then
    select metadata into v_meta from public.reward_points_ledger
    where user_id = v_user and event_key = v_key;
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object(
      'stars_awarded', coalesce((v_meta->>'stars')::integer, 0),
      'total_stars', coalesce((v_meta->>'total_stars')::integer, v_total, 0),
      'duplicate', true
    );
  end if;

  insert into public.user_reward_balances (user_id, points, coins, stars, level)
  values (v_user, 0, 0, v_stars, 1)
  on conflict (user_id) do update set
    stars = public.user_reward_balances.stars + v_stars,
    updated_at = now()
  returning stars into v_total;

  update public.reward_points_ledger
  set metadata = metadata || jsonb_build_object('total_stars', v_total)
  where user_id = v_user and event_key = v_key;

  return jsonb_build_object('stars_awarded', v_stars, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
end;
$$;

revoke all on function public.award_secret_word_stars(integer, integer, text) from public, anon;
grant execute on function public.award_secret_word_stars(integer, integer, text) to authenticated;

drop function if exists public.mobile_award_secret_word_stars(text, integer, integer);
create or replace function public.mobile_award_secret_word_stars(
  p_user text,
  p_level integer,
  p_stars integer,
  p_client_event_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_today text := to_char(now(), 'YYYY-MM-DD');
  v_client_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_key text;
  v_stars integer;
  v_rows integer := 0;
  v_total integer := 0;
  v_meta jsonb;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if p_level is null or p_level < 1 or p_level > 999 then
    raise exception 'invalid_level';
  end if;
  if v_client_key is not null and v_client_key !~ '^[A-Za-z0-9_-]{1,120}$' then
    raise exception 'invalid_client_event_key';
  end if;

  v_stars := greatest(0, least(3, coalesce(p_stars, 1)));
  if v_stars = 0 then
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object('stars_awarded', 0, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
  end if;

  v_key := case
    when v_client_key is not null
      then 'secret-word:' || v_user || ':evt:' || v_client_key
    else 'secret-word:' || v_user || ':' || v_today || ':' || p_level::text
      || ':' || gen_random_uuid()::text
  end;
  insert into public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  values (v_user, 0, 'secret_word_stars', v_key, null,
          jsonb_build_object('stars', v_stars, 'level', p_level,
                             'client_event_key', v_client_key))
  on conflict (user_id, event_key) do nothing;
  get diagnostics v_rows = row_count;

  if v_rows = 0 then
    select metadata into v_meta from public.reward_points_ledger
    where user_id = v_user and event_key = v_key;
    select stars into v_total from public.user_reward_balances where user_id = v_user;
    return jsonb_build_object(
      'stars_awarded', coalesce((v_meta->>'stars')::integer, 0),
      'total_stars', coalesce((v_meta->>'total_stars')::integer, v_total, 0),
      'duplicate', true
    );
  end if;

  insert into public.user_reward_balances (user_id, points, coins, stars, level)
  values (v_user, 0, 0, v_stars, 1)
  on conflict (user_id) do update set
    stars = public.user_reward_balances.stars + v_stars,
    updated_at = now()
  returning stars into v_total;

  update public.reward_points_ledger
  set metadata = metadata || jsonb_build_object('total_stars', v_total)
  where user_id = v_user and event_key = v_key;

  return jsonb_build_object('stars_awarded', v_stars, 'total_stars', coalesce(v_total, 0), 'duplicate', false);
end;
$$;

revoke all on function public.mobile_award_secret_word_stars(text, integer, integer, text) from public, anon, authenticated;
grant execute on function public.mobile_award_secret_word_stars(text, integer, integer, text) to service_role;

-- إكمال مرحلة كلمة السر: نفس الجسم كما هو من 20261212020000، بوسيط مفتاح
-- اختياري. المفتاح يتسجل في بيانات صف الدفتر، فإعادة إرسال نفس الإكمال
-- ترجع نتيجته الأصلية؛ ونجوم المرحلة نفسها بتتقدم بمفتاح ثابت مشتق من
-- المرحلة، فما تدفعش مرتين حتى لو اتنادى الإكمال من طريقين.
drop function if exists public.secret_word_clear_stage_for(text, integer, integer, integer, integer);
create or replace function public.secret_word_clear_stage_for(
  p_actor_uid text,
  p_stage integer,
  p_score integer,
  p_hints integer,
  p_wrong integer,
  p_client_event_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_actor_uid, '')), '');
  v_client_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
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
  v_meta jsonb;
begin
  if v_user is null or length(v_user) > 128 then
    return jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  end if;
  if p_stage is null or p_stage < 1 or p_stage > 30 then
    return jsonb_build_object('ok', false, 'reason', 'unknown_stage');
  end if;
  if v_client_key is not null and v_client_key !~ '^[A-Za-z0-9_-]{1,120}$' then
    raise exception 'invalid_client_event_key';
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

  if v_already then
    -- A retry of the very clear that paid (same client key) reads its
    -- original result back; a fresh replay of a cleared stage pays nothing,
    -- exactly as before.
    if v_client_key is not null then
      select metadata into v_meta from public.reward_points_ledger
      where user_id = v_user
        and event_key = 'secret-word-stage:' || v_user || ':' || p_stage::text
        and metadata->>'client_event_key' = v_client_key;
      if v_meta is not null then
        return jsonb_build_object(
          'ok', true,
          'stage', p_stage,
          'already_cleared', true,
          'duplicate', true,
          'coins_awarded', coalesce((v_meta->>'coins')::integer, 0),
          'xp_awarded', coalesce((v_meta->>'xp')::integer, 0),
          'stars_awarded', coalesce((v_meta->>'stars_awarded')::integer, (v_meta->>'stars')::integer, 0),
          'progress', public.secret_word_progress_for(v_user)
        );
      end if;
    end if;
    return jsonb_build_object(
      'ok', true,
      'stage', p_stage,
      'already_cleared', true,
      'duplicate', false,
      'coins_awarded', 0,
      'xp_awarded', 0,
      'stars_awarded', 0,
      'progress', public.secret_word_progress_for(v_user)
    );
  end if;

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

  if v_rows = 0 then
    -- A concurrent send of this same clear won the insert; its ledger row
    -- is committed by the time the conflict resolves, so a retry carrying
    -- the same key still reads the original result back.
    if v_client_key is not null then
      select metadata into v_meta from public.reward_points_ledger
      where user_id = v_user
        and event_key = 'secret-word-stage:' || v_user || ':' || p_stage::text
        and metadata->>'client_event_key' = v_client_key;
      if v_meta is not null then
        return jsonb_build_object(
          'ok', true,
          'stage', p_stage,
          'already_cleared', true,
          'duplicate', true,
          'coins_awarded', coalesce((v_meta->>'coins')::integer, 0),
          'xp_awarded', coalesce((v_meta->>'xp')::integer, 0),
          'stars_awarded', coalesce((v_meta->>'stars_awarded')::integer, (v_meta->>'stars')::integer, 0),
          'progress', public.secret_word_progress_for(v_user)
        );
      end if;
    end if;
    return jsonb_build_object(
      'ok', true,
      'stage', p_stage,
      'already_cleared', true,
      'duplicate', false,
      'coins_awarded', 0,
      'xp_awarded', 0,
      'stars_awarded', 0,
      'progress', public.secret_word_progress_for(v_user)
    );
  end if;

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
        'stars', v_stars,
        'client_event_key', v_client_key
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

      v_star_result := public.award_game_stars(
        'secret_word', p_stage, v_stars, 'secret-word-stage-' || p_stage::text);
      v_stars_awarded := coalesce((v_star_result ->> 'stars_awarded')::integer, 0);
      if coalesce((v_star_result ->> 'duplicate')::boolean, false) then
        v_stars_awarded := 0;
      end if;

      update public.reward_points_ledger
      set metadata = metadata || jsonb_build_object('stars_awarded', v_stars_awarded)
      where user_id = v_user
        and event_key = 'secret-word-stage:' || v_user || ':' || p_stage::text;
    else
      v_coins := 0;
      v_xp := 0;
    end if;
  end if;

  return jsonb_build_object(
    'ok', true,
    'stage', p_stage,
    'already_cleared', false,
    'duplicate', false,
    'coins_awarded', v_coins,
    'xp_awarded', v_xp,
    'stars_awarded', v_stars_awarded,
    'progress', public.secret_word_progress_for(v_user)
  );
end;
$$;

revoke all on function public.secret_word_clear_stage_for(text, integer, integer, integer, integer, text) from public, anon, authenticated;
grant execute on function public.secret_word_clear_stage_for(text, integer, integer, integer, integer, text) to service_role;

drop function if exists public.secret_word_clear_stage(integer, integer, integer, integer);
create or replace function public.secret_word_clear_stage(
  p_stage integer,
  p_score integer,
  p_hints integer,
  p_wrong integer,
  p_client_event_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.secret_word_clear_stage_for(
    auth.uid()::text, p_stage, p_score, p_hints, p_wrong, p_client_event_key);
end;
$$;

revoke all on function public.secret_word_clear_stage(integer, integer, integer, integer, text) from public, anon;
grant execute on function public.secret_word_clear_stage(integer, integer, integer, integer, text) to authenticated;

notify pgrst, 'reload schema';
