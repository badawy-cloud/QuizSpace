-- كلمة السر في التطبيق: مسار دفع واحد موحّد، زي الويب بالظبط.
--
-- العيب: secret_word_clear_stage_for كانت بتنادي award_game_stars من
-- جواها، ودي بتقرأ العضو من auth.uid(). الويب عنده جلسة Supabase فده
-- شغال، لكن التطبيق بييجي عن طريق دالة الجلسة بـ service_role، فـ
-- auth.uid() فاضية والدالة ترفع 'Authentication required' والمعاملة
-- كلها تتراجع: المرحلة ما تتسجلش على السيرفر أصلاً. عشان كده التطبيق
-- كان بيدفع العملات والخبرة بمطالبة منفصلة (claim_mini_game_play)
-- والنجوم بمنح منفصل (mobile_award_secret_word_stars)، ولو الإكمال
-- اتصلح لوحده كان نفس الإكمال هيدفع ثلاث مرات.
--
-- الإصلاح هنا:
--   1. الإكمال بينادي mobile_award_game_stars بالعضو نفسه (نفس مفتاح
--      دفتر الويب 'secret-word-stage-<stage>')، فالعملات والخبرة
--      والنجوم يتدفعوا مرة واحدة في معاملة واحدة، وإعادة الإرسال
--      بنفس client_event_key ترجع النتيجة الأصلية من غير دفع تاني،
--      وإعادة لعب مرحلة مخلصة بمفتاح جديد already_cleared من غير
--      دفع — نفس سلوك الويب حرفياً، والويب نفسه ما اتغيرش.
--   2. المطالبة المنفصلة والمنح المنفصل لكلمة السر في التطبيق
--      بيترفضوا من غير دفع (secret_word_clear_stage_unified)، فالنسخ
--      القديمة من التطبيق وأحداث الطابور القديمة ما تدفعش فوق
--      الإكمال. باقي الألعاب زي ما هي.
-- لا سقف يومي اتضاف لأي لعبة؛ مرحلة كلمة السر بتدفع مرة واحدة في
-- العمر زي الويب من الأول، وده مش سقف يومي.
-- Idempotent: safe to re-run.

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
          'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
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
      'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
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
          'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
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
      'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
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

      -- Actor-taking twin, never award_game_stars: that one reads
      -- auth.uid(), which is null under the app's service_role call and
      -- used to raise here, rolling the whole clear back. Same ledger
      -- key as the web call, so whichever path clears first pays the
      -- stage's stars and the other reads duplicate.
      v_star_result := public.mobile_award_game_stars(
        v_user, 'secret_word', p_stage, v_stars,
        'secret-word-stage-' || p_stage::text);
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
    'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
    'progress', public.secret_word_progress_for(v_user)
  );
end;
$$;

revoke all on function public.secret_word_clear_stage_for(text, integer, integer, integer, integer, text) from public, anon, authenticated;
grant execute on function public.secret_word_clear_stage_for(text, integer, integer, integer, integer, text) to service_role;

create or replace function public.mobile_claim_mini_game_play(
  p_user text,
  p_game text,
  p_score integer,
  p_client_event_key text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_play public.mini_game_plays%rowtype;
  v_after record;
  v_xp integer;
  v_duplicate boolean := false;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge') then
    raise exception 'unknown_game';
  end if;
  if v_key is not null and length(v_key) > 120 then
    raise exception 'unknown_game';
  end if;

  -- كلمة السر pays through secret_word_clear_stage_for alone (coins, XP
  -- and stars in that one call, as on the web). A separate claim here
  -- would pay the same clear a second time, so old app builds and
  -- queued legacy events are refused without paying; their clear event
  -- is the one that pays.
  if p_game = 'secret_word' then
    select coins, points, level into v_after
    from public.user_reward_balances where user_id = v_user;
    select coalesce(xp, 0) into v_xp from public.users where uid::text = v_user;
    return jsonb_build_object(
      'ok', false,
      'reason', 'secret_word_clear_stage_unified',
      'duplicate', false,
      'game', p_game,
      'score', coalesce(p_score, 0),
      'coins_awarded', 0,
      'xp_awarded', 0,
      'coins', coalesce(v_after.coins, 0),
      'points', coalesce(v_after.points, 0),
      'level', coalesce(v_after.level, 1),
      'xp', coalesce(v_xp, 0),
      'allowance', public.mobile_mini_game_allowances(v_user) -> p_game
    );
  end if;

  if v_key is not null then
    select * into v_play
    from public.mini_game_plays
    where user_id::text = v_user and client_event_key = v_key;
    if found then
      v_duplicate := true;
    end if;
  end if;

  if not v_duplicate then
    begin
      insert into public.mini_game_plays (user_id, game_id, score, client_event_key)
      values (v_user::uuid, p_game, coalesce(p_score, 0), v_key)
      returning * into v_play;
    exception
      when unique_violation then
        select * into v_play
        from public.mini_game_plays
        where user_id::text = v_user and client_event_key = v_key;
        v_duplicate := true;
      when others then
        if sqlerrm like '%daily limit reached%' then
          return jsonb_build_object(
            'ok', false,
            'reason', 'daily_limit',
            'allowance', public.mobile_mini_game_allowances(v_user) -> p_game
          );
        end if;
        raise;
    end;
  end if;

  select coins, points, level into v_after
  from public.user_reward_balances where user_id = v_user;
  select coalesce(xp, 0) into v_xp from public.users where uid::text = v_user;

  return jsonb_build_object(
    'ok', true,
    'duplicate', v_duplicate,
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

revoke all on function public.mobile_claim_mini_game_play(text, text, integer, text) from public, anon, authenticated;
grant execute on function public.mobile_claim_mini_game_play(text, text, integer, text) to service_role;

-- المنح المنفصل لنجوم كلمة السر في التطبيق اتقفل: النجوم بتيجي من
-- secret_word_clear_stage_for نفسها. الرفض من غير دفع، وبرصيد النجوم
-- الحالي، فالنسخة القديمة تعرض صفر بدل ما تدفع فوق الإكمال.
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
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;
  return jsonb_build_object(
    'stars_awarded', 0,
    'total_stars', coalesce((select stars from public.user_reward_balances where user_id = v_user), 0),
    'duplicate', false,
    'reason', 'secret_word_clear_stage_unified'
  );
end;
$$;

revoke all on function public.mobile_award_secret_word_stars(text, integer, integer, text) from public, anon, authenticated;
grant execute on function public.mobile_award_secret_word_stars(text, integer, integer, text) to service_role;

notify pgrst, 'reload schema';
