-- مزامنة الخلفية: مفتاح عدم تكرار (idempotency) لمطالبات ألعاب المستويات.
--
-- ⚠️ تنبيه التطبيق اليدوي: ملفات supabase/migrations لا تُطبق تلقائياً عند
-- النشر. على يوسف فتح Supabase Dashboard ثم SQL Editor ولصق هذا الملف كاملاً
-- وتشغيله مرة واحدة (التشغيل مرتين آمن)، ثم نشر دالة
-- mobile-firebase-session-v2. حتى يُطبق، العميل (ويب وتطبيق) يرجع تلقائياً
-- للمطالبة القديمة من غير مفتاح: اللعب والمكافآت تعمل، وحارس عدم التكرار
-- وحده هو اللي مستني.
--
-- المشكلة: مطالبة اللعبة ما كانش ليها مفتاح. لو الرد ضاع بعد ما السيرفر دفع،
-- العميل قدامه اختيارين وحشين: يعيد الإرسال فيدفع الجولة مرتين، أو يرمي
-- النتيجة فتضيع مكافأة لعبها فعلاً (التطبيق كان بيرمي، والويب كان بيعيد).
-- دلوقتي كل جولة بتتولد بمفتاح على الجهاز قبل أول إرسال، وكل إعادة — بعد
-- قطع نت، أو قتل التطبيق، أو flush مكرر من مزامنة الخلفية — بتقدم نفس
-- المفتاح، والسيرفر يرد بنتيجة الجولة الأصلية من غير دفع تاني.
--
-- ما يتغير هنا فقط:
--   1. عمود client_event_key على mini_game_plays + فهرس فريد جزئي
--      (user_id, client_event_key) للمفاتيح غير الفارغة.
--   2. claim_mini_game_play وmobile_claim_mini_game_play تقبلان
--      p_client_event_key اختيارياً (افتراضي null، فالعميل القديم شغال)،
--      وترجعان duplicate=true مع أرقام الجولة الأصلية عند التكرار.
-- كل ما عدا ذلك كما هو حرفياً من 20261213180000: ألعاب المستويات مفتوحة
-- بلا حد يومي، spin_wheel وحده بسقفه، سقف النقاط 1600، العملات
-- max(10, 25%)، الخبرة max(15, 40%)، يوم Africa/Cairo، والصلاحيات.
-- النجوم وكلمة السر ومحاولات الاختبار عندها مفاتيحها/سقوفها أصلاً ولم تُمس.

alter table public.mini_game_plays
  add column if not exists client_event_key text;

create unique index if not exists mini_game_plays_user_client_event_key_idx
  on public.mini_game_plays (user_id, client_event_key)
  where client_event_key is not null and client_event_key <> '';

-- التوقيع القديم يتشال عشان الجديد (بوسيط افتراضي) ما يبقاش غامضاً
-- لPostgREST؛ النداءات القديمة بوسيطين بالاسم لسه بتتحل على الجديد.
drop function if exists public.claim_mini_game_play(text, integer);
create or replace function public.claim_mini_game_play(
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
  v_user text := auth.uid()::text;
  v_key text := nullif(btrim(coalesce(p_client_event_key, '')), '');
  v_play public.mini_game_plays%rowtype;
  v_after record;
  v_xp integer;
  v_duplicate boolean := false;
begin
  if v_user is null or v_user = '' then
    return jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  end if;
  if p_game is null or p_game not in ('secret_word', 'cosmic_match', 'spin_wheel', 'word_hunter', 'missing_letters', 'sequence_challenge') then
    return jsonb_build_object('ok', false, 'reason', 'unknown_game');
  end if;
  if v_key is not null and length(v_key) > 120 then
    return jsonb_build_object('ok', false, 'reason', 'unknown_game');
  end if;

  -- إعادة إرسال لنفس الجولة: النتيجة الأصلية، من غير صف جديد ولا دفع.
  if v_key is not null then
    select * into v_play
    from public.mini_game_plays
    where user_id = v_user::uuid and client_event_key = v_key;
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
        -- سباق بين إرسالين لنفس المفتاح: اللي كسب دفع، وده يقرأ نتيجته.
        select * into v_play
        from public.mini_game_plays
        where user_id = v_user::uuid and client_event_key = v_key;
        v_duplicate := true;
      when others then
        if sqlerrm like '%daily limit reached%' then
          return jsonb_build_object(
            'ok', false,
            'reason', 'daily_limit',
            'allowance', public.get_mini_game_allowances() -> p_game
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
    'allowance', public.get_mini_game_allowances() -> p_game
  );
end;
$$;

revoke all on function public.claim_mini_game_play(text, integer, text) from public, anon;
grant execute on function public.claim_mini_game_play(text, integer, text) to authenticated;

drop function if exists public.mobile_claim_mini_game_play(text, text, integer);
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

notify pgrst, 'reload schema';
