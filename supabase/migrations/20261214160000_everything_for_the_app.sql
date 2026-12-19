-- =====================================================================
-- كل ما هو معلّق للتطبيق في ملف واحد — طبّق هذا الملف وحده
-- =====================================================================
--
-- ما هذا؟ كل تغييرات قاعدة البيانات المعلّقة التي يحتاجها تطبيق
-- Flutter (حزم التكافؤ كلها) مدمجة هنا بترتيب الاعتماد، حتى لا يطبّق
-- المالك أربعة عشر ملفًا واحدًا واحدًا ولا يخطئ الترتيب. جسم كل قسم
-- منسوخ حرفيًا من ملفه الأصلي (الملفات الأصلية باقية في المستودع
-- للتوثيق، ولم تُعدَّل)، وبين كل قسم وقسم لافتة باسم ملفه.
--
-- الأقسام بالترتيب:
--   ١. 20261213150000_cosmo_chat_for_the_app.sql — محادثة كوزمو
--   ٢. 20261213150000_owner_delete_audit_row.sql — تدقيق حذف المالك
--   ٣. 20261213151000_admin_delete_quiz_for_the_app.sql — حذف المشرف
--   ٤. 20261213170000_quiz_visibility.sql — ظهور الاختبار
--   ٥. 20261213190000_everything_pending_unlimited_level_games.sql
--      ألعاب المستويات مفتوحة (يحل محل 140000 و180000، انظر تحت)
--   ٦. 20261213200000_activate_reward_frame_for_the_app.sql — الإطار
--   ٧. 20261213210000_retention_for_the_app.sql — الاحتفاظ
--   ٨. 20261213220000_billing_for_the_app.sql — الاشتراكات والعروض
--   ٩. 20261213230000_classroom_challenges_season_for_the_app.sql
--      تحديات الفصل والموسم
--  ١٠. 20261214000000_community_dm_for_the_app.sql — المجتمع والرسائل
--  ١١. 20261214120000_admin_on_phone_for_the_app.sql — الإدارة
--      (بعد المجتمع عمدًا: حسم البلاغات يقرأ جدول content_reports)
--  ١٢. 20261214130000_parity_depth2_for_the_app.sql — عمق التكافؤ ٢
--  ١٣. 20261214140000_parity_depth3a_for_the_app.sql — عمق التكافؤ ٣أ
--  ١٤. 20261214150000_parity_depth3b_for_the_app.sql — عمق التكافؤ ٣ب
--  ١٥. قسم أخير مكتوب لهذا الملف: mobile_reward_balance ترجع النقاط
--      (points من user_reward_balances) بجانب النجوم والعملات، حتى
--      يقرأ التطبيق رصيد النقاط من نفس الباب.
--
-- ⚠️ ملفات لا تُطبَّق أبدًا بعد هذا الملف (هذا الملف يشملها أو يحل
-- محلها، وتطبيق أيٍّ منها بعده قد يرجع بتعريفات أقدم فوق الأحدث):
--   20261213140000_word_hunter_mini_game.sql
--   20261213150000_cosmo_chat_for_the_app.sql
--   20261213150000_owner_delete_audit_row.sql
--   20261213151000_admin_delete_quiz_for_the_app.sql
--   20261213170000_quiz_visibility.sql
--   20261213180000_level_games_unlimited_rewards.sql
--   20261213190000_everything_pending_unlimited_level_games.sql
--   20261213200000_activate_reward_frame_for_the_app.sql
--   20261213210000_retention_for_the_app.sql
--   20261213220000_billing_for_the_app.sql
--   20261213230000_classroom_challenges_season_for_the_app.sql
--   20261214000000_community_dm_for_the_app.sql
--   20261214120000_admin_on_phone_for_the_app.sql
--   20261214130000_parity_depth2_for_the_app.sql
--   20261214140000_parity_depth3a_for_the_app.sql
--   20261214150000_parity_depth3b_for_the_app.sql
-- (140000 و180000 ليسا داخل هذا الملف أصلًا: قسم 190000 يحل محلهما
-- بالكامل، وتطبيقهما بعده يرجع بالحدود اليومية خطوة للوراء.)
--
-- طريقة التطبيق (يدوي، مرة واحدة):
--   ١. افتح Supabase Dashboard ثم SQL Editor، والصق هذا الملف كاملًا
--      وشغّله مرة واحدة. آمن لإعادة التشغيل إن احتجت (كل قسم
--      idempotent: create or replace وif not exists وحذف/إعادة قيود
--      وسياسات)، فلا ضرر من تشغيله مرتين.
--   ٢. انشر دالة الحافة mobile-firebase-session-v2 بعدها (النشر
--      التلقائي عند الدفع إلى main، أو يدويًا من لوحة Supabase).
--   ٣. املأ وجهات دفع الاشتراكات مرة واحدة (billing_instapay_handle /
--      billing_instapay_link / billing_vodafone_number في صف
--      reward_payment_settings الافتراضي) — أُضيفت فارغة عمدًا، ولا
--      بيانات دفع حقيقية مكتوبة في أي هجرة.
--   ٤. تحقق من بذور خطط الاشتراك subscription_plans (أن الخطط
--      المعروضة في التطبيق هي الخطط المقصودة بأسعارها).
--
-- حتى يُطبَّق، التطبيق يفشل بهدوء: الأقسام التي تحتاج هذه الدوال
-- تعرض سببًا صادقًا وباب الموقع بدل ادعاء نجاح لم يحدث.
-- =====================================================================


-- =====================================================================
-- القسم 1: 20261213150000_cosmo_chat_for_the_app.sql
-- محادثة كوزمو في التطبيق (تاريخ المحادثة وإلحاق الرسائل)
-- =====================================================================

-- Cosmo chat that outlives the screen, for the app.
--
-- The site has kept every Cosmo conversation server-side since
-- 20261014104629/20261015003000: cosmo_conversations + cosmo_messages, one
-- member per row, read and written by the browser under RLS. The app cannot use
-- that door. Its Supabase calls carry the member's Firebase token, not a
-- Supabase session, so the policies that compare auth.uid() with user_id never
-- match the app uid the member's rows are filed under.
--
-- These two functions are the app's way into the same rows: the session function
-- calls them with the service role and the uid it has already resolved from the
-- verified token. Same tables, same member, so a conversation begun in the app is
-- the conversation the site shows and the other way round, and nothing is kept in
-- a second place.
--
-- Both take the member as an argument, so neither may be reachable by a browser
-- or an anon key: execute is granted to service_role alone.

-- The member's newest conversation that has messages, with its messages in the
-- order they were said. The site's own limit is 200; the app asks for the same.
create or replace function public.cosmo_history_for(p_actor_uid text, p_limit integer default 200)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_conversation text;
  v_limit integer := greatest(1, least(coalesce(p_limit, 200), 500));
  v_messages jsonb;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;

  select c.id
  into v_conversation
  from public.cosmo_conversations c
  where c.user_id = p_actor_uid
    and c.deleted_at is null
    and exists (
      select 1 from public.cosmo_messages m where m.conversation_id = c.id
    )
  order by c.updated_at desc
  limit 1;

  if v_conversation is null then
    return jsonb_build_object('conversation_id', null, 'messages', '[]'::jsonb);
  end if;

  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'role', recent.role,
               'text', recent.text,
               'created_at', recent.created_at,
               'had_image', recent.had_image
             )
             order by recent.created_at, recent.id
           ),
           '[]'::jsonb
         )
  into v_messages
  from (
    select m.id, m.role, m.text, m.created_at, m.had_image
    from public.cosmo_messages m
    where m.user_id = p_actor_uid
      and m.conversation_id = v_conversation
    order by m.created_at desc, m.id desc
    limit v_limit
  ) recent;

  return jsonb_build_object('conversation_id', v_conversation, 'messages', v_messages);
end;
$$;

-- Appends what was just said. The conversation is the one handed in when it
-- belongs to this member; otherwise one is started, so a stale or foreign id can
-- never be written into. The conversation's own trigger keeps last_message_at,
-- updated_at and revision.
create or replace function public.cosmo_append_for(
  p_actor_uid text,
  p_conversation_id text,
  p_messages jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_conversation text := nullif(trim(coalesce(p_conversation_id, '')), '');
  v_message jsonb;
  v_role text;
  v_text text;
  v_appended integer := 0;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'Authentication required';
  end if;
  if p_messages is null
     or jsonb_typeof(p_messages) <> 'array'
     or jsonb_array_length(p_messages) = 0 then
    raise exception 'Invalid messages';
  end if;
  if jsonb_array_length(p_messages) > 10 then
    raise exception 'Too many messages';
  end if;

  if v_conversation is not null then
    perform 1
    from public.cosmo_conversations c
    where c.id = v_conversation
      and c.user_id = p_actor_uid
      and c.deleted_at is null;
    if not found then
      -- Not this member's conversation, or one they deleted: nothing is written
      -- into it, and a fresh conversation starts instead.
      v_conversation := null;
    end if;
  end if;

  if v_conversation is null then
    v_conversation := 'conv-' || replace(gen_random_uuid()::text, '-', '');
    insert into public.cosmo_conversations (id, user_id, title)
    values (v_conversation, p_actor_uid, 'محادثة جديدة');
  end if;

  for v_message in select * from jsonb_array_elements(p_messages) loop
    v_role := v_message->>'role';
    v_text := v_message->>'text';
    if v_role is null or v_role not in ('user', 'cosmo') then
      raise exception 'Invalid role';
    end if;
    if v_text is null or length(v_text) = 0 or length(v_text) > 100000 then
      raise exception 'Invalid text';
    end if;
    insert into public.cosmo_messages (user_id, conversation_id, role, text, had_image)
    values (
      p_actor_uid,
      v_conversation,
      v_role,
      v_text,
      coalesce((v_message->>'had_image')::boolean, false)
    );
    v_appended := v_appended + 1;
  end loop;

  return jsonb_build_object('conversation_id', v_conversation, 'appended', v_appended);
end;
$$;

revoke all on function public.cosmo_history_for(text, integer) from public, anon, authenticated;
revoke all on function public.cosmo_append_for(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.cosmo_history_for(text, integer) to service_role;
grant execute on function public.cosmo_append_for(text, text, jsonb) to service_role;

notify pgrst, 'reload schema';

-- =====================================================================
-- القسم 2: 20261213150000_owner_delete_audit_row.sql
-- صف تدقيق حذف المالك لاختباره
-- =====================================================================

-- ------------------------------------------------ the owner delete's audit row
--
-- Two surfaces delete a member's own quiz and only one of them left a trace:
-- the app goes through delete_owned_quiz_for, which writes admin_audit_log,
-- while the website calls delete_owned_quiz directly and wrote nothing. A
-- delete cannot be undone, so both now leave the same row, written once, in
-- the one function both surfaces pass through.
--
-- The ownership rule does not move: only the creator's row is deleted, the
-- notification cleanup is the same, and the caller still gets the same
-- boolean. The row is read before the delete and written only when a row
-- actually went, so a refused delete leaves no name against somebody else's
-- quiz.

create or replace function public.delete_owned_quiz(p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
DECLARE
  v_deleted BOOLEAN := FALSE;
  v_deleted_count INTEGER := 0;
  v_before public.quizzes;
  v_name TEXT;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  -- Read before the delete, so the row says what went, not just that something did.
  SELECT * INTO v_before FROM public.quizzes WHERE id = p_quiz_id;

  DELETE FROM quizzes
  WHERE id = p_quiz_id
    AND creator_id = auth.uid()::text;

  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
  v_deleted := v_deleted_count > 0;

  -- Only the owner's successful delete clears the rows, and only the ones that point at this
  -- quiz, so a failed delete never removes somebody else's notification.
  IF v_deleted THEN
    DELETE FROM public.notifications
    WHERE resource_type = 'quiz'
      AND resource_id = p_quiz_id;

    SELECT u.name INTO v_name FROM public.users u WHERE u.uid = auth.uid()::text;
    INSERT INTO public.admin_audit_log (actor_uid, actor_name, action, target_table, target_id, before, after)
    VALUES (auth.uid()::text, v_name, 'delete_owned_quiz', 'quizzes', p_quiz_id, to_jsonb(v_before), NULL);
  END IF;

  RETURN v_deleted;
END;
$function$;

-- The app's wrapper delegates only: the row it used to write is now written by
-- delete_owned_quiz itself, so one delete leaves one row, not two. Its checks
-- and its return value are exactly as they were.

create or replace function public.delete_owned_quiz_for(p_actor_uid text, p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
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
$function$;

revoke all on function public.delete_owned_quiz_for(text, text) from public, anon, authenticated;
grant execute on function public.delete_owned_quiz_for(text, text) to service_role;

-- =====================================================================
-- القسم 3: 20261213151000_admin_delete_quiz_for_the_app.sql
-- حذف المشرف لاختبار من الهاتف
-- =====================================================================

-- ------------------------------------------- the admin delete, from the phone
--
-- The website calls admin_delete_quiz with the admin's own JWT. The app has no
-- Supabase session, so it needs the same function reached with the uid the
-- session function verified from the Firebase token. This is that door and
-- nothing else: it sets the claims the function reads and calls admin_delete_quiz
-- itself, so there is one gate and one audit row, not a second copy of either.
--
-- Service role only. A refused call raises not_admin from the function below it
-- and writes no row.

create or replace function public.admin_delete_quiz_for(p_actor_uid text, p_quiz_id text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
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
  return public.admin_delete_quiz(p_quiz_id);
end;
$function$;

revoke all on function public.admin_delete_quiz_for(text, text) from public, anon, authenticated;
grant execute on function public.admin_delete_quiz_for(text, text) to service_role;

-- =====================================================================
-- القسم 4: 20261213170000_quiz_visibility.sql
-- ظهور الاختبار (عام/غير مدرج)
-- =====================================================================

-- ------------------------------------------------------------- quiz visibility
--
-- Until now every row in quizzes was public the moment it existed: the catalog
-- query had no visibility filter, and RLS lets anyone read the table. A test row
-- therefore appeared on Explore for as long as it lived, which is how QA
-- throwaways ended up on a feed real students browse.
--
-- This adds the missing state, and nothing else. The default is 'public', so
-- every row that exists today keeps exactly the visibility it has now, and a
-- write that says nothing about visibility stays public, the way members expect.
-- The column is not editable from the member UI in this change; it exists so a
-- row can be created without joining the public catalog.
--
-- Reads by id are untouched: a quiz is still readable by its own id (that is how
-- a member opens their own quiz), and the profile and admin listings are
-- untouched. Only the two public catalogs filter on it.

alter table public.quizzes
  add column if not exists visibility text not null default 'public';

alter table public.quizzes drop constraint if exists quizzes_visibility_check;
alter table public.quizzes
  add constraint quizzes_visibility_check check (visibility in ('public', 'unlisted'));

comment on column public.quizzes.visibility is
  'public = listed in Explore and the app catalog; unlisted = reachable by id only. Defaults to public.';

-- =====================================================================
-- القسم 5: 20261213190000_everything_pending_unlimited_level_games.sql
-- ألعاب المستويات مفتوحة اللعب والمكافآت والنجوم — يحل محل 140000 و180000
-- =====================================================================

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

-- =====================================================================
-- القسم 6: 20261213200000_activate_reward_frame_for_the_app.sql
-- تجهيز إطار الملف الشخصي من التطبيق
-- =====================================================================

-- Equipping a profile frame from the app: the site's own rule, called
-- with the member in the request claims for this transaction only.
--
-- Why this file exists: `users.active_frame_id` is guarded by the
-- `users_verify_active_frame` trigger, which refuses every update that
-- does not carry `app.quizspace_allow_frame_update = 'true'` — and only
-- `activate_reward_frame` / `deactivate_reward_frame` set that flag,
-- after their ownership check. The app has no Supabase session (it
-- proves itself with a Firebase token and the session function resolves
-- the member), so it cannot call those functions as the member, and a
-- direct service-role update from the session function is refused by
-- the trigger. That refusal is the guard working as intended.
--
-- So, following the `purchase_reward_item_for` pattern: these wrappers
-- take the member as an argument, put them in the request claims for
-- this transaction, and let the site's own function body do the rest —
-- the same ownership rule (active inventory, rentals not expired, the
-- two free frames exempt), the same guard flag, the same write. One
-- implementation, two ways in; a frame equipped in the app is equipped
-- on the site and the other way round.
--
-- No table or column is created or altered: `users.photo_url`,
-- `users.cover_url` and `users.active_frame_id` already exist.
--
-- Nothing here is callable by a browser or the anon key. The wrappers
-- take the member as an argument, so only the session function, which
-- has already verified a Firebase token, may run them: revoked from
-- public, anon and authenticated, granted to service_role alone.

create or replace function public.activate_reward_frame_for(p_actor_uid text, p_item_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  if p_item_id is null or btrim(p_item_id) = '' then
    raise exception 'Invalid frame selection';
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.activate_reward_frame(p_item_id);
end;
$$;

create or replace function public.deactivate_reward_frame_for(p_actor_uid text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor_uid is null or btrim(p_actor_uid) = '' then
    raise exception 'Authentication required';
  end if;
  perform set_config('request.jwt.claims',
                     json_build_object('sub', p_actor_uid, 'role', 'authenticated')::text,
                     true);
  perform set_config('request.jwt.claim.sub', p_actor_uid, true);
  return public.deactivate_reward_frame();
end;
$$;

revoke all on function public.activate_reward_frame_for(text, text) from public, anon, authenticated;
revoke all on function public.deactivate_reward_frame_for(text) from public, anon, authenticated;
grant execute on function public.activate_reward_frame_for(text, text) to service_role;
grant execute on function public.deactivate_reward_frame_for(text) to service_role;

notify pgrst, 'reload schema';

-- =====================================================================
-- القسم 7: 20261213210000_retention_for_the_app.sql
-- الاحتفاظ: الاختبار اليومي والتحديات والمهام وصندوق المكافأة
-- =====================================================================

-- Parity Pack 2 (retention): actor-scoped twins of the auth.uid()-bound
-- daily-quiz / rewards RPCs, for the mobile session function.
--
-- The Flutter app has no Supabase session: it authenticates with Firebase
-- and the Edge function (mobile-firebase-session-v2) resolves the app uid
-- and calls these with the service role. Every body below is the web
-- function's own body with exactly one change: the member arrives as
-- p_actor_uid instead of being read from auth.uid(). Tier derivation,
-- scoring, claim gates, Cairo-midnight box rules and payouts are the
-- database's, unchanged, so web and app can never pay differently.
--
-- Sources (latest tracked definition of each):
--   quizspace_resolve_daily_quiz_tier   20261110194201
--   get_user_daily_quiz_slot_v2         20261110212112
--   claim/release refresh               20261110194201
--   finalize_user_daily_quiz_refresh_v2 20261110212112
--   complete_user_daily_quiz            20261108110000
--   submit_user_daily_quiz_attempt_v2   20261110213904
--   claim_daily_challenge, weekly tasks, VIP leaderboard
--                                       20260728 consolidated baseline
--   claim_daily_reward_box, daily_reward_box_status
--                                       20261211103000 (Cairo midnight)
--   daily_reward_box_odds               20261210234500
--
-- An actor-taking function callable by anon/authenticated is an
-- impersonation hole, so every function here is service-role only.
-- Manual apply by the owner, like the other 20261213* files. Until it
-- lands, the Edge actions answer not_available and the app hides the
-- affected sections instead of faking them.

-- Abuse limits for the new mobile actions. Edge is stateless, so the
-- counter lives here: one fixed-window bucket per (user, action).
-- Returns true while the caller is within the limit.
CREATE TABLE IF NOT EXISTS public.mobile_action_rate_limits (
  user_id TEXT NOT NULL,
  action TEXT NOT NULL,
  window_start TIMESTAMPTZ NOT NULL,
  count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, action, window_start)
);

ALTER TABLE public.mobile_action_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.mobile_action_rate_limits FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.mobile_rate_limit_hit(
  p_user TEXT, p_action TEXT, p_limit INTEGER, p_window_seconds INTEGER
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_window TIMESTAMPTZ;
  v_count INTEGER;
BEGIN
  IF p_user IS NULL OR p_user = '' OR p_action IS NULL OR p_action = ''
     OR p_limit IS NULL OR p_limit < 1
     OR p_window_seconds IS NULL OR p_window_seconds < 1 THEN
    RETURN FALSE;
  END IF;
  v_window := to_timestamp(
    floor(extract(epoch FROM now()) / p_window_seconds) * p_window_seconds);
  INSERT INTO public.mobile_action_rate_limits (user_id, action, window_start, count)
  VALUES (p_user, p_action, v_window, 1)
  ON CONFLICT (user_id, action, window_start)
  DO UPDATE SET count = public.mobile_action_rate_limits.count + 1
  RETURNING count INTO v_count;
  -- Opportunistic sweep so the table cannot grow without bound.
  IF v_count = 1 THEN
    DELETE FROM public.mobile_action_rate_limits
    WHERE user_id = p_user AND window_start < now() - interval '2 days';
  END IF;
  RETURN v_count <= p_limit;
END;
$$;

CREATE OR REPLACE FUNCTION public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid TEXT)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user public.users%ROWTYPE;
BEGIN
  IF p_actor_uid IS NULL OR p_actor_uid = '' THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE uid::TEXT = p_actor_uid
  LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  IF NOT public.effective_membership_active(
    v_user.is_premium, v_user.is_lifetime, v_user.is_founder, v_user.renewal_date
  ) THEN
    RETURN 'free';
  END IF;

  IF lower(coalesce(v_user.plan_name, '')) LIKE '%diamond%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الماسي%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الماسية%' THEN
    RETURN 'diamond';
  END IF;

  IF lower(coalesce(v_user.plan_name, '')) LIKE '%gold%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الذهبي%'
     OR lower(coalesce(v_user.plan_name, '')) LIKE '%الذهبية%' THEN
    RETURN 'gold';
  END IF;

  -- Active legacy premium accounts without a recognized label retain Gold behavior.
  RETURN 'gold';
END;
$$;

CREATE OR REPLACE FUNCTION public.get_user_daily_quiz_slot_for(p_actor_uid TEXT)
RETURNS TABLE (
  quiz_id TEXT,
  quiz_payload JSONB,
  generated_at TIMESTAMPTZ,
  answered_at TIMESTAMPTZ,
  next_available_at TIMESTAMPTZ,
  refreshing BOOLEAN,
  refresh_interval_seconds INTEGER,
  seconds_until_refresh INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
BEGIN
  -- Only slots created by the v2 server finalizer have a trusted bank_id.
  UPDATE public.daily_quiz_user_slots AS s
  SET quiz_id = NULL,
      quiz_payload = NULL,
      generated_at = NULL,
      refreshing = FALSE,
      bank_id = NULL
  WHERE s.user_id = p_actor_uid
    AND s.tier = v_tier
    AND s.answered_at IS NULL
    AND (
      (s.quiz_payload IS NOT NULL AND (
        s.bank_id IS NULL
        OR s.quiz_payload->>'source_bank_id' IS DISTINCT FROM s.bank_id
        OR NOT EXISTS (SELECT 1 FROM public.daily_quiz_bank b WHERE b.id = s.bank_id AND b.is_active)
      ))
      OR (s.quiz_payload IS NULL AND s.bank_id IS NOT NULL)
    );

  RETURN QUERY
  SELECT s.quiz_id,
         s.quiz_payload,
         s.generated_at,
         s.answered_at,
         s.next_available_at,
         s.refreshing,
         s.refresh_interval_seconds,
         CASE
           WHEN s.next_available_at IS NULL THEN 0
           ELSE GREATEST(0, CEIL(EXTRACT(EPOCH FROM (s.next_available_at - now())))::INTEGER)
         END
  FROM public.daily_quiz_user_slots AS s
  WHERE s.user_id = p_actor_uid
    AND s.tier = v_tier;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_user_daily_quiz_refresh_for(p_actor_uid TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  s public.daily_quiz_user_slots%ROWTYPE;
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
  v_interval INTEGER := public.quizspace_daily_quiz_interval(v_tier);
BEGIN
  INSERT INTO public.daily_quiz_user_slots (user_id, tier, refresh_interval_seconds)
  VALUES (p_actor_uid, v_tier, v_interval)
  ON CONFLICT (user_id, tier) DO UPDATE
    SET refresh_interval_seconds = EXCLUDED.refresh_interval_seconds;

  SELECT * INTO s
  FROM public.daily_quiz_user_slots
  WHERE user_id = p_actor_uid AND tier = v_tier
  FOR UPDATE;

  IF s.refreshing AND (s.generated_at IS NULL OR now() - s.generated_at > interval '10 minutes') THEN
    UPDATE public.daily_quiz_user_slots SET refreshing = false
    WHERE user_id = p_actor_uid AND tier = v_tier;
    s.refreshing := false;
  END IF;

  IF s.refreshing THEN RETURN false; END IF;

  IF s.quiz_payload IS NOT NULL AND s.answered_at IS NULL THEN
    IF s.generated_at IS NULL OR now() - s.generated_at < (v_interval * interval '1 second') THEN
      RETURN false;
    END IF;
    UPDATE public.daily_quiz_user_slots
    SET quiz_id = NULL, quiz_payload = NULL, generated_at = NULL
    WHERE user_id = p_actor_uid AND tier = v_tier;
  END IF;

  IF s.next_available_at IS NOT NULL AND now() < s.next_available_at THEN
    RETURN false;
  END IF;

  UPDATE public.daily_quiz_user_slots
  SET refreshing = true, refresh_interval_seconds = v_interval
  WHERE user_id = p_actor_uid AND tier = v_tier;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.finalize_user_daily_quiz_refresh_for(p_actor_uid TEXT, p_quiz_request JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
  v_interval INTEGER := public.quizspace_daily_quiz_interval(v_tier);
  v_quiz_id TEXT := p_quiz_request->>'id';
  v_parts TEXT[];
  v_bank_id TEXT;
  v_bank public.daily_quiz_bank%ROWTYPE;
  v_questions JSONB;
  v_payload JSONB;
  v_rows INTEGER;
BEGIN
  IF jsonb_typeof(p_quiz_request) IS DISTINCT FROM 'object' THEN
    RAISE EXCEPTION 'Invalid daily quiz request';
  END IF;

  v_parts := regexp_match(v_quiz_id, '^daily-(.+)-([0-9]+)-([0-9]{2})$');
  IF v_parts IS NULL OR v_parts[1] <> p_actor_uid THEN
    RAISE EXCEPTION 'Invalid daily quiz identifier';
  END IF;

  IF v_parts[2]::BIGINT < floor(extract(epoch FROM now()) / v_interval)::BIGINT - 1
     OR v_parts[2]::BIGINT > floor(extract(epoch FROM now()) / v_interval)::BIGINT + 1 THEN
    RAISE EXCEPTION 'Daily quiz window is invalid';
  END IF;

  v_bank_id := 'daily-bank-' || v_parts[3];
  SELECT * INTO v_bank
  FROM public.daily_quiz_bank
  WHERE id = v_bank_id AND is_active = TRUE;

  IF NOT FOUND THEN RAISE EXCEPTION 'Daily quiz bank is unavailable'; END IF;

  SELECT jsonb_agg(
    jsonb_build_object(
      'id', v_quiz_id || '-q' || q.ordinality,
      'text', q.question->>'text',
      'options', q.question->'options',
      'type', COALESCE(q.question->>'type', 'mcq'),
      'number', q.ordinality,
      'correctIndex', -1
    )
    ORDER BY q.ordinality
  )
  INTO v_questions
  FROM jsonb_array_elements(v_bank.questions) WITH ORDINALITY AS q(question, ordinality);

  IF v_questions IS NULL OR jsonb_array_length(v_questions) <> jsonb_array_length(v_bank.questions) THEN
    RAISE EXCEPTION 'Daily quiz bank is incomplete';
  END IF;

  v_payload := jsonb_build_object(
    'id', v_quiz_id,
    'source_bank_id', v_bank_id,
    'title', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN 'Daily Challenge — ' || v_bank.title_en
      ELSE 'التحدي اليومي — ' || v_bank.title_ar END,
    'description', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN v_bank.description_en ELSE v_bank.description_ar END,
    'category', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN 'Daily • ' || v_bank.category_en ELSE 'يومي • ' || v_bank.category_ar END,
    'questions', v_questions,
    'timeLimit', v_bank.time_limit,
    'creatorId', 'quizspace-daily-bank',
    'creatorName', CASE WHEN p_quiz_request->>'lang' = 'en'
      THEN 'QuizSpace • Rotating Challenge' ELSE 'QuizSpace • تحدٍ متجدد' END,
    'createdAt', now(),
    'totalPlays', 0,
    'avgRating', 0,
    'ratingsCount', 0
  );

  UPDATE public.daily_quiz_user_slots
  SET quiz_id = NULL,
      bank_id = v_bank_id,
      quiz_payload = v_payload,
      generated_at = now(),
      answered_at = NULL,
      next_available_at = NULL,
      refreshing = FALSE,
      refresh_interval_seconds = v_interval
  WHERE user_id = p_actor_uid
    AND tier = v_tier
    AND refreshing = TRUE;

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN RAISE EXCEPTION 'Daily quiz refresh was not claimed'; END IF;
  RETURN v_payload;
END;
$$;

CREATE OR REPLACE FUNCTION public.release_user_daily_quiz_refresh_for(p_actor_uid TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_tier TEXT := public.quizspace_resolve_daily_quiz_tier_for(p_actor_uid);
BEGIN
  UPDATE public.daily_quiz_user_slots
  SET refreshing = false
  WHERE user_id = p_actor_uid AND tier = v_tier AND refreshing = true;
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_user_daily_quiz_for(p_actor_uid TEXT, p_quiz_id TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_tier TEXT;
  v_interval INTEGER;
  v_updated INTEGER;
BEGIN
  IF p_actor_uid IS NULL OR p_actor_uid = '' THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT tier INTO v_tier
    FROM public.daily_quiz_user_slots
   WHERE user_id = p_actor_uid
     AND answered_at IS NULL
     AND (quiz_payload->>'id' = p_quiz_id OR quiz_id = p_quiz_id)
   ORDER BY generated_at DESC NULLS LAST
   LIMIT 1
   FOR UPDATE;

  IF v_tier IS NULL THEN
    RETURN FALSE;
  END IF;

  v_interval := public.quizspace_daily_quiz_interval(v_tier);
  UPDATE public.daily_quiz_user_slots
     SET quiz_id = NULL,
         quiz_payload = NULL,
         answered_at = now(),
         next_available_at = now() + (v_interval * interval '1 second'),
         refresh_interval_seconds = v_interval,
         refreshing = false
   WHERE user_id = p_actor_uid
     AND tier = v_tier
     AND answered_at IS NULL
     AND (quiz_payload->>'id' = p_quiz_id OR quiz_id = p_quiz_id);

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated = 1;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_user_daily_quiz_attempt_for(p_actor_uid text, p_quiz_id text, p_taker_name text, p_answers jsonb, p_rating integer DEFAULT NULL::integer, p_feedback text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_slot public.daily_quiz_user_slots%ROWTYPE;
  v_completion public.daily_quiz_completions%ROWTYPE;
  v_bank public.daily_quiz_bank%ROWTYPE;
  v_bank_id TEXT;
  v_completion_id TEXT;
  v_total INTEGER;
  v_score INTEGER;
  v_quiz_xp INTEGER := 0;
  v_points INTEGER := 0;
  v_points_awarded INTEGER := 0;
  v_total_points INTEGER := 0;
  v_rows INTEGER := 0;
  v_inserted BOOLEAN := FALSE;
  v_correct_answers JSONB;
  v_taker_name TEXT := left(COALESCE(NULLIF(trim(p_taker_name), ''), 'طالب متميز'), 100);
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF p_quiz_id IS NULL OR p_quiz_id !~ '^daily-[A-Za-z0-9-]{8,200}$' THEN
    RAISE EXCEPTION 'Invalid daily quiz identifier';
  END IF;
  IF p_rating IS NOT NULL AND (p_rating < 1 OR p_rating > 5) THEN RAISE EXCEPTION 'Invalid quiz rating'; END IF;
  IF length(COALESCE(p_feedback, '')) > 4000 THEN RAISE EXCEPTION 'Feedback is too long'; END IF;
  IF jsonb_typeof(p_answers) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Answers must be an array'; END IF;

  SELECT * INTO v_slot
  FROM public.daily_quiz_user_slots AS s
  WHERE s.user_id = v_user_id
    AND s.quiz_payload->>'id' = p_quiz_id
    AND s.bank_id IS NOT NULL
    AND s.answered_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    SELECT * INTO v_completion
    FROM public.daily_quiz_completions AS c
    WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
    LIMIT 1;

    IF NOT FOUND THEN RAISE EXCEPTION 'Daily quiz is unavailable'; END IF;

    UPDATE public.daily_quiz_completions AS c
    SET rating = COALESCE(p_rating, v_completion.rating),
        feedback = CASE WHEN COALESCE(p_feedback, '') = '' THEN v_completion.feedback ELSE p_feedback END,
        taker_name = v_taker_name,
        updated_at = now()
    WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
    RETURNING * INTO v_completion;

    v_bank_id := 'daily-bank-' || substring(p_quiz_id FROM '([0-9]{2})$');
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'question_id', p_quiz_id || '-q' || k.question_number,
      'correct_index', k.correct_index,
      'explanation_ar', k.explanation_ar,
      'explanation_en', k.explanation_en
    ) ORDER BY k.question_number), '[]'::JSONB)
    INTO v_correct_answers
    FROM public.daily_quiz_answer_keys AS k
    WHERE k.bank_id = v_bank_id;

    SELECT COALESCE(points, 0) INTO v_total_points
    FROM public.user_reward_balances WHERE user_id = v_user_id;

    RETURN jsonb_build_object(
      'id', v_completion.id, 'quiz_id', v_completion.quiz_id, 'taker_id', v_completion.user_id,
      'taker_name', v_completion.taker_name, 'score', v_completion.score,
      'total_questions', v_completion.total_questions, 'rating', v_completion.rating,
      'feedback', v_completion.feedback, 'created_at', v_completion.created_at,
      'xp_awarded', 0, 'points_awarded', 0, 'total_points', COALESCE(v_total_points, 0),
      'daily_completed', TRUE, 'correct_answers', v_correct_answers
    );
  END IF;

  v_bank_id := v_slot.bank_id;
  SELECT * INTO v_bank FROM public.daily_quiz_bank WHERE id = v_bank_id AND is_active = TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Daily quiz bank is unavailable'; END IF;

  v_total := jsonb_array_length(v_bank.questions);
  IF jsonb_array_length(p_answers) <> v_total THEN RAISE EXCEPTION 'Answer count does not match quiz'; END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_answers) WITH ORDINALITY AS a(value, ordinality)
    JOIN jsonb_array_elements(v_bank.questions) WITH ORDINALITY AS q(question, ordinality)
      ON q.ordinality = a.ordinality
    WHERE a.value <> 'null'::JSONB
      AND CASE
        WHEN jsonb_typeof(a.value) = 'number' THEN
          (a.value #>> '{}')::NUMERIC <> trunc((a.value #>> '{}')::NUMERIC)
          OR (a.value #>> '{}')::INTEGER < 0
          OR (a.value #>> '{}')::INTEGER >= jsonb_array_length(q.question->'options')
        ELSE TRUE
      END
  ) THEN
    RAISE EXCEPTION 'One or more answers are invalid';
  END IF;

  IF (SELECT count(*) FROM public.daily_quiz_answer_keys WHERE bank_id = v_bank_id) <> v_total THEN
    RAISE EXCEPTION 'Daily quiz answer key is incomplete';
  END IF;

  SELECT count(*) FILTER (
    WHERE a.value <> 'null'::JSONB
      AND (a.value #>> '{}')::INTEGER = k.correct_index
  )
  INTO v_score
  FROM jsonb_array_elements(p_answers) WITH ORDINALITY AS a(value, ordinality)
  JOIN public.daily_quiz_answer_keys AS k
    ON k.bank_id = v_bank_id AND k.question_number = a.ordinality;

  SELECT jsonb_agg(jsonb_build_object(
    'question_id', p_quiz_id || '-q' || k.question_number,
    'correct_index', k.correct_index,
    'explanation_ar', k.explanation_ar,
    'explanation_en', k.explanation_en
  ) ORDER BY k.question_number)
  INTO v_correct_answers
  FROM public.daily_quiz_answer_keys AS k
  WHERE k.bank_id = v_bank_id;

  SELECT * INTO v_completion
  FROM public.daily_quiz_completions AS c
  WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
  LIMIT 1
  FOR UPDATE;

  IF FOUND THEN
    UPDATE public.daily_quiz_completions AS c
    SET rating = COALESCE(p_rating, v_completion.rating),
        feedback = CASE WHEN COALESCE(p_feedback, '') = '' THEN v_completion.feedback ELSE p_feedback END,
        taker_name = v_taker_name,
        updated_at = now()
    WHERE c.user_id = v_user_id AND c.quiz_id = p_quiz_id
    RETURNING * INTO v_completion;
  ELSE
    v_completion_id := 'daily_comp_' || extract(epoch FROM now())::BIGINT || '_' || substr(md5(random()::TEXT), 1, 8);
    v_quiz_xp := 10 + (v_score * 10);
    v_points := 10 + (v_score * 2);
    IF (v_score::NUMERIC / v_total::NUMERIC) >= 0.80 THEN v_points := v_points + 15; END IF;
    IF v_score >= v_total THEN v_points := v_points + 30; END IF;

    INSERT INTO public.daily_quiz_completions (
      id, user_id, quiz_id, quiz_title, taker_name, score, total_questions, rating, feedback
    ) VALUES (
      v_completion_id, v_user_id, p_quiz_id, v_bank.title_ar, v_taker_name,
      v_score, v_total, p_rating, COALESCE(p_feedback, '')
    )
    ON CONFLICT (user_id, quiz_id) DO NOTHING
    RETURNING * INTO v_completion;

    v_inserted := FOUND;
    IF NOT v_inserted THEN
      SELECT * INTO v_completion FROM public.daily_quiz_completions
      WHERE user_id = v_user_id AND quiz_id = p_quiz_id FOR UPDATE;
      v_quiz_xp := 0;
      v_points := 0;
    ELSE
      INSERT INTO public.reward_points_ledger (
        user_id, points, event_type, event_key, reference_id, metadata
      ) VALUES (
        v_user_id, v_points, 'quiz_completion', 'quiz_completion:' || v_completion.id,
        v_completion.id,
        jsonb_build_object('quiz_id', p_quiz_id, 'score', v_score, 'total_questions', v_total, 'source', 'daily_quiz')
      )
      ON CONFLICT (user_id, event_key) DO NOTHING;

      GET DIAGNOSTICS v_rows = ROW_COUNT;
      IF v_rows > 0 THEN
        v_points_awarded := v_points;
        INSERT INTO public.user_reward_balances (user_id, points, level)
        VALUES (v_user_id, v_points, public.reward_level_for_points(v_points))
        ON CONFLICT (user_id) DO UPDATE
        SET points = public.user_reward_balances.points + v_points,
            level = public.reward_level_for_points(public.user_reward_balances.points + v_points),
            updated_at = now()
        RETURNING points INTO v_total_points;

        PERFORM set_config('app.allow_progression_update', 'on', true);
        UPDATE public.users
        SET xp = COALESCE(xp, 0) + v_quiz_xp + (v_points * 10),
            updated_at = now()
        WHERE uid::TEXT = v_user_id;
        PERFORM set_config('app.allow_progression_update', 'off', true);
      END IF;
    END IF;
  END IF;

  IF NOT v_inserted THEN
    SELECT COALESCE(points, 0) INTO v_total_points
    FROM public.user_reward_balances WHERE user_id = v_user_id;
  END IF;

  UPDATE public.daily_quiz_user_slots
  SET quiz_payload = NULL,
      quiz_id = NULL,
      bank_id = NULL,
      answered_at = now(),
      next_available_at = now() + refresh_interval_seconds * interval '1 second',
      refreshing = FALSE
  WHERE user_id = v_user_id AND tier = v_slot.tier;

  RETURN jsonb_build_object(
    'id', v_completion.id, 'quiz_id', v_completion.quiz_id, 'taker_id', v_completion.user_id,
    'taker_name', v_completion.taker_name, 'score', v_completion.score,
    'total_questions', v_completion.total_questions, 'rating', v_completion.rating,
    'feedback', v_completion.feedback, 'created_at', v_completion.created_at,
    'xp_awarded', v_quiz_xp, 'points_awarded', v_points_awarded,
    'total_points', COALESCE(v_total_points, 0), 'daily_completed', TRUE,
    'correct_answers', v_correct_answers
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.claim_daily_challenge_for(p_actor_uid TEXT, p_challenge_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() AT TIME ZONE 'UTC')::date;
  v_template RECORD;
  v_count INTEGER := 0;
  v_event_key TEXT;
  v_inserted INTEGER := 0;
  v_multiplier NUMERIC := 1.00;
  v_points INTEGER;
  v_coins INTEGER;
  v_total_points INTEGER;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_template FROM public.reward_challenge_templates WHERE id = p_challenge_id AND is_active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not found'; END IF;
  IF v_template.event_type = 'complete_quiz' THEN SELECT COUNT(*) INTO v_count FROM public.completions WHERE taker_id = v_user_id AND created_at::date = v_today;
  ELSIF v_template.event_type = 'score_80' THEN SELECT COUNT(*) INTO v_count FROM public.completions WHERE taker_id = v_user_id AND created_at::date = v_today AND total_questions > 0 AND score::numeric / total_questions::numeric >= 0.80;
  ELSIF v_template.event_type = 'perfect_score' THEN SELECT COUNT(*) INTO v_count FROM public.completions WHERE taker_id = v_user_id AND created_at::date = v_today AND total_questions > 0 AND score >= total_questions;
  ELSIF v_template.event_type = 'create_quiz' THEN SELECT COUNT(*) INTO v_count FROM public.quizzes WHERE creator_id = v_user_id AND created_at::date = v_today;
  END IF;
  IF v_count < v_template.target THEN RAISE EXCEPTION 'Challenge is not complete yet'; END IF;
  v_event_key := 'daily_challenge:' || v_today || ':' || p_challenge_id;
  SELECT points_multiplier INTO v_multiplier FROM public.vip_tiers t JOIN public.user_reward_balances b ON b.vip_tier = t.id WHERE b.user_id = v_user_id;
  v_points := ROUND(v_template.points_reward * COALESCE(v_multiplier, 1.00));
  v_coins := v_template.coins_reward;
  INSERT INTO public.reward_points_ledger(user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (v_user_id, v_points, 'daily_challenge', v_event_key, p_challenge_id, jsonb_build_object('date', v_today, 'coins', v_coins)) ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;
  IF v_inserted = 0 THEN RETURN jsonb_build_object('claimed', false, 'challenge_id', p_challenge_id, 'message', 'Already claimed'); END IF;
  INSERT INTO public.user_reward_balances(user_id, points, level, vip_tier) VALUES (v_user_id, v_points, public.reward_level_for_points(v_points), public.vip_tier_for_points(v_points)) ON CONFLICT (user_id) DO UPDATE SET points = public.user_reward_balances.points + v_points, coins = public.user_reward_balances.coins + v_coins, level = public.reward_level_for_points(public.user_reward_balances.points + v_points), vip_tier = public.vip_tier_for_points(public.user_reward_balances.points + v_points), vip_updated_at = now(), updated_at = now();
  SELECT points INTO v_total_points FROM public.user_reward_balances WHERE user_id = v_user_id;
  RETURN jsonb_build_object('claimed', true, 'challenge_id', p_challenge_id, 'points', v_points, 'coins', v_coins, 'total_points', v_total_points);
END;
$$;

CREATE OR REPLACE FUNCTION public.refresh_current_weekly_tasks_for(p_actor_uid TEXT)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_week_start DATE := date_trunc('week', timezone('UTC', now()))::date;
  v_completed_quizzes INTEGER := 0;
  v_high_scores INTEGER := 0;
  v_created_quizzes INTEGER := 0;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;

  INSERT INTO public.user_weekly_task_progress (user_id, week_start, task_id)
  SELECT v_user_id, v_week_start, template.id
  FROM public.weekly_task_templates AS template
  WHERE template.is_active = true
  ON CONFLICT (user_id, week_start, task_id) DO NOTHING;

  SELECT COUNT(*)::integer INTO v_completed_quizzes
  FROM public.completions
  WHERE taker_id::text = v_user_id AND created_at >= v_week_start;

  SELECT COUNT(*)::integer INTO v_high_scores
  FROM public.completions
  WHERE taker_id::text = v_user_id
    AND created_at >= v_week_start
    AND total_questions > 0
    AND score::numeric / total_questions::numeric >= 0.80;

  SELECT COUNT(*)::integer INTO v_created_quizzes
  FROM public.quizzes
  WHERE creator_id::text = v_user_id AND created_at >= v_week_start;

  UPDATE public.user_weekly_task_progress AS progress
  SET
    progress = LEAST(template.target, CASE template.event_type
      WHEN 'quiz_completion' THEN v_completed_quizzes
      WHEN 'high_score' THEN v_high_scores
      WHEN 'quiz_creation' THEN v_created_quizzes
      ELSE 0
    END),
    completed_at = CASE
      WHEN LEAST(template.target, CASE template.event_type
        WHEN 'quiz_completion' THEN v_completed_quizzes
        WHEN 'high_score' THEN v_high_scores
        WHEN 'quiz_creation' THEN v_created_quizzes
        ELSE 0
      END) >= template.target AND progress.completed_at IS NULL THEN now()
      ELSE progress.completed_at
    END,
    updated_at = now()
  FROM public.weekly_task_templates AS template
  WHERE progress.user_id = v_user_id
    AND progress.week_start = v_week_start
    AND progress.task_id = template.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_current_weekly_tasks_for(p_actor_uid TEXT)
RETURNS TABLE (
  id TEXT,
  name TEXT,
  name_ar TEXT,
  description TEXT,
  description_ar TEXT,
  event_type TEXT,
  target INTEGER,
  points_reward INTEGER,
  coins_reward INTEGER,
  icon TEXT,
  sort_order INTEGER,
  progress INTEGER,
  completed_at TIMESTAMPTZ,
  claimed_at TIMESTAMPTZ
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_week_start DATE := date_trunc('week', timezone('UTC', now()))::date;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;

  PERFORM public.refresh_current_weekly_tasks_for(p_actor_uid);

  RETURN QUERY
  SELECT template.id, template.name, template.name_ar, template.description, template.description_ar,
    template.event_type, template.target, template.points_reward, template.coins_reward,
    template.icon, template.sort_order, progress.progress, progress.completed_at, progress.claimed_at
  FROM public.weekly_task_templates AS template
  JOIN public.user_weekly_task_progress AS progress
    ON progress.task_id = template.id
    AND progress.user_id = v_user_id
    AND progress.week_start = v_week_start
  WHERE template.is_active = true
  ORDER BY template.sort_order, template.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_weekly_task_for(p_actor_uid TEXT, p_task_id TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_week_start DATE := date_trunc('week', timezone('UTC', now()))::date;
  v_task RECORD;
  v_rows INTEGER := 0;
  v_event_key TEXT;
  v_total_points INTEGER;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;
  IF p_task_id IS NULL OR char_length(trim(p_task_id)) = 0 OR char_length(p_task_id) > 100 THEN
    RAISE EXCEPTION 'Invalid task';
  END IF;

  PERFORM public.refresh_current_weekly_tasks_for(p_actor_uid);

  SELECT template.*, progress.progress, progress.claimed_at
  INTO v_task
  FROM public.user_weekly_task_progress AS progress
  JOIN public.weekly_task_templates AS template ON template.id = progress.task_id
  WHERE progress.user_id = v_user_id
    AND progress.week_start = v_week_start
    AND progress.task_id = p_task_id
    AND template.is_active = true
  FOR UPDATE OF progress;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Task not found';
  END IF;
  IF v_task.claimed_at IS NOT NULL THEN
    RETURN jsonb_build_object('claimed', false, 'reason', 'already_claimed');
  END IF;
  IF v_task.progress < v_task.target THEN
    RETURN jsonb_build_object('claimed', false, 'reason', 'not_complete', 'progress', v_task.progress, 'target', v_task.target);
  END IF;

  v_event_key := format('weekly_task:%s:%s', v_week_start, v_task.id);
  INSERT INTO public.reward_points_ledger (user_id, points, coins, event_type, event_key, reference_id, metadata)
  VALUES (v_user_id, v_task.points_reward, v_task.coins_reward, 'weekly_task', v_event_key, v_task.id,
    jsonb_build_object('task_id', v_task.id, 'task_name', v_task.name, 'task_name_ar', v_task.name_ar, 'week_start', v_week_start))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;

  IF v_rows = 0 THEN
    UPDATE public.user_weekly_task_progress
      SET claimed_at = coalesce(claimed_at, now()), updated_at = now()
      WHERE user_id = v_user_id AND week_start = v_week_start AND task_id = v_task.id;
    RETURN jsonb_build_object('claimed', false, 'reason', 'already_claimed');
  END IF;

  INSERT INTO public.user_reward_balances (user_id, points, coins, level)
  VALUES (v_user_id, v_task.points_reward, v_task.coins_reward, public.reward_level_for_points(v_task.points_reward))
  ON CONFLICT (user_id) DO UPDATE SET
    points = public.user_reward_balances.points + EXCLUDED.points,
    coins = public.user_reward_balances.coins + EXCLUDED.coins,
    level = public.reward_level_for_points(public.user_reward_balances.points + EXCLUDED.points),
    updated_at = now();

  UPDATE public.user_weekly_task_progress
    SET claimed_at = now(), updated_at = now()
    WHERE user_id = v_user_id AND week_start = v_week_start AND task_id = v_task.id;

  INSERT INTO public.notifications (id, user_id, type, title, body, sender_name, is_read, created_at)
  VALUES (
    'notif-weekly-' || gen_random_uuid()::text,
    v_user_id,
    'weekly_task',
    'مكافأة مهمة أسبوعية',
    format('حصلت على %s نقطة و%s عملة مقابل إكمال «%s».', v_task.points_reward, v_task.coins_reward, v_task.name_ar),
    'QuizSpace',
    false,
    now()
  );

  SELECT points INTO v_total_points
  FROM public.user_reward_balances
  WHERE user_id = v_user_id;

  RETURN jsonb_build_object(
    'claimed', true,
    'points', v_task.points_reward,
    'coins', v_task.coins_reward,
    'total_points', coalesce(v_total_points, 0),
    'task_id', v_task.id
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_weekly_vip_leaderboard_for(p_actor_uid TEXT)
RETURNS TABLE (
  leaderboard_rank BIGINT,
  user_id TEXT,
  display_name TEXT,
  photo_url TEXT,
  vip_tier TEXT,
  weekly_points INTEGER,
  is_me BOOLEAN
)
LANGUAGE plpgsql AS $$
DECLARE
  v_week_start DATE := date_trunc('week', (now() AT TIME ZONE 'UTC')::date)::date;
BEGIN
  RETURN QUERY
  WITH weekly_scores AS (
    SELECT
      l.user_id,
      SUM(l.points)::INTEGER AS weekly_points
    FROM public.reward_points_ledger l
    INNER JOIN public.user_reward_balances b ON b.user_id = l.user_id
    WHERE l.created_at >= v_week_start::timestamp
      AND l.created_at < (v_week_start + 7)::timestamp
      AND b.vip_tier <> 'none'
      AND l.points > 0
    GROUP BY l.user_id
  ), ranked AS (
    SELECT
      ROW_NUMBER() OVER (ORDER BY ws.weekly_points DESC, ws.user_id ASC) AS leaderboard_rank,
      ws.user_id,
      ws.weekly_points
    FROM weekly_scores ws
  )
  SELECT
      r.leaderboard_rank,
    r.user_id,
    COALESCE(NULLIF(TRIM(u.name), ''), 'Quiz Space Player') AS display_name,
    u.photo_url,
    b.vip_tier,
    r.weekly_points,
    (r.user_id = p_actor_uid) AS is_me
  FROM ranked r
  INNER JOIN public.users u ON u.uid = r.user_id
  INNER JOIN public.user_reward_balances b ON b.user_id = r.user_id
  WHERE r.leaderboard_rank <= 50 OR r.user_id = p_actor_uid
  ORDER BY r.leaderboard_rank
  LIMIT 51;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_daily_reward_box_for(p_actor_uid TEXT)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() at time zone 'Africa/Cairo')::date;
  v_next TIMESTAMPTZ;
  v_last DATE;
  v_last_at TIMESTAMPTZ;
  v_streak INTEGER := 0;
  v_day INTEGER;
  v_plan TEXT;
  v_is_diamond BOOLEAN := false;
  v_has_paid BOOLEAN := false;
  v_inserted INTEGER := 0;
  v_bonus INTEGER := 0;
  v_rarity TEXT;
  v_target NUMERIC;
  v_prize JSONB;
  v_type TEXT;
  v_amount INTEGER := 0;
  v_points INTEGER := 0;
  v_coins INTEGER := 0;
  v_item_id TEXT;
  v_item_name TEXT;
  v_days INTEGER;
  v_expires TIMESTAMPTZ;
  v_label TEXT;
  v_balance RECORD;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- The box reopens at the member's own midnight in Cairo, not 24 hours after the
  -- last open and not the UTC date. Every date below is a Cairo calendar date.
  v_next := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');

  INSERT INTO public.user_reward_balances (user_id, points, level, vip_tier)
  VALUES (v_user_id, 0, 1, 'none')
  ON CONFLICT (user_id) DO NOTHING;

  SELECT last_daily_claim, last_daily_claim_at, daily_streak, vip_tier
  INTO v_last, v_last_at, v_streak
  FROM public.user_reward_balances
  WHERE user_id = v_user_id
  FOR UPDATE;

  -- One box per Cairo calendar day. The row above is locked, so two taps that
  -- arrive together cannot both pass this check. A claim made earlier today in
  -- Cairo keeps the box shut until the next Cairo midnight, however the UTC date
  -- reads, and a claim made yesterday reopens it at midnight even if that was
  -- only a few hours ago.
  IF v_last_at IS NOT NULL THEN
    v_last := (v_last_at at time zone 'Africa/Cairo')::date;
  END IF;

  IF v_last_at IS NOT NULL AND v_last >= v_today THEN
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', v_next
    );
  END IF;

  IF v_last = v_today - 1 THEN
    v_streak := greatest(1, v_streak + 1);
  ELSE
    v_streak := 1;
  END IF;
  v_day := ((v_streak - 1) % 7) + 1;

  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;
  -- Active paid access at draw time. The week of Diamond is only for a member who
  -- has none: a paying member's own expiry is never rewritten or extended by a box.
  v_has_paid := EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.uid = v_user_id
      AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
  );
  v_is_diamond := lower(coalesce(v_plan, '')) = 'diamond'
    AND EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = v_user_id
        AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    );

  -- Rarity, rolled from the same weights the box prints. The seventh consecutive
  -- day removes ordinary from the roll, which is the streak boost: it cannot come
  -- back ordinary, and gold keeps its share of what is left.
  SELECT random() * sum((w ->> 'weight')::numeric)
  INTO v_target
  FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) AS w
  WHERE v_day <> 7 OR (w ->> 'rarity') <> 'ordinary';

  SELECT w ->> 'rarity' INTO v_rarity
  FROM (
    SELECT w, sum((w ->> 'weight')::numeric) OVER (ORDER BY ord) AS running
    FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) WITH ORDINALITY AS t(w, ord)
    WHERE v_day <> 7 OR (w ->> 'rarity') <> 'ordinary'
  ) AS weighted_rarity
  WHERE weighted_rarity.running >= v_target
  ORDER BY weighted_rarity.running
  LIMIT 1;

  -- Prize inside the rarity, weighted. The target is drawn once, outside the
  -- candidate rows, so every row is measured against the same number.
  SELECT random() * sum((p ->> 'weight')::numeric)
  INTO v_target
  FROM jsonb_array_elements(public.daily_reward_box_prizes()) AS t(p)
  WHERE p ->> 'rarity' = v_rarity
    AND NOT (v_has_paid AND (p ->> 'id') = 'membership_7d');

  SELECT p INTO v_prize
  FROM (
    SELECT p, sum((p ->> 'weight')::numeric) OVER (ORDER BY ord) AS running
    FROM jsonb_array_elements(public.daily_reward_box_prizes()) WITH ORDINALITY AS t(p, ord)
    WHERE p ->> 'rarity' = v_rarity
      AND NOT (v_has_paid AND (p ->> 'id') = 'membership_7d')
  ) AS weighted
  WHERE weighted.running >= v_target
  ORDER BY weighted.running
  LIMIT 1;

  v_type := v_prize ->> 'type';

  IF v_type = 'coins' THEN
    v_coins := (v_prize ->> 'amount')::integer;
    v_amount := v_coins;
    SELECT daily_coin_bonus INTO v_bonus
    FROM public.vip_tiers
    WHERE id = (SELECT vip_tier FROM public.user_reward_balances WHERE user_id = v_user_id);
    v_coins := v_coins + coalesce(v_bonus, 0);
    v_label := 'كيس عملات: ' || v_coins::text;
  ELSIF v_type = 'points' THEN
    v_points := (v_prize ->> 'amount')::integer;
    v_amount := v_points;
    v_label := 'نقاط: ' || v_points::text;
  ELSIF v_type = 'membership' AND v_has_paid THEN
    -- Belt and braces: the roll above already excludes it for a paying member.
    v_type := 'points';
    v_points := 1500;
    v_amount := v_points;
    v_label := 'نقاط: ' || v_points::text;
  ELSIF v_type = 'membership' THEN
    v_days := coalesce((v_prize ->> 'days')::integer, 7);
    v_expires := now() + make_interval(days => v_days);
    INSERT INTO public.reward_membership_grants (
      user_id, claim_date, expires_at,
      previous_plan_id, previous_plan_name, previous_is_premium,
      previous_renewal_date, previous_premium_until
    )
    SELECT v_user_id, v_today, v_expires,
      u.plan_id, u.plan_name, coalesce(u.is_premium, false),
      u.renewal_date, u.premium_until
    FROM public.users u WHERE u.uid = v_user_id
    ON CONFLICT (user_id, claim_date) DO NOTHING;

    PERFORM set_config('app.allow_subscription_update', 'on', true);
    UPDATE public.users
    SET
      is_premium = true,
      plan_id = 'diamond',
      plan_name = 'Diamond',
      renewal_date = greatest(coalesce(renewal_date, now()), now()) + make_interval(days => v_days),
      premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => v_days),
      updated_at = now()
    WHERE uid = v_user_id;

    v_label := 'أسبوع باقة Diamond';
  ELSIF v_type = 'frame' THEN
    IF v_rarity = 'ordinary' THEN
      v_days := CASE
        WHEN random() < 0.40 THEN 1
        WHEN random() < 0.667 THEN 2
        WHEN random() < 0.889 THEN 3
        ELSE 7
      END;
      SELECT id, name_ar INTO v_item_id, v_item_name
      FROM public.reward_store_items
      WHERE item_type = 'frame' AND is_active = true
        AND price_points <= 1200
        AND min_plan = 'free'
      ORDER BY
        (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
        random()
      LIMIT 1;
    ELSE
      -- Permanent for frames the store prices at 1200 or less; a 30-day rental
      -- may draw a higher-priced frame. Diamond-only frames join the pool only
      -- when the winner is a Diamond member at draw time.
      IF random() < 0.5 THEN
        SELECT id, name_ar INTO v_item_id, v_item_name
        FROM public.reward_store_items
        WHERE item_type = 'frame' AND is_active = true
          AND (
            (price_points <= 1200 AND (min_plan = 'free' OR (min_plan = 'diamond' AND v_is_diamond)))
          )
        ORDER BY
          (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
          random()
        LIMIT 1;
      ELSE
        v_days := 30;
        SELECT id, name_ar INTO v_item_id, v_item_name
        FROM public.reward_store_items
        WHERE item_type = 'frame' AND is_active = true
          AND (min_plan = 'free' OR (min_plan = 'diamond' AND v_is_diamond))
        ORDER BY
          (id IN (SELECT item_id FROM public.reward_inventory WHERE user_id = v_user_id)) ASC,
          random()
        LIMIT 1;
      END IF;
    END IF;

    IF v_item_id IS NULL THEN
      -- No frame left to give: the box pays its diamond points value instead of
      -- a prize that would do nothing.
      v_type := 'points';
      v_points := CASE WHEN v_rarity = 'diamond' THEN 1500 ELSE 40 END;
      v_label := 'نقاط: ' || v_points::text;
    ELSE
      PERFORM public.grant_frame_reward(v_user_id, v_item_id, v_days, 'daily_gift');
      v_label := coalesce(v_item_name, v_item_id) ||
        CASE WHEN v_days IS NULL THEN ' (دائم)' ELSE ' (' || v_days::text || ' أيام)' END;
    END IF;
  END IF;

  INSERT INTO public.daily_gift_claims (
    user_id, claim_date, day_number, points_reward, coins_reward,
    rarity, item_id, item_duration_days, rolls
  )
  VALUES (v_user_id, v_today, v_day, v_points, v_coins, v_rarity, v_item_id, v_days, 1)
  ON CONFLICT (user_id, claim_date) DO NOTHING;
  GET DIAGNOSTICS v_inserted = row_count;

  IF v_inserted = 0 THEN
    -- The ledger already holds a row for this Cairo date. The gate above cannot
    -- let this member's own claim reach here, so another path wrote it: report the
    -- wait instead of paying twice.
    RETURN jsonb_build_object(
      'claimed', false,
      'claim_date', v_today,
      'streak', v_streak,
      'next_available_at', v_next
    );
  END IF;

  INSERT INTO public.reward_points_ledger (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (
    v_user_id, v_points, 'daily_reward_box', 'daily_reward_box:' || v_today, v_today::text,
    jsonb_build_object('rarity', v_rarity, 'prize', v_prize ->> 'id', 'coins', v_coins, 'item_id', v_item_id)
  );

  UPDATE public.user_reward_balances
  SET
    points = points + v_points,
    coins = coins + v_coins,
    daily_streak = v_streak,
    last_daily_claim = v_today,
    last_daily_claim_at = now(),
    level = public.reward_level_for_points(points + v_points),
    vip_tier = public.vip_tier_for_points(points + v_points),
    vip_updated_at = now(),
    updated_at = now()
  WHERE user_id = v_user_id
  RETURNING points, coins, level INTO v_balance;

  RETURN jsonb_build_object(
    'claimed', true,
    'claim_date', v_today,
    'day_number', v_day,
    'streak', v_streak,
    'rarity', v_rarity,
    'prize', jsonb_build_object(
      'id', v_prize ->> 'id',
      'type', v_type,
      'amount', v_amount,
      'points', v_points,
      'coins', v_coins,
      'item_id', v_item_id,
      'item_name', v_item_name,
      'duration_days', v_days,
      'label', v_label
    ),
    'balance', jsonb_build_object('points', v_balance.points, 'coins', v_balance.coins, 'level', v_balance.level),
    'next_available_at', v_next
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.daily_reward_box_status_for(p_actor_uid TEXT)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_today DATE := (now() at time zone 'Africa/Cairo')::date;
  v_next TIMESTAMPTZ;
  v_last_at TIMESTAMPTZ;
  v_locked BOOLEAN := false;
  v_claim public.daily_gift_claims%ROWTYPE;
  v_streak INTEGER := 0;
  v_plan TEXT;
BEGIN
  IF v_user_id IS NULL OR v_user_id = '' THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  v_next := (((now() at time zone 'Africa/Cairo')::date + 1)::timestamp at time zone 'Africa/Cairo');

  SELECT daily_streak INTO v_streak FROM public.user_reward_balances WHERE user_id = v_user_id;
  SELECT plan_id INTO v_plan FROM public.users WHERE uid = v_user_id;

  -- One box per Cairo calendar day. The gate is the Cairo date of the member's
  -- own last claim against the Cairo date now: a claim at 23:50 keeps the box shut
  -- at 00:10 and opens it again at the next midnight.
  SELECT last_daily_claim_at INTO v_last_at
  FROM public.user_reward_balances
  WHERE user_id = v_user_id;

  v_locked := v_last_at IS NOT NULL
    AND (v_last_at at time zone 'Africa/Cairo')::date >= v_today;

  SELECT * INTO v_claim
  FROM public.daily_gift_claims
  WHERE user_id = v_user_id
  ORDER BY created_at DESC
  LIMIT 1;

  RETURN jsonb_build_object(
    'claimed_today', v_locked,
    'claim_date', v_today,
    'streak', coalesce(v_streak, 0),
    'plan_id', v_plan,
    'next_available_at', CASE
      WHEN v_locked THEN v_next
      ELSE now()
    END,
    'prize', CASE WHEN v_locked AND v_claim.id IS NOT NULL THEN jsonb_build_object(
      'rarity', v_claim.rarity,
      'item_id', v_claim.item_id,
      'duration_days', v_claim.item_duration_days,
      'points', v_claim.points_reward,
      'coins', v_claim.coins_reward
    ) ELSE NULL END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.daily_reward_box_odds_for(p_actor_uid TEXT)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := p_actor_uid;
  v_has_paid BOOLEAN := false;
BEGIN
  -- The odds a member is shown are the odds the draw uses for them, and the week
  -- of Diamond is not in a paying member's draw at all.
  IF v_user_id IS NOT NULL AND v_user_id <> '' THEN
    SELECT EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.uid = v_user_id
        AND public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
    ) INTO v_has_paid;
  END IF;

  RETURN (
  WITH rarities AS (
    SELECT (r ->> 'rarity') AS rarity, (r ->> 'weight')::numeric AS weight
    FROM jsonb_array_elements(public.daily_reward_box_rarity_weights()) AS r
  ),
  rarity_total AS (
    SELECT sum(weight) AS total FROM rarities
  ),
  prizes AS (
    SELECT
      (p ->> 'rarity') AS rarity,
      (p ->> 'id') AS id,
      (p ->> 'type') AS type,
      (p ->> 'weight')::numeric AS weight
    FROM jsonb_array_elements(public.daily_reward_box_prizes()) AS p
    WHERE NOT (v_has_paid AND (p ->> 'id') = 'membership_7d')
  ),
  prize_total AS (
    SELECT rarity, sum(weight) AS total FROM prizes GROUP BY rarity
  )
  SELECT jsonb_build_object(
    'rarities', (
      SELECT jsonb_agg(
        jsonb_build_object(
          'rarity', rarities.rarity,
          'percent', round(rarities.weight * 100.0 / rarity_total.total, 1)
        )
        ORDER BY rarities.weight DESC
      )
      FROM rarities, rarity_total
    ),
    'prizes', (
      SELECT jsonb_agg(
        jsonb_build_object(
          'id', prizes.id,
          'rarity', prizes.rarity,
          'type', prizes.type,
          'percent', round(
            prizes.weight * 100.0 / prize_total.total
            * (SELECT weight FROM rarities WHERE rarities.rarity = prizes.rarity)
            / rarity_total.total,
            2
          )
        )
        ORDER BY prizes.rarity, prizes.weight DESC
      )
      FROM prizes
      JOIN prize_total ON prize_total.rarity = prizes.rarity
      CROSS JOIN rarity_total
    )
  )
  );
END;
$$;

-- Service role only: the Edge function is the one caller, and it passes
-- the uid it resolved from the verified Firebase token, never a value
-- from the request body.
REVOKE ALL ON FUNCTION public.mobile_rate_limit_hit(TEXT, TEXT, INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.quizspace_resolve_daily_quiz_tier_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_user_daily_quiz_slot_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_user_daily_quiz_refresh_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.finalize_user_daily_quiz_refresh_for(TEXT, JSONB) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.release_user_daily_quiz_refresh_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.complete_user_daily_quiz_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.submit_user_daily_quiz_attempt_for(TEXT, TEXT, TEXT, JSONB, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_daily_challenge_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refresh_current_weekly_tasks_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_current_weekly_tasks_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_weekly_task_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_weekly_vip_leaderboard_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_daily_reward_box_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.daily_reward_box_status_for(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.daily_reward_box_odds_for(TEXT) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.mobile_rate_limit_hit(TEXT, TEXT, INTEGER, INTEGER) TO service_role;
GRANT EXECUTE ON FUNCTION public.quizspace_resolve_daily_quiz_tier_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_user_daily_quiz_slot_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_user_daily_quiz_refresh_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.finalize_user_daily_quiz_refresh_for(TEXT, JSONB) TO service_role;
GRANT EXECUTE ON FUNCTION public.release_user_daily_quiz_refresh_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.complete_user_daily_quiz_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.submit_user_daily_quiz_attempt_for(TEXT, TEXT, TEXT, JSONB, INTEGER, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_daily_challenge_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.refresh_current_weekly_tasks_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_current_weekly_tasks_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_weekly_task_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_weekly_vip_leaderboard_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_daily_reward_box_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_status_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.daily_reward_box_odds_for(TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';

-- =====================================================================
-- القسم 8: 20261213220000_billing_for_the_app.sql
-- الاشتراكات والعروض وطلبات المتجر النقدية
-- =====================================================================

-- الاشتراكات والعروض وطلبات المتجر النقدية في التطبيق (Parity: Billing/Money)
--
-- التطبيق لا يملك جلسة Supabase: يسجّل الدخول بـ Firebase، ودالة الحافة
-- mobile-firebase-session-v2 تستخرج معرّف العضو من الرمز الموثّق ثم تنادي
-- الدوال أدناه بدور الخدمة (service_role). كل دالة هنا هي توأم دالة الموقع
-- نفسها مع تغيير واحد: العضو يصل كمعامل p_actor_uid بدل قراءته من
-- auth.uid()، حتى لا تختلف قواعد التفعيل والكوبون والطلبات بين الموقع
-- والتطبيق أبدًا.
--
-- المصادر (أحدث تعريف متتبَّع لكل دالة):
--   redeem_coupon_for_user_v2     20261110212423 (+ تسجيل الاستخدام مضمّنًا
--                                 لأن record_coupon_usage تشترط auth.uid())
--   create_reward_points_order    20260728 (تقوية 20260823)
--   get_my_membership_status      20260912
--
-- أي دالة تستقبل معرّف العضو وتكون قابلة للنداء من anon/authenticated هي
-- ثغرة انتحال، لذا كل الدوال هنا لدور الخدمة فقط.
--
-- أعمدة وجهات الدفع الخاصة بالاشتراكات تُضاف فارغة عمدًا: لا تُكتب أي
-- بيانات دفع حقيقية في الكود أو الهجرة. المالك يملأ القيم مرة واحدة من
-- لوحة الإدارة/SQL (billing_instapay_handle / billing_instapay_link /
-- billing_vodafone_number في صف reward_payment_settings الافتراضي)؛ وإن
-- بقيت فارغة تعود الدالة لوجهات متجر المكافآت نفسها، وإن فرغت كلها يعرض
-- التطبيق باب الموقع بصدق بدل اختراع وجهة.
--
-- تطبيق يدوي من المالك مثل باقي ملفات 20261213*. قبل التطبيق: قراءات
-- الاشتراكات تعمل من الجداول مباشرة عبر الحافة، وتفعيل كوبون ١٠٠٪ وطلبات
-- باقات النقاط النقدية تجيب not_available فيعرض التطبيق السبب وباب الموقع،
-- ولا يدّعي نجاحًا لم يحدث. الهجرة قابلة لإعادة التشغيل (idempotent).

-- ---------------------------------------------------------------------------
-- 1) أعمدة جديدة: وجهات دفع الاشتراكات + مفتاح عدم التكرار للطلبات
-- ---------------------------------------------------------------------------

ALTER TABLE public.reward_payment_settings
  ADD COLUMN IF NOT EXISTS billing_instapay_handle TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS billing_instapay_link TEXT,
  ADD COLUMN IF NOT EXISTS billing_vodafone_number TEXT NOT NULL DEFAULT '';

-- مفتاح يولّده العميل لكل محاولة إرسال: إعادة المحاولة على شبكة ضعيفة
-- تعيد الطلب المخزّن نفسه بدل كتابة طلب ثانٍ.
ALTER TABLE public.premium_requests
  ADD COLUMN IF NOT EXISTS client_request_id TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS premium_requests_client_request_idx
  ON public.premium_requests (user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;

ALTER TABLE public.reward_store_orders
  ADD COLUMN IF NOT EXISTS client_request_id TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS reward_store_orders_client_request_idx
  ON public.reward_store_orders (user_id, client_request_id)
  WHERE client_request_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 2) حالة العضوية لعضو بعينه (توأم get_my_membership_status)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_my_membership_status_for(p_actor_uid TEXT)
RETURNS TABLE (
  is_premium BOOLEAN,
  plan_id TEXT,
  plan_name TEXT,
  is_lifetime BOOLEAN,
  is_founder BOOLEAN,
  renewal_date TIMESTAMPTZ,
  membership_status TEXT,
  is_expired BOOLEAN
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  RETURN QUERY
  SELECT
    public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date),
    u.plan_id,
    CASE WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
      THEN u.plan_name ELSE 'Free' END,
    u.is_lifetime,
    u.is_founder,
    u.renewal_date,
    CASE
      WHEN NOT COALESCE(u.is_premium, false) THEN 'free'
      WHEN public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date) THEN 'active'
      ELSE 'expired'
    END,
    COALESCE(u.is_premium, false) AND NOT public.effective_membership_active(u.is_premium, u.is_lifetime, u.is_founder, u.renewal_date)
  FROM public.users u
  WHERE u.uid = p_actor_uid;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3) تفعيل كوبون ١٠٠٪ فورًا (توأم redeem_coupon_for_user_v2)
--    جسم الدالة الأصلية كما هو، مع تضمين تسجيل الاستخدام لأن
--    record_coupon_usage تشترط auth.uid() = p_user_id ولا جلسة هنا.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.redeem_coupon_for_user_for(
  p_actor_uid TEXT,
  p_coupon_id TEXT,
  p_plan_id TEXT,
  p_order_id TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_coupon public.coupon_codes%ROWTYPE;
  v_plan public.subscription_plans%ROWTYPE;
  v_user public.users%ROWTYPE;
  v_usage_id TEXT;
  v_start_at TIMESTAMPTZ;
  v_renewal_date TIMESTAMPTZ;
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;

  SELECT * INTO v_coupon
  FROM public.coupon_codes
  WHERE id = trim(p_coupon_id)
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Coupon not found'; END IF;
  IF NOT v_coupon.is_active OR (v_coupon.expiry_date IS NOT NULL AND v_coupon.expiry_date <= now()) THEN
    RAISE EXCEPTION 'Coupon is inactive or expired';
  END IF;
  IF v_coupon.discount_percent <> 100 THEN
    RAISE EXCEPTION 'Only fully discounted coupons can activate a membership';
  END IF;
  IF v_coupon.used_count >= v_coupon.max_uses THEN RAISE EXCEPTION 'Coupon usage limit reached'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.coupon_usages
    WHERE coupon_id = v_coupon.id AND user_id = p_actor_uid
  ) THEN
    RAISE EXCEPTION 'User has already used this coupon';
  END IF;

  SELECT * INTO v_plan
  FROM public.subscription_plans
  WHERE id = trim(p_plan_id) AND is_active = TRUE AND is_lifetime = FALSE
  FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Subscription plan is unavailable'; END IF;

  IF COALESCE(NULLIF(trim(v_coupon.applicable_plans), ''), '') <> ''
     AND NOT EXISTS (
       SELECT 1
       FROM unnest(string_to_array(lower(v_coupon.applicable_plans), ',')) AS allowed(plan)
       WHERE trim(allowed.plan) = lower(v_plan.id)
     ) THEN
    RAISE EXCEPTION 'Coupon is not valid for this plan';
  END IF;

  SELECT * INTO v_user
  FROM public.users
  WHERE uid = p_actor_uid
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'User profile not found'; END IF;

  IF COALESCE(v_user.is_lifetime,FALSE) OR COALESCE(v_user.is_founder,FALSE) THEN
    RAISE EXCEPTION 'Lifetime and founder memberships cannot be replaced by a coupon';
  END IF;

  IF public.effective_membership_active(
    v_user.is_premium,v_user.is_lifetime,v_user.is_founder,v_user.renewal_date
  ) AND v_user.renewal_date IS NULL THEN
    RAISE EXCEPTION 'An indefinite active membership cannot be replaced by a coupon';
  END IF;

  IF public.effective_membership_active(
    v_user.is_premium,v_user.is_lifetime,v_user.is_founder,v_user.renewal_date
  ) THEN
    v_start_at := GREATEST(now(),v_user.renewal_date);
  ELSE
    v_start_at := now();
  END IF;
  v_renewal_date := v_start_at + make_interval(months => GREATEST(1,v_plan.duration_months));

  PERFORM set_config('app.allow_subscription_update','on',TRUE);

  -- تسجيل الاستخدام (نفس فحوص record_coupon_usage، تحت قفل صف الكوبون).
  v_usage_id := 'cu_' || extract(epoch from clock_timestamp())::bigint
    || '_' || substr(md5(random()::text), 1, 8);
  INSERT INTO public.coupon_usages (id, coupon_id, user_id, discount_percent, plan_id, order_id)
  VALUES (v_usage_id, v_coupon.id, p_actor_uid, v_coupon.discount_percent, v_plan.id,
          NULLIF(trim(p_order_id),''));
  UPDATE public.coupon_codes SET used_count = used_count + 1 WHERE id = v_coupon.id;

  UPDATE public.users
  SET is_premium = TRUE,
      plan_name = v_plan.name,
      plan_id = v_plan.id,
      is_lifetime = FALSE,
      is_founder = FALSE,
      renewal_date = v_renewal_date,
      updated_at = now()
  WHERE uid = p_actor_uid;

  RETURN v_usage_id;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) طلب باقة نقاط نقدًا (توأم create_reward_points_order)
--    المبلغ والنقاط من صف العنصر في قاعدة البيانات، لا من العميل أبدًا.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_reward_points_order_for(
  p_actor_uid TEXT,
  p_item_id TEXT,
  p_payment_method TEXT,
  p_payment_reference TEXT DEFAULT NULL,
  p_receipt_url TEXT DEFAULT NULL,
  p_client_request_id TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql AS $$
DECLARE
  v_item public.reward_store_items%ROWTYPE;
  v_order public.reward_store_orders%ROWTYPE;
BEGIN
  IF p_actor_uid IS NULL OR trim(p_actor_uid) = '' THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  -- إعادة محاولة بنفس المفتاح تعيد الطلب المخزّن بدل طلب ثانٍ.
  IF NULLIF(trim(COALESCE(p_client_request_id, '')), '') IS NOT NULL THEN
    SELECT * INTO v_order FROM public.reward_store_orders
    WHERE user_id = p_actor_uid AND client_request_id = trim(p_client_request_id);
    IF FOUND THEN
      RETURN jsonb_build_object('success', true, 'order_id', v_order.id,
        'status', v_order.status, 'amount_egp', v_order.amount_egp,
        'reward_points', v_order.amount_points, 'deduplicated', true);
    END IF;
  END IF;
  IF p_item_id IS NULL OR length(trim(p_item_id)) = 0 OR length(p_item_id) > 100 THEN
    RAISE EXCEPTION 'Invalid store item';
  END IF;
  IF p_payment_method NOT IN ('vodafone_cash', 'instapay') THEN
    RAISE EXCEPTION 'Unsupported payment method';
  END IF;
  IF p_payment_reference IS NOT NULL AND length(trim(p_payment_reference)) > 200 THEN
    RAISE EXCEPTION 'Payment reference is too long';
  END IF;
  IF p_receipt_url IS NOT NULL AND length(p_receipt_url) > 1500000 THEN
    RAISE EXCEPTION 'Receipt is too large';
  END IF;
  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = trim(p_item_id) AND is_active = true AND item_type = 'points_bundle';
  IF NOT FOUND THEN RAISE EXCEPTION 'Points bundle not found'; END IF;
  INSERT INTO public.reward_store_orders
    (user_id, item_id, order_type, amount_points, amount_egp, payment_method,
     payment_reference, receipt_url, client_request_id)
  VALUES (p_actor_uid, v_item.id, 'points_purchase', v_item.reward_points,
          v_item.price_egp, p_payment_method,
          NULLIF(trim(p_payment_reference), ''), p_receipt_url,
          NULLIF(trim(COALESCE(p_client_request_id, '')), ''))
  RETURNING * INTO v_order;
  RETURN jsonb_build_object('success', true, 'order_id', v_order.id,
    'status', v_order.status, 'amount_egp', v_order.amount_egp,
    'reward_points', v_item.reward_points);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

-- ---------------------------------------------------------------------------
-- 5) الصلاحيات: دور الخدمة فقط
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION public.get_my_membership_status_for(TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.redeem_coupon_for_user_for(TEXT, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_reward_points_order_for(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.get_my_membership_status_for(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.redeem_coupon_for_user_for(TEXT, TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_reward_points_order_for(TEXT, TEXT, TEXT, TEXT, TEXT, TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';

-- =====================================================================
-- القسم 9: 20261213230000_classroom_challenges_season_for_the_app.sql
-- تحديات الفصل والموسم التعليمي
-- =====================================================================

-- تبويبات الفصل الباقية (حزمة التكافؤ ٣، الجزء الثاني): توأم استلام مكافأة
-- تحدي الفصل واستلام مكافأة الموسم التعليمي، بصيغة تأخذ العضو صراحة.
--
-- ليه الملف ده موجود أصلًا؟ التطبيق معندوش جلسة Supabase: بيدخل بـ Firebase
-- ودالة Edge (mobile-firebase-session-v2) بتحلّ رقم العضو وبتنادي الدوال دي
-- بصلاحية service_role. دالتا الويب (claim_learning_class_challenge و
-- claim_learning_season_reward) بيقروا العضو من auth.uid() فمش هيشتغلوا من
-- التطبيق، واستلام المكافأة لازم يفضل ذرّيًا جوه قاعدة البيانات (تسجيل
-- الاستلام + منح النقط/العملات/الشارة في معاملة واحدة) عشان الاستلام
-- المكرر أو المنح النصفي مستحيل. بقية تبويبات الفصل (اختبارات، تكليفات،
-- ملفات، حضور، درجات، تقويم، إحصائيات، حصص، وقراءة/إنشاء التحديات
-- والموسم) كتابات وقراءات جداول مقيدة النطاق في Edge بنفس فحص العضوية
-- والدور، فمش محتاجة migration.
--
-- الجسم تحت هو جسم دالة الويب نفسه (آخر تعريف متعقّب: خط الأساس الموحّد
-- 20260728) بتغيير واحد بس: العضو بييجي في p_actor_uid بدل ما يتقرأ من
-- auth.uid(). بوابات الإكمال والعضوية والمتطلب والمنح زي ما هي، فالويب
-- والتطبيق عمرهم ما يدفعوا بشكل مختلف.
--
-- دالة بتاخد العضو كوسيط ومتاحة لـ anon/authenticated تبقى ثغرة انتحال،
-- فالدالتين service-role بس. تطبيق يدوي من المالك زي بقية ملفات
-- 20261213*. لحد ما يتطبق، إجراءات الاستلام في Edge بترد not_available
-- والتطبيق بيقول كده بصراحة بدل ما يمثل النجاح.
-- الملف آمن لإعادة التشغيل (create or replace + revoke/grant).

CREATE OR REPLACE FUNCTION public.claim_learning_class_challenge_for(
  p_actor_uid TEXT,
  p_challenge_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := nullif(trim(coalesce(p_actor_uid, '')), '');
  v_challenge public.learning_class_challenges%ROWTYPE;
  v_rows INTEGER := 0;
  v_reward JSONB;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_challenge FROM public.learning_class_challenges WHERE id = p_challenge_id FOR UPDATE;
  IF NOT FOUND OR NOT public.is_learning_class_member(v_challenge.class_id, v_user_id) THEN RAISE EXCEPTION 'Not authorized for this challenge'; END IF;
  IF v_challenge.completed_at IS NULL THEN RAISE EXCEPTION 'Challenge is not complete yet'; END IF;
  INSERT INTO public.learning_class_challenge_claims(challenge_id, user_id)
  VALUES (p_challenge_id, v_user_id) ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RETURN jsonb_build_object('claimed', false, 'message', 'Already claimed'); END IF;
  v_reward := public.grant_reward_points(v_user_id, v_challenge.reward_points, 'class_challenge', 'class_challenge:' || p_challenge_id::text, p_challenge_id::text, jsonb_build_object('class_id', v_challenge.class_id));
  RETURN jsonb_build_object('claimed', true, 'points', COALESCE((v_reward->>'points_awarded')::integer, 0));
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_learning_season_reward_for(
  p_actor_uid TEXT,
  p_season_id TEXT,
  p_choice_key TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id TEXT := nullif(trim(coalesce(p_actor_uid, '')), '');
  v_season public.seasons%ROWTYPE;
  v_choice public.learning_season_reward_choices%ROWTYPE;
  v_completed INTEGER := 0;
  v_reward JSONB;
  v_rows INTEGER := 0;
BEGIN
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_season FROM public.seasons WHERE id = p_season_id AND is_active = true AND is_archived = false AND start_date <= now() AND end_date >= now();
  IF NOT FOUND THEN RAISE EXCEPTION 'Season is not active'; END IF;
  SELECT * INTO v_choice FROM public.learning_season_reward_choices WHERE season_id = p_season_id AND choice_key = p_choice_key AND is_active = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'Reward choice not found'; END IF;
  SELECT COUNT(*)::integer INTO v_completed FROM public.completions WHERE taker_id = v_user_id AND created_at >= v_season.start_date AND created_at <= v_season.end_date;
  IF v_completed < v_choice.required_quizzes THEN RAISE EXCEPTION 'Season requirement is not complete'; END IF;
  INSERT INTO public.learning_season_reward_claims(season_id, user_id, choice_key) VALUES (p_season_id, v_user_id, p_choice_key) ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN RETURN jsonb_build_object('claimed', false, 'message', 'A season reward was already selected'); END IF;
  IF v_choice.reward_type = 'points' THEN
    v_reward := public.grant_reward_points(v_user_id, v_choice.reward_amount, 'season_reward', 'season_reward:' || p_season_id, p_season_id, jsonb_build_object('choice', p_choice_key));
  ELSIF v_choice.reward_type = 'coins' THEN
    v_reward := public.grant_reward_coins(v_user_id, v_choice.reward_amount, 'season_reward', 'season_reward:' || p_season_id, p_season_id, jsonb_build_object('choice', p_choice_key));
  ELSE
    INSERT INTO public.user_reward_badges(user_id, badge_id) VALUES (v_user_id, v_choice.reward_badge_id) ON CONFLICT DO NOTHING;
    INSERT INTO public.reward_points_ledger(user_id, points, event_type, event_key, reference_id, metadata)
    VALUES (v_user_id, 0, 'season_reward', 'season_reward:' || p_season_id, p_season_id, jsonb_build_object('choice', p_choice_key, 'badge_id', v_choice.reward_badge_id)) ON CONFLICT DO NOTHING;
    v_reward := jsonb_build_object('badge_id', v_choice.reward_badge_id);
  END IF;
  RETURN jsonb_build_object('claimed', true, 'choice', p_choice_key, 'reward', v_reward);
END;
$$;

REVOKE ALL ON FUNCTION public.claim_learning_class_challenge_for(TEXT, UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_learning_season_reward_for(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_learning_class_challenge_for(TEXT, UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_learning_season_reward_for(TEXT, TEXT, TEXT) TO service_role;

NOTIFY pgrst, 'reload schema';

-- =====================================================================
-- القسم 10: 20261214000000_community_dm_for_the_app.sql
-- المجتمع والرسائل المباشرة والحظر والإبلاغ
-- =====================================================================

-- المجتمع والرسائل المباشرة في التطبيق (Parity Pack 4)
-- =====================================================
-- التطبيق لا يملك جلسة Supabase: يدخل بـ Firebase، ودالة الحافة
-- (mobile-firebase-session-v2) تحلّ معرّف العضو من الرمز ثم تنادي هذه
-- الدوال بدور الخدمة. لذلك كل دالة هنا تستقبل العضو صراحة في
-- p_actor_uid بدل قراءته من auth.uid() كما تفعل نسخ الموقع، وجسمها هو
-- جسم نسخة الموقع نفسه بلا تغيير في القواعد:
--   * تعديل/حذف المنشور: صاحبه خلال دقيقتين، والمشرف في أي وقت،
--     والمشرف العام بلا حد زمني (20261012174500).
--   * التفاعلات الستة والإعجاب: تبديل ذرّي واحد لكل عضو ومنشور
--     (20261014104629 وخط الأساس الموحّد).
--   * حذف الرسالة: مرسلها فقط.
-- دالة تستقبل العضو وقابلة للنداء من anon/authenticated هي ثغرة انتحال،
-- فكل ما هنا لدور الخدمة فقط.
--
-- الموقع لا يملك إبلاغًا ولا حظرًا أصلًا (فجوة محتوى من المستخدمين)،
-- فهذا الملف يضيف الحد الأدنى لسلامة المحتوى: جدول بلاغات يصل
-- للمشرفين، وجدول حظر يمنع الرسائل ويخفي المنشورات بين الطرفين في
-- التطبيق. الموقع لا يقرأ الجدولين بعد؛ تطبيقهما على الموقع خطوة
-- لاحقة للمالك.
--
-- تطبيق يدوي من المالك مثل باقي ملفات 20261213*. قبل تطبيقه تردّ
-- إجراءات الحافة بـ not_available للحظر والإبلاغ والتعديل والتفاعل،
-- ويعمل الخلاصة والرسائل من الجداول الموجودة أصلًا. الملف آمن
-- لإعادة التشغيل (idempotent).

-- ---------------------------------------------------------------------
-- 1) الحظر: صف واحد لكل (حاظر، محظور). الحظر في اتجاه واحد يمنع
--    الرسائل في الاتجاهين ويخفي منشورات كل طرف عن الآخر في التطبيق.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_blocks (
  blocker_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked
  ON public.user_blocks (blocked_id);

ALTER TABLE public.user_blocks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.user_blocks FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) البلاغات: منشور أو رسالة أو عضو. بلاغ مفتوح واحد لكل عضو وهدف،
--    حتى لا يتحول الإبلاغ المتكرر إلى إغراق للمشرفين.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.content_reports (
  id TEXT PRIMARY KEY,
  reporter_id TEXT NOT NULL REFERENCES public.users(uid) ON DELETE CASCADE,
  target_type TEXT NOT NULL CHECK (target_type IN ('post', 'message', 'user')),
  target_id TEXT NOT NULL,
  target_user_id TEXT REFERENCES public.users(uid) ON DELETE SET NULL,
  reason TEXT NOT NULL CHECK (reason IN (
    'spam', 'harassment', 'hate', 'sexual', 'violence', 'scam', 'other'
  )),
  details TEXT NOT NULL DEFAULT '' CHECK (char_length(details) <= 1000),
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewed', 'dismissed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_content_reports_one_open
  ON public.content_reports (reporter_id, target_type, target_id)
  WHERE status = 'open';

CREATE INDEX IF NOT EXISTS idx_content_reports_open_created
  ON public.content_reports (created_at DESC)
  WHERE status = 'open';

ALTER TABLE public.content_reports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.content_reports FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) فهارس القراءة المرقّمة: الخلاصة والرسائل تُقرأ بمؤشر
--    (created_at, id) لا بتحميل الجدول كله كما يفعل الموقع.
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_community_posts_feed
  ON public.community_posts (created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_direct_messages_pair
  ON public.direct_messages (sender_id, receiver_id, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_direct_messages_unread
  ON public.direct_messages (receiver_id, is_read)
  WHERE is_read = false;

-- ---------------------------------------------------------------------
-- 4) توائم *_for لدوال الموقع المرتبطة بـ auth.uid().
--    فحص المشرف يقرأ users.is_admin مباشرة لأن current_user_is_admin()
--    تقرأ auth.uid() الذي لا يملكه دور الخدمة.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.community_actor_is_admin(p_actor_uid TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_actor_uid = '00000000-0000-4000-8000-000000000001'
      OR EXISTS (
        SELECT 1 FROM public.users
        WHERE uid = p_actor_uid AND is_admin = true
      );
$$;

CREATE OR REPLACE FUNCTION public.update_community_post_for(
  p_actor_uid TEXT,
  p_post_id TEXT,
  p_text TEXT
)
RETURNS public.community_posts
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_post public.community_posts;
  v_admin BOOLEAN;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_post_id IS NULL OR char_length(trim(p_post_id)) = 0 THEN
    RAISE EXCEPTION 'Invalid post';
  END IF;
  IF p_text IS NULL OR char_length(trim(p_text)) NOT BETWEEN 1 AND 5000 THEN
    RAISE EXCEPTION 'Post text must contain between 1 and 5000 characters';
  END IF;
  v_admin := public.community_actor_is_admin(p_actor_uid);

  SELECT * INTO v_post
  FROM public.community_posts
  WHERE id = p_post_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Post not found';
  END IF;

  IF NOT v_admin AND v_post.author_id <> p_actor_uid THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF NOT v_admin AND v_post.created_at < now() - interval '2 minutes' THEN
    RAISE EXCEPTION 'The edit window has expired';
  END IF;

  UPDATE public.community_posts
  SET text = trim(p_text), updated_at = now()
  WHERE id = p_post_id
  RETURNING * INTO v_post;
  RETURN v_post;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_community_post_for(
  p_actor_uid TEXT,
  p_post_id TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_post public.community_posts;
  v_admin BOOLEAN;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  v_admin := public.community_actor_is_admin(p_actor_uid);

  SELECT * INTO v_post
  FROM public.community_posts
  WHERE id = p_post_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RETURN false;
  END IF;

  IF NOT v_admin AND v_post.author_id <> p_actor_uid THEN
    RAISE EXCEPTION 'Not authorized';
  END IF;
  IF NOT v_admin AND v_post.created_at < now() - interval '2 minutes' THEN
    RAISE EXCEPTION 'The delete window has expired';
  END IF;

  DELETE FROM public.community_posts WHERE id = p_post_id;
  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION public.toggle_post_reaction_for(
  p_actor_uid TEXT,
  p_post_id TEXT,
  p_reaction TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_previous_reaction TEXT;
  v_counts JSONB;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF p_post_id IS NULL OR char_length(trim(p_post_id)) = 0 THEN
    RAISE EXCEPTION 'Invalid post';
  END IF;
  IF p_reaction IS NULL OR p_reaction NOT IN ('like', 'love', 'laugh', 'wow', 'sad', 'fire') THEN
    RAISE EXCEPTION 'Invalid reaction';
  END IF;

  PERFORM 1 FROM public.community_posts WHERE id = p_post_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Post not found';
  END IF;

  SELECT reaction INTO v_previous_reaction
  FROM public.post_reactions
  WHERE post_id = p_post_id AND user_id = p_actor_uid;

  IF v_previous_reaction = p_reaction THEN
    DELETE FROM public.post_reactions
    WHERE post_id = p_post_id AND user_id = p_actor_uid;
    v_previous_reaction := NULL;
  ELSE
    INSERT INTO public.post_reactions (post_id, user_id, reaction)
    VALUES (p_post_id, p_actor_uid, p_reaction)
    ON CONFLICT (post_id, user_id) DO UPDATE
      SET reaction = EXCLUDED.reaction;
    v_previous_reaction := p_reaction;
  END IF;

  SELECT COALESCE(jsonb_object_agg(reaction, reaction_count), '{}'::jsonb)
  INTO v_counts
  FROM (
    SELECT reaction, count(*)::integer AS reaction_count
    FROM public.post_reactions
    WHERE post_id = p_post_id
    GROUP BY reaction
  ) AS counts;

  RETURN jsonb_build_object('counts', v_counts, 'myReaction', v_previous_reaction);
END;
$$;

CREATE OR REPLACE FUNCTION public.toggle_post_like_for(
  p_actor_uid TEXT,
  p_post_id TEXT
)
RETURNS TABLE(likes INTEGER, liked_by JSONB)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_post public.community_posts%ROWTYPE;
  v_liked_by JSONB;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO v_post
    FROM public.community_posts
   WHERE id = p_post_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Post not found';
  END IF;
  v_liked_by := CASE WHEN jsonb_typeof(v_post.liked_by) = 'array' THEN v_post.liked_by ELSE '[]'::jsonb END;
  IF v_liked_by @> jsonb_build_array(p_actor_uid) THEN
    SELECT COALESCE(jsonb_agg(value), '[]'::jsonb)
      INTO v_liked_by
      FROM jsonb_array_elements(v_liked_by)
     WHERE value <> to_jsonb(p_actor_uid);
  ELSE
    v_liked_by := v_liked_by || jsonb_build_array(p_actor_uid);
  END IF;
  UPDATE public.community_posts
     SET likes = jsonb_array_length(v_liked_by), liked_by = v_liked_by, updated_at = now()
   WHERE id = p_post_id;
  RETURN QUERY SELECT jsonb_array_length(v_liked_by), v_liked_by;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_own_direct_message_for(
  p_actor_uid TEXT,
  p_message_id TEXT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_deleted_count INTEGER := 0;
BEGIN
  IF p_actor_uid IS NULL OR char_length(trim(p_actor_uid)) = 0 THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  DELETE FROM public.direct_messages
  WHERE id = p_message_id
    AND sender_id = p_actor_uid;

  GET DIAGNOSTICS v_deleted_count = ROW_COUNT;
  RETURN v_deleted_count > 0;
END;
$$;

REVOKE ALL ON FUNCTION public.community_actor_is_admin(TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_community_post_for(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_community_post_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.toggle_post_reaction_for(TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.toggle_post_like_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.delete_own_direct_message_for(TEXT, TEXT) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';

-- =====================================================================
-- القسم 11: 20261214120000_admin_on_phone_for_the_app.sql
-- الإدارة من الهاتف (بعد المجتمع لأن حسم البلاغات يقرأ جدوله)
-- =====================================================================

-- الإدارة من الهاتف (Parity: Admin-on-phone)
-- =====================================================
-- التطبيق لا يملك جلسة Supabase: يدخل بـ Firebase، ودالة الحافة
-- (mobile-firebase-session-v2) تحلّ معرّف العضو من الرمز الموثّق ثم تنادي
-- هذه الدوال بدور الخدمة. لذلك كل دالة هنا تستقبل المشرف صراحة في
-- p_actor_uid بدل قراءته من auth.uid() كما تفعل نسخ الموقع، وتتحقق بنفسها
-- أن هذا العضو مشرف (users.is_admin أو حساب السوبر أدمن) قبل أي تنفيذ —
-- لا ثقة أبدًا بما يرسله العميل عن نفسه.
--
-- القواعد منسوخة من أحدث تعريف متتبَّع لكل دالة موقع:
--   grade_quiz_essay_attempt        20261030100000 (مع حارس: المعلّقة فقط،
--                                   حتى لا تُرصد الدرجة ونقاطها مرتين)
--   approve_premium_request         20261204120000 (تجربة/مدفوع/كوبون ذرّيًا)
--   admin_review_reward_order       خط الأساس الموحّد 20260728
--   broadcast_platform_notification خط الأساس الموحّد 20260728
--                                   (لكل الأعضاء عدا المرسل؛ لا استهداف آخر
--                                   في عقد الموقع، فلا نخترع استهدافًا هنا)
--   update_platform_settings        خط الأساس الموحّد 20260728
-- رفض طلب الاشتراك على الموقع تحديث مباشر على الجدول؛ هنا دالة بنفس
-- الأثر (الحالة + السبب) زائد إشعار للعضو بالسبب وتوثيق المراجِع.
-- بلاغات المحتوى (content_reports من حزمة المجتمع 20261214000000) لم يكن
-- لها أي مسار مراجعة؛ دالة الحسم هنا تغلق البلاغ وتحذف المنشور/الرسالة
-- اختياريًا في معاملة واحدة. حذف منشور المشرف متاح أصلًا عبر
-- delete_community_post_for؛ حذف رسالة غيره لم يكن متاحًا (المرسل فقط).
--
-- دالة تستقبل العضو وقابلة للنداء من anon/authenticated هي ثغرة انتحال،
-- فكل ما هنا لدور الخدمة فقط.
--
-- تطبيق يدوي من المالك مثل باقي ملفات 20261213*/20261214*. قبل تطبيقه:
-- قوائم الانتظار والقراءات تعمل من الجداول مباشرة عبر الحافة، وكل كتابة
-- هنا تجيب not_available فيعرض التطبيق السبب بصدق ولا يدّعي نجاحًا.
-- الملف آمن لإعادة التشغيل (idempotent).

-- ---------------------------------------------------------------------------
-- 0) توثيق المراجعة + سجل إجراءات المشرف (audit)
-- ---------------------------------------------------------------------------
ALTER TABLE public.premium_requests
  ADD COLUMN IF NOT EXISTS reviewed_by TEXT,
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ;

-- content_reports يأتي من حزمة المجتمع؛ إن لم تُطبَّق بعد فلا نكسر هذا
-- الملف — أعمدة الحسم تُضاف فقط إن وُجد الجدول، ودالة الحسم أدناه تتحقق
-- من وجوده وقت النداء.
DO $$
BEGIN
  IF to_regclass('public.content_reports') IS NOT NULL THEN
    ALTER TABLE public.content_reports
      ADD COLUMN IF NOT EXISTS resolved_by TEXT,
      ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ,
      ADD COLUMN IF NOT EXISTS resolution_note TEXT NOT NULL DEFAULT '';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.admin_action_log (
  id TEXT PRIMARY KEY,
  actor_uid TEXT NOT NULL,
  action TEXT NOT NULL,
  target_type TEXT NOT NULL DEFAULT '',
  target_id TEXT NOT NULL DEFAULT '',
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_admin_action_log_created
  ON public.admin_action_log (created_at DESC);

ALTER TABLE public.admin_action_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.admin_action_log FROM PUBLIC, anon, authenticated;

-- فحص المشرف الموحّد لهذه الحزمة: نفس تعريف admin_quiz_actor_is_admin
-- (20261210180000) و community_actor_is_admin (20261214000000).
CREATE OR REPLACE FUNCTION public.admin_actor_is_admin(p_actor_uid TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p_actor_uid IS NOT NULL AND (
    p_actor_uid = '00000000-0000-4000-8000-000000000001'
    OR EXISTS (
      SELECT 1 FROM public.users
      WHERE uid = p_actor_uid AND is_admin = true
    )
  );
$$;

-- ---------------------------------------------------------------------------
-- 1) تصحيح مقالي: توأم grade_quiz_essay_attempt للمشرف فقط من التطبيق.
--    (على الموقع المنشئ أو المشرف؛ مسار الهاتف إداري فقط بقرار الحزمة.)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.grade_quiz_essay_attempt_for(
  p_actor_uid TEXT,
  p_completion_id TEXT,
  p_is_guest BOOLEAN,
  p_awarded_score INTEGER,
  p_feedback TEXT DEFAULT ''
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quiz_id TEXT;
  v_quiz_title TEXT;
  v_taker_id TEXT;
  v_total_questions INTEGER;
  v_old_score INTEGER;
  v_review_status TEXT;
  v_new_xp INTEGER := 0;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_completion_id IS NULL OR char_length(trim(p_completion_id)) = 0
     OR char_length(p_completion_id) > 256 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;
  IF char_length(COALESCE(p_feedback, '')) > 2000 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  IF p_is_guest THEN
    SELECT g.quiz_id, q.title, g.guest_id, g.total_questions, g.score,
           g.review_status
      INTO v_quiz_id, v_quiz_title, v_taker_id, v_total_questions,
           v_old_score, v_review_status
      FROM public.guest_quiz_attempts g
      JOIN public.quizzes q ON q.id = g.quiz_id
     WHERE g.id = p_completion_id
     FOR UPDATE;
  ELSE
    SELECT c.quiz_id, q.title, c.taker_id, c.total_questions, c.score,
           c.review_status
      INTO v_quiz_id, v_quiz_title, v_taker_id, v_total_questions,
           v_old_score, v_review_status
      FROM public.completions c
      JOIN public.quizzes q ON q.id = c.quiz_id
     WHERE c.id = p_completion_id
     FOR UPDATE;
  END IF;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  -- المعلّقة فقط: رصد ثانٍ كان سيضيف فرق النقاط من جديد.
  IF v_review_status IS DISTINCT FROM 'pending_creator_review' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;
  IF p_awarded_score IS NULL OR p_awarded_score < 0
     OR p_awarded_score > v_total_questions THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  IF p_is_guest THEN
    UPDATE public.guest_quiz_attempts
       SET score = p_awarded_score,
           review_status = 'completed',
           creator_feedback = COALESCE(p_feedback, ''),
           reviewed_at = now(),
           reviewed_by = p_actor_uid
     WHERE id = p_completion_id;

    UPDATE public.guest_quiz_attempts SET is_best = false
     WHERE quiz_id = v_quiz_id AND guest_id = v_taker_id;
    UPDATE public.guest_quiz_attempts SET is_best = true
     WHERE id = (
       SELECT id FROM public.guest_quiz_attempts
        WHERE quiz_id = v_quiz_id AND guest_id = v_taker_id
        ORDER BY score DESC, created_at ASC LIMIT 1
     );
  ELSE
    PERFORM set_config('quizspace.internal_completion_write', 'on', true);
    UPDATE public.completions
       SET score = p_awarded_score,
           review_status = 'completed',
           creator_feedback = COALESCE(p_feedback, ''),
           reviewed_at = now(),
           reviewed_by = p_actor_uid
     WHERE id = p_completion_id;

    UPDATE public.completions SET is_best = false
     WHERE quiz_id = v_quiz_id AND taker_id = v_taker_id;
    UPDATE public.completions SET is_best = true
     WHERE id = (
       SELECT id FROM public.completions
        WHERE quiz_id = v_quiz_id AND taker_id = v_taker_id
        ORDER BY score DESC, created_at ASC LIMIT 1
     );

    IF p_awarded_score > v_old_score THEN
      v_new_xp := (p_awarded_score - v_old_score) * 10;
      UPDATE public.users SET xp = COALESCE(xp, 0) + v_new_xp,
             updated_at = now()
       WHERE uid = v_taker_id;
    END IF;
    PERFORM set_config('quizspace.internal_completion_write', 'off', true);

    BEGIN
      INSERT INTO public.notifications (user_id, title, body, link, type)
      VALUES (
        v_taker_id,
        'تم تصحيح إجابتك المقالية',
        'راجعت الإدارة إجابتك المقالية في «' || v_quiz_title ||
          '» ورصدت درجتك النهائية: ' || p_awarded_score ||
          ' من ' || v_total_questions,
        '/quiz/' || v_quiz_id,
        'quiz'
      );
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN true;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('quizspace.internal_completion_write', 'off', true);
  RAISE;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2) قبول طلب اشتراك: توأم approve_premium_request (20261204120000).
--    العضو يُشتق من صف الطلب نفسه، لا من العميل.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.approve_premium_request_for(
  p_actor_uid TEXT,
  p_request_id TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT;
  v_plan_name TEXT;
  v_payment_screenshot TEXT;
  v_status TEXT;
  v_coupon_id TEXT;
  v_trial_duration SMALLINT;
  v_user_plan_id TEXT;
  v_plan_id TEXT;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL OR char_length(trim(p_request_id)) = 0
     OR char_length(p_request_id) > 256 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT user_id, plan_name, payment_screenshot, status, coupon_id
    INTO v_user_id, v_plan_name, v_payment_screenshot, v_status, v_coupon_id
  FROM public.premium_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF lower(COALESCE(v_status, '')) <> 'pending' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  IF v_payment_screenshot ~ '^TRIAL_OFFER_(7|14|30)_DAYS$' THEN
    v_trial_duration :=
      (regexp_match(v_payment_screenshot, '^TRIAL_OFFER_(7|14|30)_DAYS$'))[1]::smallint;
  END IF;

  SELECT plan_id INTO v_user_plan_id
  FROM public.users
  WHERE uid = v_user_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;

  IF v_trial_duration IS NOT NULL
     AND public.user_has_live_paid_plan(v_user_id) THEN
    RAISE EXCEPTION 'trial_cannot_replace_paid' USING ERRCODE = 'P0001';
  END IF;
  IF v_trial_duration IS NOT NULL
     AND public.user_has_used_trial(v_user_id) THEN
    RAISE EXCEPTION 'trial_already_used' USING ERRCODE = 'P0001';
  END IF;

  PERFORM set_config('app.allow_subscription_update', 'on', true);

  UPDATE public.premium_requests
  SET status = 'approved',
      reject_reason = NULL,
      reviewed_by = p_actor_uid,
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_request_id;

  IF v_trial_duration IS NOT NULL THEN
    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = format('trial_%sd', v_trial_duration),
        is_lifetime = false,
        is_founder = false,
        renewal_date = now() + make_interval(days => v_trial_duration),
        updated_at = now()
    WHERE uid = v_user_id;
  ELSE
    v_plan_id := CASE
      WHEN v_plan_name ILIKE '%diamond%' OR v_plan_name ILIKE '%ماسي%'
        THEN 'diamond'
      WHEN v_plan_name ILIKE '%gold%' OR v_plan_name ILIKE '%ذهبي%'
        THEN 'gold'
      WHEN v_plan_name ILIKE '%silver%' OR v_plan_name ILIKE '%فضي%'
        THEN 'silver'
      ELSE coalesce(v_user_plan_id, 'gold')
    END;

    UPDATE public.users
    SET is_premium = true,
        plan_name = v_plan_name,
        plan_id = v_plan_id,
        is_lifetime = false,
        is_founder = v_plan_id = 'diamond',
        renewal_date = now() + interval '30 days',
        updated_at = now()
    WHERE uid = v_user_id;
  END IF;

  IF v_coupon_id IS NOT NULL THEN
    PERFORM public.record_coupon_usage_admin(
      v_coupon_id,
      v_user_id,
      coalesce(v_plan_id, v_plan_name),
      p_request_id
    );
  END IF;
END;
$$;

-- رفض طلب اشتراك: أثر الموقع نفسه + سبب موثّق + إشعار للعضو.
CREATE OR REPLACE FUNCTION public.reject_premium_request_for(
  p_actor_uid TEXT,
  p_request_id TEXT,
  p_reason TEXT
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id TEXT;
  v_status TEXT;
  v_plan_name TEXT;
  v_reason TEXT := trim(COALESCE(p_reason, ''));
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_request_id IS NULL OR char_length(trim(p_request_id)) = 0
     OR char_length(p_request_id) > 256
     OR char_length(v_reason) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT user_id, status, plan_name
    INTO v_user_id, v_status, v_plan_name
  FROM public.premium_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF lower(COALESCE(v_status, '')) NOT IN ('pending', 'needs_info') THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.premium_requests
  SET status = 'rejected',
      reject_reason = v_reason,
      reviewed_by = p_actor_uid,
      reviewed_at = now(),
      updated_at = now()
  WHERE id = p_request_id;

  BEGIN
    INSERT INTO public.notifications (user_id, title, body, link, type)
    VALUES (
      v_user_id,
      'طلب الاشتراك لم يُقبل',
      'راجعت الإدارة طلبك لباقة «' || COALESCE(v_plan_name, '') ||
        '» ولم تقبله: ' || v_reason,
      '/billing',
      'subscription'
    );
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;
END;
$$;

-- ---------------------------------------------------------------------------
-- 3) مراجعة طلب متجر نقدي: توأم admin_review_reward_order.
--    المعلّق فقط يراجَع؛ غيره already_reviewed بدل success=false الصامتة.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_review_reward_order_for(
  p_actor_uid TEXT,
  p_order_id UUID,
  p_status TEXT,
  p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.reward_store_orders%ROWTYPE;
  v_item public.reward_store_items%ROWTYPE;
  v_new_balance INTEGER;
  v_approved_by TEXT;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_order_id IS NULL OR p_status NOT IN ('approved', 'rejected')
     OR char_length(COALESCE(p_note, '')) > 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_order FROM public.reward_store_orders
  WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_order.status <> 'pending' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;

  -- approved_by مفتاح خارجي على users؛ حساب السوبر أدمن قد لا يكون صفًا.
  SELECT uid INTO v_approved_by FROM public.users WHERE uid = p_actor_uid;

  UPDATE public.reward_store_orders
  SET status = p_status,
      notes = NULLIF(trim(COALESCE(p_note, '')), ''),
      approved_by = v_approved_by,
      updated_at = now()
  WHERE id = p_order_id;

  IF p_status = 'rejected' THEN
    RETURN jsonb_build_object('success', true, 'status', 'rejected');
  END IF;

  SELECT * INTO v_item FROM public.reward_store_items
  WHERE id = v_order.item_id;
  INSERT INTO public.reward_points_ledger
    (user_id, points, event_type, event_key, reference_id, metadata)
  VALUES (v_order.user_id, v_item.reward_points, 'points_purchase',
          'reward_order:' || v_order.id::text, v_order.id::text,
          jsonb_build_object('item_id', v_item.id,
                             'payment_method', v_order.payment_method,
                             'amount_egp', v_order.amount_egp,
                             'reviewed_by', p_actor_uid))
  ON CONFLICT (user_id, event_key) DO NOTHING;
  INSERT INTO public.user_reward_balances (user_id, points, level)
  VALUES (v_order.user_id, v_item.reward_points,
          public.reward_level_for_points(v_item.reward_points))
  ON CONFLICT (user_id) DO UPDATE
    SET points = public.user_reward_balances.points + v_item.reward_points,
        level = public.reward_level_for_points(
          public.user_reward_balances.points + v_item.reward_points),
        updated_at = now()
  RETURNING points INTO v_new_balance;

  RETURN jsonb_build_object('success', true, 'status', 'approved',
                            'points_added', v_item.reward_points,
                            'total_points', v_new_balance);
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) حسم بلاغ محتوى: إغلاق + حذف الهدف اختياريًا، في معاملة واحدة.
--    هدف «user» لا يُحذف من هنا (إيقاف الحسابات يبقى على الموقع).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_resolve_content_report_for(
  p_actor_uid TEXT,
  p_report_id TEXT,
  p_resolution TEXT,
  p_delete_target BOOLEAN DEFAULT false,
  p_note TEXT DEFAULT ''
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_report RECORD;
  v_deleted BOOLEAN := false;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF to_regclass('public.content_reports') IS NULL THEN
    RAISE EXCEPTION 'not_available' USING ERRCODE = 'P0001';
  END IF;
  IF p_report_id IS NULL OR char_length(trim(p_report_id)) = 0
     OR char_length(p_report_id) > 256
     OR p_resolution NOT IN ('reviewed', 'dismissed')
     OR char_length(COALESCE(p_note, '')) > 500 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  SELECT id, target_type, target_id, status INTO v_report
  FROM public.content_reports
  WHERE id = p_report_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_report.status <> 'open' THEN
    RAISE EXCEPTION 'already_reviewed' USING ERRCODE = 'P0001';
  END IF;
  IF COALESCE(p_delete_target, false) AND v_report.target_type = 'user' THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(p_delete_target, false) THEN
    IF v_report.target_type = 'post' THEN
      DELETE FROM public.community_posts WHERE id = v_report.target_id;
      v_deleted := FOUND;
    ELSIF v_report.target_type = 'message' THEN
      DELETE FROM public.direct_messages WHERE id = v_report.target_id;
      v_deleted := FOUND;
    END IF;
  END IF;

  UPDATE public.content_reports
  SET status = p_resolution,
      resolved_by = p_actor_uid,
      resolved_at = now(),
      resolution_note = trim(COALESCE(p_note, ''))
  WHERE id = p_report_id;

  RETURN jsonb_build_object('success', true, 'status', p_resolution,
                            'target_deleted', v_deleted);
END;
$$;

-- ---------------------------------------------------------------------------
-- 5) بث إشعار لكل الأعضاء: توأم broadcast_platform_notification.
--    عقد الموقع لا يعرف استهدافًا آخر، فلا استهداف هنا.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.broadcast_platform_notification_for(
  p_actor_uid TEXT,
  p_title TEXT,
  p_body TEXT
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_count INTEGER := 0;
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_title IS NULL OR char_length(trim(p_title)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;
  IF p_body IS NULL OR char_length(trim(p_body)) NOT BETWEEN 1 AND 800 THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.notifications
    (id, user_id, type, title, body, sender_name, is_read, created_at)
  SELECT
    'notif-system-' || gen_random_uuid()::text,
    user_profile.uid::text,
    'system',
    trim(p_title),
    trim(p_body),
    'QuizSpace Administration',
    false,
    now()
  FROM public.users AS user_profile
  WHERE user_profile.uid IS NOT NULL
    AND user_profile.uid::text <> p_actor_uid;

  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;

-- ---------------------------------------------------------------------------
-- 6) إعدادات المنصة: توأم update_platform_settings، مع إبقاء أي قيمة
--    NULL كما هي (الهاتف يبدّل الصيانة دون لمس بوابة التسجيل).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_platform_settings_for(
  p_actor_uid TEXT,
  p_maintenance_mode BOOLEAN,
  p_allow_registrations BOOLEAN DEFAULT NULL
)
RETURNS TABLE (
  maintenance_mode BOOLEAN,
  allow_registrations BOOLEAN,
  updated_at TIMESTAMPTZ,
  updated_by TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT public.admin_actor_is_admin(p_actor_uid) THEN
    RAISE EXCEPTION 'not_admin' USING ERRCODE = '42501';
  END IF;
  IF p_maintenance_mode IS NULL AND p_allow_registrations IS NULL THEN
    RAISE EXCEPTION 'validation' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.platform_settings (singleton, maintenance_mode, allow_registrations)
  VALUES (true, false, true)
  ON CONFLICT (singleton) DO NOTHING;

  UPDATE public.platform_settings ps
  SET maintenance_mode = COALESCE(p_maintenance_mode, ps.maintenance_mode),
      allow_registrations =
        COALESCE(p_allow_registrations, ps.allow_registrations),
      updated_at = now(),
      updated_by = p_actor_uid
  WHERE ps.singleton = true;

  RETURN QUERY
  SELECT ps.maintenance_mode, ps.allow_registrations, ps.updated_at,
         ps.updated_by
  FROM public.platform_settings AS ps
  WHERE ps.singleton = true;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_actor_is_admin(TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.grade_quiz_essay_attempt_for(TEXT, TEXT, BOOLEAN, INTEGER, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.approve_premium_request_for(TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.reject_premium_request_for(TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_review_reward_order_for(TEXT, UUID, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.admin_resolve_content_report_for(TEXT, TEXT, TEXT, BOOLEAN, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.broadcast_platform_notification_for(TEXT, TEXT, TEXT)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_platform_settings_for(TEXT, BOOLEAN, BOOLEAN)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.admin_actor_is_admin(TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.grade_quiz_essay_attempt_for(TEXT, TEXT, BOOLEAN, INTEGER, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.approve_premium_request_for(TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.reject_premium_request_for(TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_review_reward_order_for(TEXT, UUID, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_resolve_content_report_for(TEXT, TEXT, TEXT, BOOLEAN, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.broadcast_platform_notification_for(TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_platform_settings_for(TEXT, BOOLEAN, BOOLEAN) TO service_role;

NOTIFY pgrst, 'reload schema';

-- =====================================================================
-- القسم 12: 20261214130000_parity_depth2_for_the_app.sql
-- عمق التكافؤ ٢: غلاف الاختبار وبنك الأخطاء والمراجعة الذكية وشارات التوثيق
-- =====================================================================

-- Parity Depth-2 for the app: creator cover/essay fields, error bank identity,
-- smart review and verification-badge wrappers.
--
-- WRITE-ONLY / MANUAL APPLY: the owner applies this in the Supabase SQL editor,
-- then redeploys mobile-firebase-session-v2. The Edge code fail-softs around
-- every piece here (cover column, *_for wrappers), so applying late degrades
-- to "section unavailable", never to a broken save. Idempotent throughout:
-- safe to re-run.
--
-- 1) quizzes.cover_url: the web cover is profile-only (users.cover_url); a quiz
--    cover is new storage the app's creator writes and its cards read. The web
--    ignores the column. essay_grading_mode already exists on the web; the
--    add-if-missing keeps a rebuild honest.
-- 2) quiz_error_bank.user_id uuid -> text: mobile-first accounts have a text
--    uid in public.users and no auth.users row, so the uuid FK refused every
--    app insert. Existing uuids cast to text unchanged; policies compare
--    auth.uid()::text so the web path keeps working byte-for-byte.
-- 3) *_for wrappers take the actor uid the Edge function verified from the
--    Firebase token (service_role only), the same pattern as the retention,
--    classroom, community and admin packs.

-- ---------------------------------------------------------------- quizzes
alter table public.quizzes add column if not exists cover_url text;
alter table public.quizzes
  add column if not exists essay_grading_mode text not null default 'manual';

-- The owner's edit pair learns the two creator fields. Bodies copied from
-- 20261212170000 with essay_grading_mode + cover_url added to the draft read
-- and to the editable set; ownership rules unchanged.
create or replace function public.quiz_edit_draft_as(p_actor_uid text, p_quiz_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_questions jsonb;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;
  if v_quiz.creator_id is distinct from p_actor_uid
     and not public.admin_quiz_actor_is_admin(p_actor_uid) then
    raise exception 'not_owner' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(
           (qq.value
              - 'correctIndex' - 'correct_index'
              - 'correctAnswer' - 'correct_answer'
              - 'explanation')
           || jsonb_build_object(
                'id', coalesce(qq.value ->> 'id', ''),
                'correctIndex', to_jsonb(k.correct_index),
                'correctAnswer', to_jsonb(k.correct_answer))
           || case when k.explanation is not null
                   then jsonb_build_object('explanation', k.explanation)
                   else '{}'::jsonb end
           order by qq.ordinality), '[]'::jsonb)
    into v_questions
    from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb))
         with ordinality as qq(value, ordinality)
    left join private.quiz_answer_keys k
      on k.quiz_id = v_quiz.id
     and k.question_id = coalesce(qq.value ->> 'id', '');

  return jsonb_build_object(
    'id', v_quiz.id,
    'title', v_quiz.title,
    'description', v_quiz.description,
    'category', v_quiz.category,
    'time_limit', v_quiz.time_limit,
    'creator_id', v_quiz.creator_id,
    'creator_name', v_quiz.creator_name,
    'distribution_routing', v_quiz.distribution_routing,
    'essay_grading_mode', coalesce(v_quiz.essay_grading_mode, 'manual'),
    'cover_url', coalesce(v_quiz.cover_url, ''),
    'questions', v_questions
  );
end;
$$;

create or replace function public.update_owned_quiz_as(p_actor_uid text, p_quiz_id text, p_patch jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_quiz public.quizzes;
  v_after public.quizzes;
  v_key text;
  v_allowed constant text[] := array[
    'title', 'description', 'category', 'time_limit', 'questions',
    'essay_grading_mode', 'cover_url'
  ];
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'not_signed_in' using errcode = '42501';
  end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'missing_patch' using errcode = '22023';
  end if;

  for v_key in select jsonb_object_keys(p_patch) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'field_not_editable:%', v_key using errcode = '22023';
    end if;
  end loop;

  if p_patch ? 'questions' and jsonb_typeof(p_patch -> 'questions') <> 'array' then
    raise exception 'questions_must_be_array' using errcode = '22023';
  end if;
  if p_patch ? 'title' and coalesce(trim(p_patch ->> 'title'), '') = '' then
    raise exception 'title_required' using errcode = '22023';
  end if;
  if p_patch ? 'title' and length(trim(p_patch ->> 'title')) > 160 then
    raise exception 'title_too_long' using errcode = '22023';
  end if;
  if p_patch ? 'essay_grading_mode'
     and coalesce(p_patch ->> 'essay_grading_mode', '') not in ('manual', 'ai') then
    raise exception 'essay_grading_mode_invalid' using errcode = '22023';
  end if;

  select * into v_quiz from public.quizzes where id = p_quiz_id for update;
  if not found then
    raise exception 'quiz_not_found' using errcode = 'P0002';
  end if;
  if v_quiz.creator_id is distinct from p_actor_uid then
    raise exception 'not_owner' using errcode = '42501';
  end if;

  update public.quizzes q set
    title = case when p_patch ? 'title' then trim(p_patch ->> 'title') else q.title end,
    description = case when p_patch ? 'description' then p_patch ->> 'description' else q.description end,
    category = case when p_patch ? 'category' then coalesce(nullif(trim(p_patch ->> 'category'), ''), q.category) else q.category end,
    time_limit = case when p_patch ? 'time_limit' then greatest(0, least(86400, coalesce((p_patch ->> 'time_limit')::integer, 0))) else q.time_limit end,
    essay_grading_mode = case when p_patch ? 'essay_grading_mode' then p_patch ->> 'essay_grading_mode' else q.essay_grading_mode end,
    cover_url = case when p_patch ? 'cover_url' then nullif(trim(p_patch ->> 'cover_url'), '') else q.cover_url end,
    questions = case when p_patch ? 'questions' then p_patch -> 'questions' else q.questions end
  where q.id = p_quiz_id
  returning * into v_after;

  return jsonb_build_object('ok', true, 'quiz', to_jsonb(v_after));
end;
$$;
revoke all on function public.quiz_edit_draft_as(text, text) from public, anon, authenticated;
revoke all on function public.update_owned_quiz_as(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.quiz_edit_draft_as(text, text) to service_role;
grant execute on function public.update_owned_quiz_as(text, text, jsonb) to service_role;

-- ------------------------------------------------------------- error bank
-- Identity fix, data-preserving. The dependent policies and the web's invoker
-- RPCs are rebuilt around the text column; the old uuid-typed upsert is
-- replaced by a text-typed one with the same name/shape for the web client
-- (which passes auth.uid() — PostgREST casts the uuid string to text).
do $$
declare
  v_type text;
  v_constraint text;
begin
  select data_type into v_type
    from information_schema.columns
   where table_schema = 'public' and table_name = 'quiz_error_bank'
     and column_name = 'user_id';
  if v_type is null then
    raise notice 'quiz_error_bank absent; error-bank identity step skipped';
    return;
  end if;
  if v_type <> 'text' then
    -- Drop every policy that pins the column type, and the auth.users FK.
    drop policy if exists "Users can view their own error bank" on public.quiz_error_bank;
    drop policy if exists "Users can insert their own error bank rows" on public.quiz_error_bank;
    drop policy if exists "Users can update their own error bank rows" on public.quiz_error_bank;
    drop policy if exists "Users can delete their own error bank rows" on public.quiz_error_bank;
    for v_constraint in
      select conname from pg_constraint
       where conrelid = 'public.quiz_error_bank'::regclass and contype = 'f'
    loop
      execute format('alter table public.quiz_error_bank drop constraint %I', v_constraint);
    end loop;
    alter table public.quiz_error_bank
      alter column user_id type text using user_id::text;
  end if;
end;
$$;

-- Policies in text form (recreated identically on re-run).
do $$
begin
  if to_regclass('public.quiz_error_bank') is null then
    return;
  end if;
  drop policy if exists "Users can view their own error bank" on public.quiz_error_bank;
  create policy "Users can view their own error bank"
    on public.quiz_error_bank for select using (auth.uid()::text = user_id);
  drop policy if exists "Users can insert their own error bank rows" on public.quiz_error_bank;
  create policy "Users can insert their own error bank rows"
    on public.quiz_error_bank for insert with check (auth.uid()::text = user_id);
  drop policy if exists "Users can update their own error bank rows" on public.quiz_error_bank;
  create policy "Users can update their own error bank rows"
    on public.quiz_error_bank for update
    using (auth.uid()::text = user_id) with check (auth.uid()::text = user_id);
  drop policy if exists "Users can delete their own error bank rows" on public.quiz_error_bank;
  create policy "Users can delete their own error bank rows"
    on public.quiz_error_bank for delete using (auth.uid()::text = user_id);

  -- FK to the app's own identity table, only when every stored row resolves:
  -- an orphan legacy row must not fail the whole migration.
  if not exists (
    select 1 from pg_constraint
     where conrelid = 'public.quiz_error_bank'::regclass
       and conname = 'quiz_error_bank_user_uid_fk'
  ) and not exists (
    select 1 from public.quiz_error_bank b
     where not exists (select 1 from public.users u where u.uid = b.user_id)
  ) then
    alter table public.quiz_error_bank
      add constraint quiz_error_bank_user_uid_fk
      foreign key (user_id) references public.users(uid) on delete cascade;
  end if;
end;
$$;

create index if not exists quiz_error_bank_user_idx
  on public.quiz_error_bank(user_id, resolved_at, last_attempted_at desc);

-- Web invoker RPCs, text-typed. The uuid overload is dropped so PostgREST
-- resolves one function; the web sends the uid as a JSON string either way.
drop function if exists public.upsert_quiz_error_bank_item(uuid, text, text, text, jsonb, text, text);
create or replace function public.upsert_quiz_error_bank_item(
  p_user_id text,
  p_quiz_id text,
  p_quiz_title text,
  p_question_id text,
  p_question jsonb,
  p_user_answer text,
  p_correct_answer text
)
returns public.quiz_error_bank
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare result_row public.quiz_error_bank;
begin
  if auth.uid() is null or auth.uid()::text <> p_user_id then
    raise exception 'Not allowed';
  end if;
  insert into public.quiz_error_bank(user_id, quiz_id, quiz_title, question_id, question, user_answer, correct_answer)
  values(p_user_id, p_quiz_id, coalesce(p_quiz_title,''), p_question_id, p_question, coalesce(p_user_answer,''), coalesce(p_correct_answer,''))
  on conflict(user_id, quiz_id, question_id) do update set
    quiz_title = excluded.quiz_title,
    question = excluded.question,
    user_answer = excluded.user_answer,
    correct_answer = excluded.correct_answer,
    mistake_count = public.quiz_error_bank.mistake_count + 1,
    last_attempted_at = now(),
    resolved_at = null;
  select * into result_row from public.quiz_error_bank
   where user_id = p_user_id and quiz_id = p_quiz_id and question_id = p_question_id;
  return result_row;
end;
$$;
grant execute on function public.upsert_quiz_error_bank_item(text,text,text,text,jsonb,text,text) to authenticated;

create or replace function public.resolve_quiz_error_bank_item(p_id uuid)
returns void language sql security invoker set search_path = public, pg_temp as $$
  update public.quiz_error_bank set resolved_at = now()
   where id = p_id and user_id = auth.uid()::text;
$$;
grant execute on function public.resolve_quiz_error_bank_item(uuid) to authenticated;

create or replace function public.clear_resolved_quiz_error_bank()
returns void language sql security invoker set search_path = public, pg_temp as $$
  delete from public.quiz_error_bank
   where user_id = auth.uid()::text and resolved_at is not null;
$$;
grant execute on function public.clear_resolved_quiz_error_bank() to authenticated;

-- App wrappers: the actor is the uid Edge verified, never a client value.
create or replace function public.error_bank_upsert_for(
  p_actor_uid text,
  p_quiz_id text,
  p_quiz_title text,
  p_question_id text,
  p_question jsonb,
  p_user_answer text,
  p_correct_answer text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare result_row public.quiz_error_bank;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  insert into public.quiz_error_bank(user_id, quiz_id, quiz_title, question_id, question, user_answer, correct_answer)
  values(p_actor_uid, p_quiz_id, coalesce(p_quiz_title,''), p_question_id, p_question, coalesce(p_user_answer,''), coalesce(p_correct_answer,''))
  on conflict(user_id, quiz_id, question_id) do update set
    quiz_title = excluded.quiz_title,
    question = excluded.question,
    user_answer = excluded.user_answer,
    correct_answer = excluded.correct_answer,
    mistake_count = public.quiz_error_bank.mistake_count + 1,
    last_attempted_at = now(),
    resolved_at = null;
  select * into result_row from public.quiz_error_bank
   where user_id = p_actor_uid and quiz_id = p_quiz_id and question_id = p_question_id;
  return to_jsonb(result_row);
end;
$$;

create or replace function public.error_bank_resolve_for(p_actor_uid text, p_id uuid)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
  update public.quiz_error_bank set resolved_at = now()
   where id = p_id and user_id = p_actor_uid and resolved_at is null
  returning true;
$$;

create or replace function public.error_bank_clear_resolved_for(p_actor_uid text)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_count integer;
begin
  delete from public.quiz_error_bank
   where user_id = p_actor_uid and resolved_at is not null;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.error_bank_upsert_for(text,text,text,text,jsonb,text,text) from public, anon, authenticated;
revoke all on function public.error_bank_resolve_for(text, uuid) from public, anon, authenticated;
revoke all on function public.error_bank_clear_resolved_for(text) from public, anon, authenticated;
grant execute on function public.error_bank_upsert_for(text,text,text,text,jsonb,text,text) to service_role;
grant execute on function public.error_bank_resolve_for(text, uuid) to service_role;
grant execute on function public.error_bank_clear_resolved_for(text) to service_role;

-- ------------------------------------------------------------ smart review
-- Bodies copied from get_smart_review_cards / get_personal_learning_improvement
-- with the uid as a parameter instead of auth.uid(), so the app reads the
-- same aggregates the web reads.
create or replace function public.get_smart_review_cards_for(p_actor_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_cards jsonb;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  select coalesce(jsonb_agg(row_to_json(card) order by card.accuracy asc, card.attempts desc), '[]'::jsonb)
    into v_cards
  from (
    select
      coalesce(nullif(trim(q.category), ''), 'general') as topic,
      count(*)::integer as attempts,
      round(100 * avg(c.score::numeric / nullif(c.total_questions, 0)), 1) as accuracy,
      max(c.created_at) as last_attempt_at,
      array_agg(distinct c.quiz_id order by c.quiz_id) filter (where c.quiz_id is not null) as quiz_ids
    from public.completions c
    join public.quizzes q on q.id = c.quiz_id
    where c.taker_id = p_actor_uid
      and c.total_questions > 0
      and c.created_at >= now() - interval '60 days'
    group by coalesce(nullif(trim(q.category), ''), 'general')
    having count(*) >= 1
    order by accuracy asc, attempts desc
    limit 3
  ) as card;
  return jsonb_build_object('cards', v_cards, 'window_days', 60);
end;
$$;

create or replace function public.get_personal_learning_improvement_for(p_actor_uid text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_current_count integer;
  v_previous_count integer;
  v_current_accuracy numeric;
  v_previous_accuracy numeric;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  select count(*)::integer, round(100 * avg(score::numeric / nullif(total_questions, 0)), 1)
    into v_current_count, v_current_accuracy
  from public.completions
  where taker_id = p_actor_uid and total_questions > 0
    and created_at >= now() - interval '28 days';
  select count(*)::integer, round(100 * avg(score::numeric / nullif(total_questions, 0)), 1)
    into v_previous_count, v_previous_accuracy
  from public.completions
  where taker_id = p_actor_uid and total_questions > 0
    and created_at >= now() - interval '56 days'
    and created_at < now() - interval '28 days';
  return jsonb_build_object(
    'current_period', jsonb_build_object('days', 28, 'completed', coalesce(v_current_count, 0), 'accuracy', coalesce(v_current_accuracy, 0)),
    'previous_period', jsonb_build_object('days', 28, 'completed', coalesce(v_previous_count, 0), 'accuracy', coalesce(v_previous_accuracy, 0)),
    'accuracy_change', coalesce(v_current_accuracy, 0) - coalesce(v_previous_accuracy, 0),
    'completion_change', coalesce(v_current_count, 0) - coalesce(v_previous_count, 0)
  );
end;
$$;

revoke all on function public.get_smart_review_cards_for(text) from public, anon, authenticated;
revoke all on function public.get_personal_learning_improvement_for(text) from public, anon, authenticated;
grant execute on function public.get_smart_review_cards_for(text) to service_role;
grant execute on function public.get_personal_learning_improvement_for(text) to service_role;

-- ------------------------------------------------------- verification badge
-- The web's set_active_verification_badge reads auth.uid(); the app's actor
-- arrives as a parameter. Eligibility (paid plan) is enforced in Edge, the
-- same gate the web picker shows; this wrapper only refuses unknown badges.
create or replace function public.set_active_verification_badge_for(
  p_actor_uid text,
  p_badge_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  if p_badge_id is not null and not exists (
    select 1 from public.verification_badges
     where id = p_badge_id and is_active = true
  ) then
    raise exception 'badge_not_available';
  end if;
  update public.users
     set active_verification_badge_id = p_badge_id, updated_at = now()
   where uid = p_actor_uid;
  return found;
end;
$$;
revoke all on function public.set_active_verification_badge_for(text, uuid) from public, anon, authenticated;
grant execute on function public.set_active_verification_badge_for(text, uuid) to service_role;

-- --------------------------------------------------------- question ratings
-- The web upserts on (user_id, quiz_id, question_id); make that conflict
-- target real on a rebuild, keeping the newest row per triple.
do $$
begin
  if to_regclass('public.question_ratings') is null then
    return;
  end if;
  delete from public.question_ratings older
   using public.question_ratings newer
   where older.user_id = newer.user_id
     and older.quiz_id = newer.quiz_id
     and older.question_id = newer.question_id
     and (older.created_at, older.id) < (newer.created_at, newer.id);
end;
$$;
create unique index if not exists question_ratings_user_quiz_question_key
  on public.question_ratings(user_id, quiz_id, question_id);

-- ------------------------------------------------------------- quiz review
-- get_quiz_review reads auth.uid(), which is null on the Edge service-role
-- path, so the app's review read can be refused even after an attempt is
-- stored. This wrapper is the same release check with the verified actor as
-- a parameter; Edge tries the original first and falls back to this.
create or replace function public.get_quiz_review_for(
  p_actor_uid text,
  p_quiz_id text,
  p_attempt_id text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_quiz public.quizzes;
  v_unlocked boolean := false;
  v_rows jsonb;
begin
  if coalesce(trim(p_actor_uid), '') = '' then raise exception 'not_signed_in'; end if;
  if p_quiz_id is null or length(trim(p_quiz_id)) = 0 then
    raise exception 'missing_quiz_id' using errcode = '22023';
  end if;
  select * into v_quiz from public.quizzes where id = p_quiz_id;
  if not found then raise exception 'quiz_not_found' using errcode = 'P0002'; end if;
  v_unlocked :=
    v_quiz.creator_id = p_actor_uid
    or exists (
      select 1 from public.users u where u.uid = p_actor_uid and u.is_admin = true
    )
    or exists (
      select 1 from public.completions c
       where c.quiz_id = p_quiz_id and c.taker_id = p_actor_uid
    );
  if not v_unlocked then
    raise exception 'attempt_required' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'question_id', k.question_id,
      'position', qq.ordinality,
      'type', k.question_type,
      'correct_index', k.correct_index,
      'correct_answer', k.correct_answer,
      'explanation', k.explanation
    ) order by qq.ordinality), '[]'::jsonb)
    into v_rows
    from private.quiz_answer_keys k
    left join lateral (
      select value, ordinality
      from jsonb_array_elements(coalesce(v_quiz.questions, '[]'::jsonb)) with ordinality
      where value ->> 'id' = k.question_id
      limit 1
    ) qq on true
   where k.quiz_id = p_quiz_id;
  return jsonb_build_object(
    'quiz_id', p_quiz_id,
    'quiz_title', v_quiz.title,
    'questions', v_rows
  );
end;
$$;
revoke all on function public.get_quiz_review_for(text, text, text) from public, anon, authenticated;
grant execute on function public.get_quiz_review_for(text, text, text) to service_role;


notify pgrst, 'reload schema';

-- =====================================================================
-- القسم 13: 20261214140000_parity_depth3a_for_the_app.sql
-- عمق التكافؤ ٣أ: جلسة الامتحان التجريبي على الخادم
-- =====================================================================

-- Parity Depth-3A for the app: the mock exam's server-side session.
--
-- WRITE-ONLY / MANUAL APPLY: the owner applies this in the Supabase SQL
-- editor, then redeploys mobile-firebase-session-v2. The Edge code
-- fail-softs around both functions (a missing RPC answers not_available and
-- the app says the exam is still being switched on), so applying late
-- degrades to one honest message, never a broken screen. Idempotent
-- throughout: safe to re-run.
--
-- Why a session table at all: the web mock exam (lib/mockExam.ts +
-- MockExamPanel) is client-side over quizzes whose payload still carries
-- correctIndex. The app never receives a key before an attempt is stored
-- (see loadQuizDetails / check_quiz_answer), so the exam the phone runs
-- must be built and scored where the keys live. mock_exam_start_for picks
-- the questions (public, auto-gradable mcq/tf, deduped by normalized text,
-- shuffled — the web pool rules), stores the pick as a private session,
-- and returns the questions without keys. mock_exam_score_for scores that
-- exact pick once and only then releases each correct index + explanation
-- for the review, the same moment the web shows them. A caller cannot
-- score questions they were never dealt, and cannot score twice.
--
-- Everything else in Depth-3A (Cosmo conversations/memory/search, knowledge
-- duel, analytics depth, teacher progress) reads and writes tables that
-- already exist through the Edge function's service role with the uid it
-- verified from the Firebase token, so no other schema change is needed.
--
-- Both functions take the member as an argument, so neither may be
-- reachable by a browser or an anon key: execute is service_role alone,
-- the same pattern as cosmo_history_for / the retention *_for wrappers.

create table if not exists private.mock_exam_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id text not null,
  subject text not null default '__all__',
  -- The dealt questions, in exam order:
  -- [{quiz_id, quiz_title, question_index, question_id}]
  items jsonb not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '3 hours',
  scored_at timestamptz
);

create index if not exists mock_exam_sessions_user_created_idx
  on private.mock_exam_sessions (user_id, created_at desc);

revoke all on private.mock_exam_sessions from public, anon, authenticated;

-- Deals one exam. p_subject is a quiz category, '__all__' for every
-- subject, or '__none__' for uncategorized — the web's ALL_SUBJECTS /
-- UNCATEGORIZED sentinels. p_count clamps to the web's 0..100 and to what
-- the pool actually holds. Returns the session id and the questions with
-- no key material (no correctIndex / correctAnswer / explanation).
create or replace function public.mock_exam_start_for(
  p_actor_uid text,
  p_subject text default '__all__',
  p_count integer default 10
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_subject text := coalesce(nullif(btrim(coalesce(p_subject, '')), ''), '__all__');
  v_count integer := greatest(0, least(coalesce(p_count, 10), 100));
  v_items jsonb;
  v_questions jsonb;
  v_session uuid;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'actor_required' using errcode = '42501';
  end if;
  if v_count = 0 then
    raise exception 'invalid_count' using errcode = '22023';
  end if;

  -- One live exam per member is plenty; stale unscored sessions go first
  -- so the table cannot grow on abandoned starts.
  delete from private.mock_exam_sessions
   where user_id = p_actor_uid
     and scored_at is null
     and expires_at <= now();

  with pool as (
    select
      q.id as quiz_id,
      q.title as quiz_title,
      (ord - 1)::integer as question_index,
      qq.value ->> 'id' as question_id,
      qq.value as question,
      lower(regexp_replace(btrim(coalesce(qq.value ->> 'text', qq.value ->> 'question', '')), '\s+', ' ', 'g')) as fingerprint
    from public.quizzes q
    cross join lateral jsonb_array_elements(
      case when jsonb_typeof(q.questions) = 'array' then q.questions else '[]'::jsonb end
    ) with ordinality as qq(value, ord)
    where coalesce(q.distribution_routing, 'public') = 'public'
      and q.id not like 'daily-%'
      and (
        v_subject = '__all__'
        or (v_subject = '__none__' and coalesce(btrim(q.category), '') = '')
        or btrim(coalesce(q.category, '')) = v_subject
      )
      and coalesce(nullif(qq.value ->> 'type', ''), 'mcq') in ('mcq', 'tf')
      and btrim(coalesce(qq.value ->> 'text', qq.value ->> 'question', '')) <> ''
      and jsonb_typeof(qq.value -> 'options') = 'array'
      and jsonb_array_length(qq.value -> 'options') between 2 and 8
      -- Every option must be a non-blank string: the app drops blank
      -- options when drawing, which would shift the key's index.
      and not exists (
        select 1
          from jsonb_array_elements(qq.value -> 'options') as opt(value)
         where jsonb_typeof(opt.value) <> 'string'
            or btrim(opt.value #>> '{}') = ''
      )
      -- Only questions the private key can actually score are dealt, and
      -- the key must point inside the options the app will draw.
      and exists (
        select 1 from private.quiz_answer_keys k
         where k.quiz_id = q.id
           and k.question_id = qq.value ->> 'id'
           and k.correct_index is not null
           and k.correct_index < jsonb_array_length(qq.value -> 'options')
      )
  ),
  deduped as (
    select distinct on (fingerprint) *
      from pool
     order by fingerprint, quiz_id, question_index
  ),
  dealt as (
    select * from deduped order by random() limit v_count
  )
  select
    coalesce(jsonb_agg(
      jsonb_build_object(
        'quiz_id', quiz_id,
        'quiz_title', quiz_title,
        'question_index', question_index,
        'question_id', question_id
      ) order by dealt_order
    ), '[]'::jsonb),
    coalesce(jsonb_agg(
      jsonb_build_object(
        'key', quiz_id || ':' || coalesce(question_id, question_index::text),
        'quiz_id', quiz_id,
        'quiz_title', quiz_title,
        'question_index', question_index,
        'text', coalesce(question ->> 'text', question ->> 'question', ''),
        'type', coalesce(nullif(question ->> 'type', ''), 'mcq'),
        'options', question -> 'options'
      ) order by dealt_order
    ), '[]'::jsonb)
  into v_items, v_questions
  from (
    select *, row_number() over () as dealt_order from dealt
  ) ordered;

  if jsonb_array_length(v_items) = 0 then
    raise exception 'mock_pool_empty' using errcode = 'P0002';
  end if;

  insert into private.mock_exam_sessions (user_id, subject, items)
  values (p_actor_uid, v_subject, v_items)
  returning id into v_session;

  return jsonb_build_object(
    'session_id', v_session,
    'subject', v_subject,
    'questions', v_questions
  );
end;
$$;

-- Scores the dealt exam once. p_answers aligns with the dealt order: a
-- selected option index, or null / -1 for unanswered. The result mirrors
-- the web's scoreMockExam (total/correct/wrong/unanswered/percent) plus a
-- per-question review whose correct index and explanation are released
-- only now that the exam is finished.
create or replace function public.mock_exam_score_for(
  p_actor_uid text,
  p_session_id uuid,
  p_answers jsonb
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, private, pg_temp
as $$
declare
  v_session private.mock_exam_sessions%rowtype;
  v_total integer;
  v_correct integer := 0;
  v_unanswered integer := 0;
  v_review jsonb := '[]'::jsonb;
  v_item jsonb;
  v_index integer;
  v_picked integer;
  v_key integer;
  v_explanation text;
  v_is_correct boolean;
begin
  if p_actor_uid is null or p_actor_uid = '' then
    raise exception 'actor_required' using errcode = '42501';
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    raise exception 'invalid_answers' using errcode = '22023';
  end if;

  select * into v_session
    from private.mock_exam_sessions
   where id = p_session_id
     and user_id = p_actor_uid
   for update;
  if not found then
    raise exception 'mock_session_not_found' using errcode = 'P0002';
  end if;
  if v_session.scored_at is not null then
    raise exception 'mock_session_scored' using errcode = '55000';
  end if;
  if v_session.expires_at <= now() then
    raise exception 'mock_session_expired' using errcode = '55000';
  end if;

  v_total := jsonb_array_length(v_session.items);
  if jsonb_array_length(p_answers) > v_total then
    raise exception 'invalid_answers' using errcode = '22023';
  end if;

  for v_index in 0 .. v_total - 1 loop
    v_item := v_session.items -> v_index;
    v_picked := case
      when jsonb_typeof(p_answers -> v_index) = 'number'
        then (p_answers ->> v_index)::integer
      else -1
    end;
    if v_picked < 0 then
      v_picked := -1;
      v_unanswered := v_unanswered + 1;
    end if;

    select k.correct_index into v_key
      from private.quiz_answer_keys k
     where k.quiz_id = v_item ->> 'quiz_id'
       and k.question_id = v_item ->> 'question_id';

    select coalesce(qq.value ->> 'explanation', '') into v_explanation
      from public.quizzes q
      cross join lateral jsonb_array_elements(
        case when jsonb_typeof(q.questions) = 'array' then q.questions else '[]'::jsonb end
      ) as qq(value)
     where q.id = v_item ->> 'quiz_id'
       and qq.value ->> 'id' = v_item ->> 'question_id'
     limit 1;

    v_is_correct := v_key is not null and v_picked = v_key;
    if v_is_correct then
      v_correct := v_correct + 1;
    end if;

    v_review := v_review || jsonb_build_object(
      'correct', v_is_correct,
      'picked_index', v_picked,
      'correct_index', v_key,
      'explanation', coalesce(v_explanation, '')
    );
  end loop;

  update private.mock_exam_sessions
     set scored_at = now()
   where id = v_session.id;

  return jsonb_build_object(
    'total', v_total,
    'correct', v_correct,
    'wrong', v_total - v_correct - v_unanswered,
    'unanswered', v_unanswered,
    'percent', case when v_total = 0 then 0
                    else round(v_correct::numeric * 100 / v_total)::integer end,
    'review', v_review
  );
end;
$$;

revoke all on function public.mock_exam_start_for(text, text, integer) from public, anon, authenticated;
revoke all on function public.mock_exam_score_for(text, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mock_exam_start_for(text, text, integer) to service_role;
grant execute on function public.mock_exam_score_for(text, uuid, jsonb) to service_role;

notify pgrst, 'reload schema';

-- =====================================================================
-- القسم 14: 20261214150000_parity_depth3b_for_the_app.sql
-- عمق التكافؤ ٣ب: الجولة وسلسلة التعلم والإحالة والموسم
-- =====================================================================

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

-- =====================================================================
-- القسم 15 (مكتوب لهذا الملف المدمج): رصيد المكافآت بالنقاط
-- mobile_reward_balance كانت ترجع النجوم والعملات فقط؛ التطبيق يعرض
-- النقاط بجانبهما الآن، فترجع points من user_reward_balances أيضًا.
-- نفس الباب ونفس الصلاحيات (service_role وحده)، والحقول القديمة
-- باقية كما هي حتى لا ينكسر عميل أقدم.
-- =====================================================================

create or replace function public.mobile_reward_balance(p_user text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user text := nullif(btrim(coalesce(p_user, '')), '');
  v_stars integer;
  v_coins integer;
  v_points integer;
begin
  if v_user is null then
    raise exception 'invalid_user';
  end if;

  select stars, coins, points into v_stars, v_coins, v_points
  from public.user_reward_balances
  where user_id = v_user;

  return jsonb_build_object(
    'stars', coalesce(v_stars, 0),
    'coins', coalesce(v_coins, 0),
    'points', coalesce(v_points, 0)
  );
end;
$$;

revoke all on function public.mobile_reward_balance(text) from public, anon, authenticated;
grant execute on function public.mobile_reward_balance(text) to service_role;

notify pgrst, 'reload schema';
